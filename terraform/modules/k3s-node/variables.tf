variable "name" {
  type = string
}

variable "ip" {
  type = string
}

variable "initial_user" {
  description = "Compte SSH disponible juste après installation (root chez Hostinger, ubuntu chez OVH)"
  type        = string
}

variable "rebuilt_at" {
  description = "Instant (unix) de la dernière réinstallation ; le changer relance le bootstrap"
  type        = any # nombre, ou "sans-reinstallation" : le type est conservé dans le state
}

variable "peer_ips" {
  description = "IP des nœuds autorisées par le firewall"
  type        = list(string)
}

variable "ssh_key" {
  type = string
}

variable "role" {
  type = string

  validation {
    condition     = contains(["server", "agent"], var.role)
    error_message = "role : server ou agent."
  }
}

variable "server_ip" {
  type = string
}

variable "token" {
  type      = string
  sensitive = true
}

variable "k3s_version" {
  type = string
}

variable "labels" {
  type = list(string)
}

variable "taints" {
  type = list(string)
}

variable "netbird_setup_key" {
  type      = string
  sensitive = true
}

variable "api_names" {
  description = "Noms supplémentaires couverts par le certificat de l'API (server uniquement)"
  type        = list(string)
  default     = []
}

variable "netbird_host" {
  description = "Nom du nœud sur NetBird : adresse SSH une fois le nœud inscrit"
  type        = string
}

variable "netbird_range" {
  description = "Réseau NetBird autorisé sur SSH et l'API k3s"
  type        = string
}

variable "ssh_authorized_keys" {
  description = "Clés publiques autorisées sur le compte ubuntu"
  type        = list(string)
}

variable "vpn_exit" {
  description = "Nœud exit node VPN : le trafic NetBird ne peut pas atteindre le réseau interne"
  type        = bool
  default     = false
}
