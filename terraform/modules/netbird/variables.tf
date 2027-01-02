variable "service_cidr" {
  description = "Réseau des Services k3s (défaut k3s)"
  type        = string
  default     = "10.43.0.0/16"
}

variable "pod_cidr" {
  description = "Réseau des pods k3s (défaut k3s)"
  type        = string
  default     = "10.42.0.0/16"
}

variable "cluster_dns" {
  description = "IP du Service kube-dns (CoreDNS)"
  type        = string
  default     = "10.43.0.10"
}

variable "internal_domains" {
  description = "Zones DNS internes résolues par CoreDNS pour les admins"
  type        = list(string)
}

variable "service_ports" {
  description = "Ports TCP des Services joignables par les admins"
  type        = list(string)
}

variable "gatus_domain" {
  description = "Nom DNS privé de Gatus sur gcp-us (résolu directement par NetBird)"
  type        = string
}
