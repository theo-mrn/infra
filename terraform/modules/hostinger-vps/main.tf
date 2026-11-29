terraform {
  required_providers {
    hostinger = { source = "hostinger/hostinger" }
    time      = { source = "hashicorp/time" }
  }
}

locals {
  ubuntu_2404 = 1077
  ubuntu_2604 = 1214
}

# Repère de temps d'une réinstallation : le bootstrap attend un démarrage postérieur.
resource "time_static" "rebuild" {
  for_each = toset(var.reinstall)
  triggers = { image = tostring(local.ubuntu_2604) }
}

# Clé SSH root posée à la réinstallation. Minimal : le WAF de l'API Hostinger
# bloque un script qui touche à sudoers ou sshd.
resource "hostinger_vps_post_install_script" "root_key" {
  name    = "terraform-root-key"
  content = templatefile("${path.module}/root-key.sh.tftpl", { ssh_public_key = var.ssh_public_key })
}

# ⚠️ Détruire la ressource résilie le VPS.
resource "hostinger_vps" "this" {
  for_each = var.vps

  plan           = "KVM 2"
  data_center_id = each.value.dc
  # Le provider ne réinstalle que sur un changement de template_id.
  template_id            = contains(var.reinstall, each.key) ? local.ubuntu_2604 : local.ubuntu_2404
  post_install_script_id = contains(var.reinstall, each.key) ? tonumber(hostinger_vps_post_install_script.root_key.id) : null

  depends_on = [time_static.rebuild]

  lifecycle {
    prevent_destroy = true
  }
}
