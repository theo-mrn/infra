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
