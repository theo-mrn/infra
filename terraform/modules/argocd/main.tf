terraform {
  required_providers {
    helm       = { source = "hashicorp/helm" }
    kubernetes = { source = "hashicorp/kubernetes" }
    github     = { source = "integrations/github" }
    tls        = { source = "hashicorp/tls" }
  }
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.chart_version
  values           = [file("${path.module}/values.yaml")]
}

# Accès en lecture seule au dépôt privé des Applications (deploy key GitHub).
resource "tls_private_key" "registry" {
  algorithm = "ED25519"
}

resource "github_repository_deploy_key" "registry" {
  repository = var.registry_repo
  title      = "argocd (cluster k3s, lecture seule)"
  key        = tls_private_key.registry.public_key_openssh
  read_only  = true
}

resource "kubernetes_secret_v1" "registry" {
  metadata {
    name      = "repo-argocd-registry"
    namespace = helm_release.argocd.namespace
    labels    = { "argocd.argoproj.io/secret-type" = "repository" }
  }

  data = {
    type          = "git"
    url           = local.registry_url
    sshPrivateKey = tls_private_key.registry.private_key_openssh
  }
}

# Application racine : ne déploie que les Applications listées (pas tout le dossier).
resource "helm_release" "root" {
  name       = "argocd-root"
  namespace  = helm_release.argocd.namespace
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.apps_chart_version

  values = [yamlencode({
    applications = {
      root = {
        namespace = "argocd"
        project   = "default"
        source = {
          repoURL        = local.registry_url
          targetRevision = "main"
          path           = "kubernetes/system/argocd/apps"
          directory      = { include = "{${join(",", [for a in var.apps : "${a}.yml"])}}" }
        }
        destination = { server = "https://kubernetes.default.svc", namespace = "argocd" }
        syncPolicy  = { automated = { prune = false, selfHeal = true } }
      }
    }
  })]

  depends_on = [kubernetes_secret_v1.registry]
}

locals {
  registry_url = "git@github.com:${var.registry_owner}/${var.registry_repo}.git"
}
