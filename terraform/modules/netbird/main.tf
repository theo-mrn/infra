terraform {
  required_providers {
    netbird = { source = "netbirdio/netbird" }
  }
}

data "netbird_group" "all" {
  name = "All"
}

resource "netbird_group" "nodes" {
  name = "k3s-nodes"
}

resource "netbird_group" "admins" {
  name = "admins"
}

# Inscription des nœuds. Une machine qui volerait la clé n'obtiendrait aucun accès :
# k3s-nodes n'est la source d'aucune règle.
resource "netbird_setup_key" "nodes" {
  name        = "k3s-nodes"
  type        = "reusable"
  auto_groups = [netbird_group.nodes.id]
  ephemeral   = false
}

# Toute machine connectée avec ce compte devient admin.
resource "netbird_user" "admin" {
  is_service_user = false
  role            = "owner" # sans cette ligne, le provider rétrograde le compte en "user"
  auto_groups     = [netbird_group.admins.id]

  lifecycle {
    prevent_destroy = true
  }
}

resource "netbird_policy" "admins_to_nodes" {
  name    = "admins -> k3s-nodes"
  enabled = true

  rule {
    name          = "SSH et API k3s"
    action        = "accept"
    enabled       = true
    bidirectional = false
    protocol      = "tcp"
    ports         = ["22", "6443"]
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.nodes.id]
  }
}

# Règle d'origine de NetBird (tout le monde joint tout le monde) : désactivée.
resource "netbird_policy" "default" {
  name    = "Default"
  enabled = false

  rule {
    name          = "Default"
    description   = "This is a default rule that allows connections between all the resources"
    action        = "accept"
    enabled       = false
    bidirectional = true
    protocol      = "all"
    sources       = [data.netbird_group.all.id]
    destinations  = [data.netbird_group.all.id]
  }
}

# --- Services k3s joignables depuis les admins (remplace les port-forwards kftray) ---
# Le Mac atteint les Services ClusterIP par leur nom (ex. vtt-pg-prod-rw.data.svc.cluster.local) ;
# rien n'est ouvert sur Internet. Les nœuds relaient le trafic (masquerade : les pods voient l'IP du nœud).

resource "netbird_network" "k3s" {
  name        = "k3s"
  description = "Services ClusterIP du cluster k3s"
}

resource "netbird_group" "k3s_services" {
  name = "k3s-services"
}

resource "netbird_network_resource" "services" {
  network_id = netbird_network.k3s.id
  name       = "k3s-services"
  address    = var.service_cidr
  groups     = [netbird_group.k3s_services.id]
  enabled    = true
}

# Sur le relais, kube-proxy réécrit l'IP du Service en IP de pod AVANT le filtre NetBird :
# les règles doivent donc aussi couvrir le réseau des pods (mêmes ports, ceux des conteneurs).
resource "netbird_network_resource" "pods" {
  network_id = netbird_network.k3s.id
  name       = "k3s-pods"
  address    = var.pod_cidr
  groups     = [netbird_group.k3s_services.id]
  enabled    = true
}


resource "netbird_policy" "admins_to_services" {
  name    = "admins -> k3s-services"
  enabled = true

  rule {
    name          = "Ports des apps"
    action        = "accept"
    enabled       = true
    bidirectional = false
    protocol      = "tcp"
    ports         = var.service_ports
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.k3s_services.id]
  }
}

resource "netbird_policy" "admins_to_cluster_dns" {
  name    = "admins -> DNS du cluster"
  enabled = true

  rule {
    name          = "CoreDNS"
    action        = "accept"
    enabled       = true
    bidirectional = false
    protocol      = "udp"
    ports         = ["53"]
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.k3s_services.id]
  }
}

# Seules ces zones partent vers CoreDNS, le reste ne change pas : cluster.local (Services)
# et les noms internes *.cluster.theomorin.com, que CoreDNS résout vers Traefik (coredns-custom,
# dépôt argocd_registry). Pour les admins, ces noms masquent le DNS public.
resource "netbird_nameserver_group" "cluster" {
  name                   = "CoreDNS k3s"
  description            = "cluster.local et noms internes du cluster"
  nameservers            = [{ ip = var.cluster_dns, ns_type = "udp", port = 53 }]
  domains                = concat(["cluster.local"], var.internal_domains)
  search_domains_enabled = false
  primary                = false
  groups                 = [netbird_group.admins.id]
  enabled                = true
}

# --- Pairs NetBird qui tournent dans le cluster (module netbird-pods) ---
# Les nœuds k3s ne portent plus aucun rôle de routage NetBird : sur un nœud, les marques de
# paquets de NetBird (0x1bd2x) contiennent les bits 0x10000 (« autorisé » pour les
# NetworkPolicies de k3s) et 0x2000 (masquerade du CNI) ; un pod garde ses marques pour lui.

# Relais vers les Services et les pods du cluster (pods netbird-router).
resource "netbird_group" "routers" {
  name = "k3s-routers"
}

resource "netbird_setup_key" "routers" {
  name        = "k3s-routers"
  type        = "reusable"
  auto_groups = [netbird_group.routers.id]
  ephemeral   = true # pair supprimé quand le pod disparaît
}

resource "netbird_network_router" "pods" {
  network_id  = netbird_network.k3s.id
  peer_groups = [netbird_group.routers.id]
  masquerade  = true
  metric      = 9999
  enabled     = true
}

# Exit node VPN perso (pod netbird-exit). La route 0.0.0.0/0 et sa politique sont réglées dans
# la console NetBird (usage personnel, hors Terraform), sur ce groupe.
resource "netbird_group" "vpn_exit" {
  name = "vpn-exit-peers"
}

resource "netbird_setup_key" "vpn_exit" {
  name        = "vpn-exit"
  type        = "reusable"
  auto_groups = [netbird_group.vpn_exit.id]
  ephemeral   = true
}
