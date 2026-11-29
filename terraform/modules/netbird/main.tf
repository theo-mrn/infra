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
