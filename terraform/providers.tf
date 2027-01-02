terraform {
  required_version = ">= 1.10"

  # State sur S3 (créé par terraform/state/), versionné, verrou natif (.tflock)
  backend "s3" {
    bucket       = "theomorin-infra-tfstate-20d7fa"
    key          = "infra/terraform.tfstate"
    region       = "eu-west-3"
    encrypt      = true
    use_lockfile = true
  }

  # Versions figées : chez ces deux fournisseurs, recréer un VPS = le résilier.
  required_providers {
    hostinger  = { source = "hostinger/hostinger", version = "= 0.1.23" }
    ovh        = { source = "ovh/ovh", version = "= 2.26.0" }
    netbird    = { source = "netbirdio/netbird", version = "= 0.0.11" }
    helm       = { source = "hashicorp/helm", version = "~> 3.0" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.38" }
    github     = { source = "integrations/github", version = "~> 6.6" }
    tls        = { source = "hashicorp/tls", version = "~> 4.1" }
    random     = { source = "hashicorp/random", version = "~> 3.7" }
    time       = { source = "hashicorp/time", version = "~> 0.13" }
    local      = { source = "hashicorp/local", version = "~> 2.5" }
    google     = { source = "hashicorp/google", version = "~> 6.0" }
    oci        = { source = "oracle/oci", version = "~> 6.0" }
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

# Cluster k3s, par NetBird, avec le kubeconfig généré par terraform_data.kubeconfig.
# Sur un cluster neuf : appliquer d'abord les nœuds (-target=module.node), puis le reste.
provider "kubernetes" {
  config_path    = "${path.module}/kubeconfig.yml"
  config_context = "theomorin"
}

provider "helm" {
  kubernetes = {
    config_path    = "${path.module}/kubeconfig.yml"
    config_context = "theomorin"
  }
}

# Token fourni par ./tf.sh (gh auth token)
provider "github" {
  owner = "theo-mrn"
}

# Identifiants ADC (`gcloud auth application-default login`).
provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
}

# Identifiants locaux (~/.oci/config, profil DEFAULT).
provider "oci" {
  auth                = "APIKey"
  config_file_profile = "DEFAULT"
}
