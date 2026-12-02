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
  values = [
    file("${path.module}/values.yaml"),
    yamlencode({
      configs = {
        cm = {
          "oidc.config" = yamlencode({
            name            = "Pocket ID"
            issuer          = var.oidc_issuer
            clientID        = var.oidc_client_id
            clientSecret    = format("$%s:clientSecret", kubernetes_secret_v1.oidc.metadata[0].name)
            requestedScopes = ["openid", "profile", "email", "groups"]
          })
        }
      }
    }),
  ]
}

# Secret du client OIDC, référencé par oidc.config ($<secret>:<clé>). Le label part-of
# est exigé par ArgoCD pour lire un Secret autre que argocd-secret.
resource "kubernetes_secret_v1" "oidc" {
  metadata {
    name      = "argocd-oidc-pocket-id"
    namespace = "argocd"
    labels    = { "app.kubernetes.io/part-of" = "argocd" }
  }
  data = { clientSecret = var.oidc_client_secret }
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

resource "tls_private_key" "extra_repo" {
  for_each  = toset(var.extra_repos)
  algorithm = "ED25519"
}

resource "github_repository_deploy_key" "extra_repo" {
  for_each   = toset(var.extra_repos)
  repository = each.key
  title      = "argocd (cluster k3s, lecture seule)"
  key        = tls_private_key.extra_repo[each.key].public_key_openssh
  read_only  = true
}

resource "kubernetes_secret_v1" "extra_repo" {
  for_each = toset(var.extra_repos)
  metadata {
    name      = "repo-${replace(each.key, "_", "-")}"
    namespace = helm_release.argocd.namespace
    labels    = { "argocd.argoproj.io/secret-type" = "repository" }
  }

  data = {
    type          = "git"
    url           = "git@github.com:${var.registry_owner}/${each.key}.git"
    sshPrivateKey = tls_private_key.extra_repo[each.key].private_key_openssh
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

  depends_on = [kubernetes_secret_v1.registry, kubernetes_secret_v1.extra_repo]
}

locals {
  registry_url = "git@github.com:${var.registry_owner}/${var.registry_repo}.git"
}

# argocd-server n'accepte que Traefik (UI argocd.cluster.theomorin.com). La policy du chart
# acceptait tout (désactivée dans values.yaml). Les sondes kubelet (nœud local) et
# `kubectl port-forward` (passe par le kubelet) ne sont pas concernés.
resource "kubernetes_network_policy_v1" "argocd_server" {
  metadata {
    name      = "argocd-server"
    namespace = helm_release.argocd.namespace
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/instance" = "argocd"
        "app.kubernetes.io/name"     = "argocd-server"
      }
    }
    policy_types = ["Ingress"]

    ingress {
      from {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = "traefik" }
        }
        pod_selector {
          match_labels = { "app.kubernetes.io/name" = "traefik" }
        }
      }
      ports {
        port     = "8080"
        protocol = "TCP"
      }
    }
  }
}
