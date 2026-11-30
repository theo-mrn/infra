# Pairs NetBird dans le cluster : relais vers les Services/pods (2 réplicas, Europe) et exit node
# VPN perso. Ils remplacent les rôles NetBird qu'avaient les nœuds (voir modules/netbird).
terraform {
  required_providers {
    kubernetes = { source = "hashicorp/kubernetes" }
  }
}

locals {
  labels_router = { "app.kubernetes.io/name" = "netbird-router" }
  labels_exit   = { "app.kubernetes.io/name" = "netbird-exit" }
}

resource "kubernetes_namespace_v1" "netbird" {
  metadata {
    name = "netbird"
  }
}

resource "kubernetes_secret_v1" "setup_keys" {
  metadata {
    name      = "netbird-setup-keys"
    namespace = kubernetes_namespace_v1.netbird.metadata[0].name
  }
  data = {
    router   = var.router_setup_key
    vpn-exit = var.vpn_exit_setup_key
  }
}

resource "kubernetes_deployment_v1" "router" {
  metadata {
    name      = "netbird-router"
    namespace = kubernetes_namespace_v1.netbird.metadata[0].name
    labels    = local.labels_router
  }

  spec {
    replicas = 2
    selector {
      match_labels = local.labels_router
    }

    template {
      metadata {
        labels = local.labels_router
      }

      spec {
        automount_service_account_token = false

        affinity {
          # Europe seulement (Singapour : ~160 ms), un réplica par nœud.
          node_affinity {
            required_during_scheduling_ignored_during_execution {
              node_selector_term {
                match_expressions {
                  key      = "topology.kubernetes.io/region"
                  operator = "In"
                  values   = ["eu"]
                }
              }
            }
          }
          pod_anti_affinity {
            required_during_scheduling_ignored_during_execution {
              label_selector {
                match_labels = local.labels_router
              }
              topology_key = "kubernetes.io/hostname"
            }
          }
        }

        container {
          name  = "netbird"
          image = var.image

          env {
            name = "NB_SETUP_KEY"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.setup_keys.metadata[0].name
                key  = "router"
              }
            }
          }
          env {
            name = "NB_HOSTNAME"
            value_from {
              field_ref {
                field_path = "metadata.name"
              }
            }
          }
          env {
            name  = "NB_DISABLE_DNS"
            value = "true"
          }
          env {
            name  = "NB_DISABLE_CLIENT_ROUTES"
            value = "true"
          }
          env {
            name  = "NB_LOG_FILE"
            value = "console"
          }

          security_context {
            capabilities {
              add = ["NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"]
            }
          }

          resources {
            requests = { cpu = "20m", memory = "64Mi" }
            limits   = { memory = "256Mi" }
          }

          volume_mount {
            name       = "state"
            mount_path = "/var/lib/netbird"
          }
        }

        volume {
          name = "state"
          empty_dir {}
        }
      }
    }
  }
}

resource "kubernetes_deployment_v1" "vpn_exit" {
  metadata {
    name      = "netbird-exit"
    namespace = kubernetes_namespace_v1.netbird.metadata[0].name
    labels    = local.labels_exit
  }

  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = local.labels_exit
    }

    template {
      metadata {
        labels = local.labels_exit
      }

      spec {
        automount_service_account_token = false
        # Le trafic sort avec l'IP publique de ce nœud.
        node_selector = { "kubernetes.io/hostname" = var.vpn_exit_node }

        container {
          name  = "netbird"
          image = var.image

          env {
            name = "NB_SETUP_KEY"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.setup_keys.metadata[0].name
                key  = "vpn-exit"
              }
            }
          }
          env {
            name  = "NB_HOSTNAME"
            value = "vpn-exit-${var.vpn_exit_node}"
          }
          env {
            name  = "NB_DISABLE_DNS"
            value = "true"
          }
          env {
            name  = "NB_DISABLE_CLIENT_ROUTES"
            value = "true"
          }
          env {
            name  = "NB_LOG_FILE"
            value = "console"
          }

          security_context {
            capabilities {
              add = ["NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"]
            }
          }

          resources {
            requests = { cpu = "20m", memory = "64Mi" }
            limits   = { memory = "256Mi" }
          }

          volume_mount {
            name       = "state"
            mount_path = "/var/lib/netbird"
          }
        }

        volume {
          name = "state"
          empty_dir {}
        }
      }
    }
  }
}

# L'exit node n'a accès qu'à Internet : ni réseaux privés (pods, Services, NetBird), ni
# métadonnées cloud, ni IP des nœuds. Remplace l'ancienne table nftables netbird_exit_guard.
resource "kubernetes_network_policy_v1" "vpn_exit" {
  metadata {
    name      = "netbird-exit"
    namespace = kubernetes_namespace_v1.netbird.metadata[0].name
  }

  spec {
    pod_selector {
      match_labels = local.labels_exit
    }
    policy_types = ["Egress"]

    egress {
      to {
        ip_block {
          cidr = "0.0.0.0/0"
          except = concat(
            ["10.0.0.0/8", "100.64.0.0/10", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16"],
            [for ip in var.node_ips : "${ip}/32"],
          )
        }
      }
    }

    # Résolution DNS (api.netbird.io, relais) par CoreDNS.
    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = "kube-system" }
        }
        pod_selector {
          match_labels = { "k8s-app" = "kube-dns" }
        }
      }
      ports {
        port     = "53"
        protocol = "UDP"
      }
      ports {
        port     = "53"
        protocol = "TCP"
      }
    }
  }
}
