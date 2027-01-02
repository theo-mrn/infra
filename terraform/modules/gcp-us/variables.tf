variable "name" {
  description = "Nom de l'instance GCP, hostname système et nom d'hôte NetBird"
  type        = string
  default     = "gcp-us"
}

variable "zone" {
  description = "Zone GCP pour la VM autonome"
  type        = string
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
  description = "Setup key NetBird du groupe gcp-us"
  type        = string
  sensitive   = true
}

variable "netbird_range" {
  description = "CIDR du réseau NetBird (ex. 100.111.0.0/16)"
  type        = string
}

variable "netbird_host" {
  description = "Nom DNS NetBird de la VM (ex. gcp-us.netbird.cloud)"
  type        = string
}

variable "discord_webhook_url" {
  description = "URL du webhook Discord pour les alertes Gatus"
  type        = string
  sensitive   = true
}

variable "gatus_image" {
  description = "Image conteneur Gatus figée par digest"
  type        = string
  default     = "docker.io/twinproduction/gatus:v5.38.0@sha256:085ed63da963728965d00a3c78aa6167e3bf135218485b893201758e079e8415"
}

variable "gatus_domain" {
  description = "Nom DNS privé et certificat TLS de Gatus"
  type        = string
}

variable "acme_email" {
  description = "Adresse de contact ACME Let's Encrypt"
  type        = string
}

variable "cloudflare_dns_token" {
  description = "Jeton Cloudflare DNS-01 pour theomorin.com"
  type        = string
  sensitive   = true
}

variable "lego_image" {
  description = "Image conteneur lego (ACME one-shot) figée par digest"
  type        = string
  default     = "docker.io/goacme/lego:v5.10.3@sha256:0fa29493509862be957ae838f71b1694dc62f57bd39deedad339b9d62d43bbf3"
}

variable "nginx_image" {
  description = "Image conteneur nginx-unprivileged (proxy CORS minimal devant Gatus) figée par digest"
  type        = string
  default     = "docker.io/nginxinc/nginx-unprivileged:stable-alpine@sha256:f5116ed4606f3eb015dd4a8e28cb9b351476dc0ad4bc6e9f93b19cec130cdf03"
}
