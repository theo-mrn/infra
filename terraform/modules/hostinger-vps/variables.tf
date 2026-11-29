variable "vps" {
  type = map(object({ id = string, ip = string, dc = number, zone = string }))
}

variable "reinstall" {
  description = "VPS réinstallés en Ubuntu 26.04 (disque effacé)"
  type        = list(string)
}

variable "ssh_public_key" {
  type = string
}
