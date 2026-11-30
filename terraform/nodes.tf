locals {
  hostinger = {
    master  = { id = "1346079", ip = "76.13.44.160", dc = 15, zone = "hostinger-dc15" }
    worker  = { id = "1694825", ip = "217.65.146.24", dc = 15, zone = "hostinger-dc15" }
    worker2 = { id = "1944095", ip = "179.198.197.71", dc = 25, zone = "hostinger-dc25-dus" }
  }

  ovh = {
    sgp1 = { id = "vps-378416a0.vps.ovh.ca", ip = "51.79.145.2" }
    sgp2 = { id = "vps-5f54c382.vps.ovh.ca", ip = "139.99.46.214" }
  }

  server = "master"

  # Réseau NetBird du compte et noms DNS des nœuds sur ce réseau
  netbird_range  = "100.111.0.0/16"
  netbird_domain = "netbird.cloud"
  api_host       = "${local.server}.${local.netbird_domain}"

  # Exit node VPN perso (route réglée dans le dashboard NetBird, hors Terraform) : ces nœuds
  # sont coupés du réseau interne côté NetBird et ne relaient jamais les Services k3s.
  vpn_exit_nodes = ["worker2"]
  # Relais NetBird vers les Services k3s : nœuds européens, sauf exit node.
  service_routers = [for name in sort(keys(local.hostinger)) : name if !contains(local.vpn_exit_nodes, name)]

  nodes = merge(
    { for name, n in local.hostinger : name => {
      ip           = n.ip
      provider     = "hostinger"
      initial_user = "root"
      region       = "eu"
      zone         = n.zone
      taints       = tolist([])
    } },
    # Singapour (~160 ms) : rien n'y tourne sans toleration explicite.
    { for name, n in local.ovh : name => {
      ip           = n.ip
      provider     = "ovh"
      initial_user = "ubuntu"
      region       = "ap-sg"
      zone         = "ovh-sgp2"
      taints       = tolist(["infra.theomorin.com/region=ap-sg:NoSchedule"])
    } },
  )

  ssh_public_key = trimspace(file(pathexpand("${var.ssh_key}.pub")))

  # Clés autorisées sur le compte ubuntu : un fichier par clé dans ssh_keys/, libellé = nom du fichier
  ssh_authorized_keys = [
    for f in sort(fileset("${path.module}/ssh_keys", "*.pub")) :
    join(" ", concat(slice(split(" ", trimspace(file("${path.module}/ssh_keys/${f}"))), 0, 2), [trimsuffix(f, ".pub")]))
  ]
}
