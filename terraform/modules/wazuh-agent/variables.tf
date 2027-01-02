variable "name" {
  description = "Nom du nœud, repris comme nom de l'agent dans Wazuh"
  type        = string
}

variable "netbird_host" {
  type = string
}

variable "node_id" {
  description = "Change quand le nœud est réinstallé : l'agent est alors remis en place"
  type        = string
}

variable "ssh_key" {
  type = string
}

variable "kubeconfig" {
  description = "kubeconfig utilisé pour demander un jeton d'enrôlement au manager"
  type        = string
}

variable "manager_address" {
  description = "IP fixe du Service wazuh-agents (argocd_registry), présente dans son certificat"
  type        = string
}

variable "arch" {
  description = "Architecture Debian du paquet wazuh-agent (amd64 ou arm64)"
  type        = string
  default     = "amd64"

  validation {
    condition     = contains(["amd64", "arm64"], var.arch)
    error_message = "arch doit être amd64 ou arm64."
  }
}
