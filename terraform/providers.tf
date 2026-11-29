terraform {
  required_version = ">= 1.9"

  # Versions figées : chez ces deux fournisseurs, recréer un VPS = le résilier.
  required_providers {
    hostinger = { source = "hostinger/hostinger", version = "= 0.1.23" }
    ovh       = { source = "ovh/ovh", version = "= 2.26.0" }
    netbird   = { source = "netbirdio/netbird", version = "= 0.0.11" }
    random    = { source = "hashicorp/random", version = "~> 3.7" }
    time      = { source = "hashicorp/time", version = "~> 0.13" }
    local     = { source = "hashicorp/local", version = "~> 2.5" }
  }
}

# Identifiants fournis par ./tf.sh (Trousseau macOS)
provider "hostinger" {}

provider "ovh" {
  endpoint = "ovh-eu"
}

provider "netbird" {
  management_url = "https://api.netbird.io"
}
