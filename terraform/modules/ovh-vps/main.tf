terraform {
  required_providers {
    ovh = { source = "ovh/ovh" }
  }
}

# Livrés neufs, jamais réinstallés : ne pas renseigner image_id ni public_ssh_key (= /rebuild).
# ⚠️ Détruire la ressource résilie le VPS.
resource "ovh_vps" "this" {
  for_each = var.vps

  display_name = each.key
  plan         = [] # contourne un bug du provider 2.26.0

  lifecycle {
    prevent_destroy = true
  }
}
