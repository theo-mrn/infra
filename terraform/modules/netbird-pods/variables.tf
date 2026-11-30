variable "image" {
  description = "Image du client NetBird"
  type        = string
}

variable "router_setup_key" {
  type      = string
  sensitive = true
}

variable "vpn_exit_setup_key" {
  type      = string
  sensitive = true
}

variable "vpn_exit_node" {
  description = "Nœud dont l'IP publique sert de sortie VPN"
  type        = string
}

variable "node_ips" {
  description = "IP publiques des nœuds, interdites à l'exit node"
  type        = list(string)
}
