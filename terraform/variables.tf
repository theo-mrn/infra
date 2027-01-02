variable "cluster_nodes" {
  description = "Membres du cluster. Ajouter un nœud Hostinger le réinstalle ; ne jamais en retirer un."
  type        = list(string)

  validation {
    condition     = contains(var.cluster_nodes, local.server) && alltrue([for n in var.cluster_nodes : contains(keys(local.nodes), n)])
    error_message = "cluster_nodes doit contenir ${local.server} et uniquement des nœuds déclarés dans nodes.tf."
  }
}

variable "k3s_version" {
  type    = string
  default = "v1.37.2+k3s1"
}

variable "ssh_key" {
  description = "Clé SSH privée (la publique est <ssh_key>.pub)"
  type        = string
  default     = "~/.ssh/id_ed25519"
}

variable "netbird_admin_user_id" {
  description = "ID NetBird de ton compte (terraform.tfvars, non versionné)"
  type        = string
}

variable "argocd_oidc_client_secret" {
  description = "Secret du client OIDC ArgoCD dans Pocket ID (Trousseau, fourni par ./tf.sh)"
  type        = string
  sensitive   = true
}

variable "gcp_project_id" {
  description = "ID du projet GCP (terraform.tfvars, non versionné)"
  type        = string
}

variable "gcp_region" {
  description = "Région GCP Always Free (us-east1, us-central1 ou us-west1)"
  type        = string
  default     = "us-east1"
}

variable "gcp_zone" {
  description = "Zone GCP pour la VM autonome gcp-us"
  type        = string
  default     = "us-east1-b"
}

variable "discord_webhook_url" {
  description = "URL du webhook Discord pour les alertes Gatus (Trousseau wazuh-discord-url, fourni par ./tf.sh)"
  type        = string
  sensitive   = true
}

variable "gatus_domain" {
  description = "Nom DNS privé (NetBird) et certificat TLS de Gatus sur gcp-us"
  type        = string
  default     = "gatus.cluster.theomorin.com"
}

variable "acme_email" {
  description = "Adresse de contact du compte ACME Let's Encrypt pour gcp-us"
  type        = string
  default     = "veilleur@theomorin.com"
}

variable "cloudflare_dns_token" {
  description = "Jeton Cloudflare DNS-01 pour theomorin.com (Trousseau cloudflare-dns-theomorin-token, fourni par ./tf.sh)"
  type        = string
  sensitive   = true
}

variable "oci_tenancy_ocid" {
  description = "OCID de la tenancy Oracle Cloud (terraform.tfvars, non versionné)"
  type        = string
}
