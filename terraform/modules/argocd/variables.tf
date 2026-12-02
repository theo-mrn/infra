variable "chart_version" {
  description = "Chart argo-cd (10.20.0 = ArgoCD v3.6.3)"
  type        = string
}

variable "apps_chart_version" {
  type = string
}

variable "registry_owner" {
  type = string
}

variable "registry_repo" {
  type = string
}

variable "extra_repos" {
  description = "Dépôts privés supplémentaires accessibles en lecture seule à ArgoCD (deploy keys)"
  type        = list(string)
  default     = []
}

variable "apps" {
  description = "Applications de argocd_registry déployées (fichiers kubernetes/system/argocd/apps/<nom>.yml)"
  type        = list(string)
}

variable "oidc_issuer" {
  type = string
}

variable "oidc_client_id" {
  type = string
}

variable "oidc_client_secret" {
  type      = string
  sensitive = true
}
