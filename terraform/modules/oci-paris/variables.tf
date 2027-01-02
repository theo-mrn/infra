variable "name" {
  description = "Nom de l'instance OCI, hostname système et nom d'hôte NetBird"
  type        = string
  default     = "oci-paris"
}

variable "compartment_id" {
  description = "OCID du compartiment (tenancy) OCI"
  type        = string
}

variable "ocpus" {
  description = "Nombre d'OCPU Ampere A1 (Always Free : 4 max au total)"
  type        = number
  default     = 4

  validation {
    condition     = var.ocpus >= 1 && var.ocpus <= 4
    error_message = "Pour rester dans le quota Always Free OCI, ocpus doit être compris entre 1 et 4."
  }
}

variable "memory_in_gbs" {
  description = "RAM en Go Ampere A1 (Always Free : 24 Go max au total)"
  type        = number
  default     = 24

  validation {
    condition     = var.memory_in_gbs >= 1 && var.memory_in_gbs <= 24
    error_message = "Pour rester dans le quota Always Free OCI, memory_in_gbs doit être compris entre 1 et 24."
  }
}

variable "boot_volume_gb" {
  description = "Taille du boot volume en Go (Always Free : 200 Go max au total, min 50 Go)"
  type        = number
  default     = 100

  validation {
    condition     = var.boot_volume_gb >= 50 && var.boot_volume_gb <= 200
    error_message = "Pour rester dans le quota Always Free OCI, boot_volume_gb doit être compris entre 50 et 200."
  }
}

variable "ssh_key" {
  description = "Clé SSH privée (la publique est <ssh_key>.pub)"
  type        = string
}

variable "ssh_authorized_keys" {
  description = "Clés SSH autorisées sur le compte ubuntu"
  type        = list(string)
}

variable "netbird_setup_key" {
  description = "Setup key NetBird du groupe oci-paris"
  type        = string
  sensitive   = true
}

variable "netbird_range" {
  description = "CIDR du réseau NetBird (ex. 100.111.0.0/16)"
  type        = string
}

variable "netbird_host" {
  description = "Nom DNS NetBird de la VM (ex. oci-paris.netbird.cloud)"
  type        = string
}

variable "peer_ips" {
  description = "IP publiques des autres nœuds k3s autorisées sur Flannel (51820/udp) et kubelet (10250/tcp)"
  type        = list(string)
}
