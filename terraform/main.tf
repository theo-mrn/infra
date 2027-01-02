import {
  for_each = local.hostinger
  to       = module.hostinger.hostinger_vps.this[each.key]
  id       = each.value.id
}

import {
  for_each = local.ovh
  to       = module.ovh.ovh_vps.this[each.key]
  id       = each.value.id
}

module "hostinger" {
  source = "./modules/hostinger-vps"

  vps            = local.hostinger
  reinstall      = [for n in var.cluster_nodes : n if contains(keys(local.hostinger), n)]
  ssh_public_key = local.ssh_public_key
}

module "ovh" {
  source = "./modules/ovh-vps"

  vps = local.ovh
}

import {
  to = module.netbird.netbird_user.admin
  id = var.netbird_admin_user_id
}

import {
  to = module.netbird.netbird_policy.default
  id = "dc636rafadhs73anqldg"
}

module "netbird" {
  source = "./modules/netbird"

  # Ports (des conteneurs) joignables depuis les admins par NetBird : 5432 Postgres,
  # 443 Traefik websecure, qui sert les dashboards internes *.cluster.theomorin.com.
  service_ports    = ["5432", "443"]
  internal_domains = ["cluster.theomorin.com"]
}

resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

module "node" {
  source   = "./modules/k3s-node"
  for_each = toset(var.cluster_nodes)

  name         = each.key
  ip           = local.nodes[each.key].ip
  netbird_host = "${each.key}.${local.netbird_domain}"
  initial_user = local.nodes[each.key].initial_user
  rebuilt_at   = try(module.hostinger.rebuilt_at[each.key], "sans-reinstallation")
  peer_ips     = sort([for n in local.nodes : n.ip])
  ssh_key      = var.ssh_key

  ssh_authorized_keys = local.ssh_authorized_keys

  role        = each.key == local.server ? "server" : "agent"
  api_names   = [local.api_host]
  server_ip   = local.nodes[local.server].ip
  token       = random_password.k3s_token.result
  k3s_version = var.k3s_version
  labels = [
    "topology.kubernetes.io/region=${local.nodes[each.key].region}",
    "topology.kubernetes.io/zone=${local.nodes[each.key].zone}",
    "infra.theomorin.com/provider=${local.nodes[each.key].provider}",
  ]
  taints = local.nodes[each.key].taints

  netbird_setup_key = module.netbird.setup_key
  netbird_range     = local.netbird_range

  depends_on = [module.hostinger, module.ovh]
}

# kubeconfig local (gitignoré), vers l'API par NetBird, contexte "theomorin".
locals {
  kubeconfig_cmd = "umask 077 && ssh -i ${pathexpand(var.ssh_key)} -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR ubuntu@${local.api_host} sudo cat /etc/rancher/k3s/k3s.yaml | sed -e 's#https://127.0.0.1:6443#https://${local.api_host}:6443#' -e 's/: default$/: theomorin/' > ${path.module}/kubeconfig.yml"
}

resource "terraform_data" "kubeconfig" {
  triggers_replace = [module.node[local.server].k3s_id, local.kubeconfig_cmd]

  provisioner "local-exec" {
    command = local.kubeconfig_cmd
  }
}

# Config SSH locale, un bloc par nœud, par NetBird. Incluse depuis ~/.ssh/config
# (ligne « Include ~/Developer/infra/terraform/ssh_config ») : `ssh master` et le menu sshs.
resource "local_file" "ssh_config" {
  filename        = "${path.module}/ssh_config"
  file_permission = "0644"
  content         = <<-EOT
    # Généré par Terraform (terraform/main.tf) : ne pas modifier à la main.
    # StrictHostKeyChecking accept-new : le pair NetBird est déjà authentifié par WireGuard,
    # on accepte la clé d'hôte d'un nœud neuf ou réinstallé ; une clé qui change reste refusée.
    %{for name in sort(keys(local.nodes))~}

    Host ${name}
        HostName ${name}.${local.netbird_domain}
        User ubuntu
        IdentityFile ${var.ssh_key}
        IdentitiesOnly yes
        StrictHostKeyChecking accept-new
    %{endfor~}
  EOT
}

# Agent Wazuh sur l'hôte : il surveille le système du nœud, ce qu'un pod ne verrait pas.
# Suppose le manager déjà déployé par ArgoCD (app wazuh) : sur un cluster neuf, à appliquer en dernier.
module "wazuh_agent" {
  source   = "./modules/wazuh-agent"
  for_each = toset(var.cluster_nodes)

  name            = each.key
  netbird_host    = "${each.key}.${local.netbird_domain}"
  node_id         = module.node[each.key].k3s_id
  ssh_key         = var.ssh_key
  kubeconfig      = "${path.module}/kubeconfig.yml"
  manager_address = "10.43.0.50"

  depends_on = [terraform_data.kubeconfig]
}

# Relais NetBird et exit node VPN, dans des pods (aucun rôle NetBird de routage sur les nœuds).
module "netbird_pods" {
  source = "./modules/netbird-pods"

  image              = "netbirdio/netbird:0.84.0@sha256:0095ff483b5a06b0f4e9528032e4dd28a9ec126dc2e246c2336d3a7a4d54fcbe"
  router_setup_key   = module.netbird.router_setup_key
  vpn_exit_setup_key = module.netbird.vpn_exit_setup_key
  vpn_exit_node      = "worker2"
  node_ips           = sort([for n in local.nodes : n.ip])

  depends_on = [terraform_data.kubeconfig]
}

module "argocd" {
  source = "./modules/argocd"

  chart_version      = "10.20.0"
  apps_chart_version = "2.0.10"
  registry_owner     = "theo-mrn"
  registry_repo      = "argocd_registry"
  extra_repos        = ["whoiam"]

  # SSO par Pocket ID (client OIDC "ArgoCD", groupe admins => role:admin)
  oidc_issuer        = "https://auth.cluster.theomorin.com"
  oidc_client_id     = "5c9a06db-c70a-4254-8ff6-b235fed0c453"
  oidc_client_secret = var.argocd_oidc_client_secret

  apps = [
    "sealed-secrets", "cert-manager", "cert-manager-extras", "prometheus-crds",
    "cnpg", "plugin-barman-cloud", "kyverno", "kured",
    "crowdsec", "crowdsec-secrets",
    "traefik", "traefik-extras", "cloudflared",
    "kourrier", "kourrier-extras",
    "coredns", "pocket-id", "oauth2-proxy", "data-network-policies",
    "vtt", "whoiam-prod", "wazuh", "checkup", "finance", "cursus", "openobserve", "alloy", "hermes",
  ]

  depends_on = [terraform_data.kubeconfig]
}
