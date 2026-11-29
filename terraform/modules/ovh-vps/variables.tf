variable "vps" {
  type = map(object({ id = string, ip = string }))
}
