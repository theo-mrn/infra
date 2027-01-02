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
  gatus_domain     = var.gatus_domain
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
  peer_ips     = sort(concat([for n in local.nodes : n.ip], [module.oci_paris.public_ip]))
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
    %{for name in sort(concat(keys(local.nodes), ["gcp-us", "oci-paris"]))~}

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
  node_ips           = sort(concat([for n in local.nodes : n.ip], [module.oci_paris.public_ip]))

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

# Nœud autonome hors-cluster (GCP Always Free us-east1) : Gatus (monitoring externe) + exit node US NetBird.
module "gcp_us" {
  source = "./modules/gcp-us"

  zone                 = var.gcp_zone
  ssh_key              = var.ssh_key
  ssh_authorized_keys  = local.ssh_authorized_keys
  netbird_setup_key    = module.netbird.gcp_us_setup_key
  netbird_range        = local.netbird_range
  netbird_host         = "gcp-us.${local.netbird_domain}"
  discord_webhook_url  = var.discord_webhook_url
  gatus_domain         = var.gatus_domain
  acme_email           = var.acme_email
  cloudflare_dns_token = var.cloudflare_dns_token

  depends_on = [module.netbird]
}

# DNS privé NetBird de Gatus (prioritaire sur CoreDNS) : reste joignable si tout k3s tombe.
data "netbird_peer" "gcp_us" {
  name       = "gcp-us"
  depends_on = [module.gcp_us]
}

resource "netbird_dns_record" "gatus" {
  zone_id = module.netbird.gatus_dns_zone_id
  name    = var.gatus_domain
  type    = "A"
  content = data.netbird_peer.gcp_us.ip
  ttl     = 300
}

# Agent k3s ARM64 hors module k3s-node (VM Always Free eu-paris-1, NAT 1:1 OCI, sans taint).
module "oci_paris" {
  source = "./modules/oci-paris"

  compartment_id      = var.oci_tenancy_ocid
  ssh_key             = var.ssh_key
  ssh_authorized_keys = local.ssh_authorized_keys
  netbird_setup_key   = module.netbird.oci_paris_setup_key
  netbird_range       = local.netbird_range
  netbird_host        = "oci-paris.${local.netbird_domain}"
  peer_ips            = sort([for n in local.nodes : n.ip])

  depends_on = [module.netbird]
}

locals {
  oci_paris_k3s_config = yamlencode({
    "node-name"               = "oci-paris"
    "node-ip"                 = module.oci_paris.private_ip
    "node-external-ip"        = module.oci_paris.public_ip
    "server"                  = "https://${local.nodes[local.server].ip}:6443"
    "token"                   = random_password.k3s_token.result
    "protect-kernel-defaults" = true
    "node-label" = [
      "topology.kubernetes.io/region=eu",
      "topology.kubernetes.io/zone=oci-paris-ad1",
      "infra.theomorin.com/provider=oci",
    ]
    "kubelet-arg" = [
      "kube-reserved=memory=768Mi",
      "system-reserved=memory=256Mi",
      "eviction-hard=memory.available<300Mi,nodefs.available<5%,imagefs.available<5%",
    ]
  })
}

resource "terraform_data" "oci_paris_k3s" {
  triggers_replace = [
    module.oci_paris.instance_id,
    nonsensitive(sha256(local.oci_paris_k3s_config)),
    var.k3s_version,
  ]
  depends_on = [module.oci_paris, module.node]

  connection {
    host        = "oci-paris.${local.netbird_domain}"
    user        = "ubuntu"
    private_key = file(pathexpand(var.ssh_key))
  }

  provisioner "file" {
    content     = local.oci_paris_k3s_config
    destination = "/home/ubuntu/k3s.yaml"
  }

  provisioner "remote-exec" {
    inline = [
      "set -eu",
      "sudo install -D -m 600 /home/ubuntu/k3s.yaml /etc/rancher/k3s/config.yaml && rm -f /home/ubuntu/k3s.yaml",
      "curl -sfL https://get.k3s.io | sudo env INSTALL_K3S_VERSION=${var.k3s_version} sh -s - agent",
      "sudo systemctl restart k3s-agent",
    ]
  }
}

module "wazuh_agent_oci_paris" {
  source = "./modules/wazuh-agent"

  name            = "oci-paris"
  arch            = "arm64"
  netbird_host    = "oci-paris.${local.netbird_domain}"
  node_id         = terraform_data.oci_paris_k3s.id
  ssh_key         = var.ssh_key
  kubeconfig      = "${path.module}/kubeconfig.yml"
  manager_address = "10.43.0.50"

  depends_on = [terraform_data.kubeconfig, terraform_data.oci_paris_k3s]
}
