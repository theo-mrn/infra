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

  nodes = merge(
    { for name, n in local.hostinger : name => {
      ip           = n.ip
      provider     = "hostinger"
      initial_user = "root"
      region       = "eu"
      zone         = n.zone
      # Réserver master au control-plane : les pods sans toleration préfèrent oci-paris / worker / worker2.
      taints = name == local.server ? tolist(["node-role.kubernetes.io/control-plane:PreferNoSchedule"]) : tolist([])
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
