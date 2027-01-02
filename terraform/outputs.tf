output "ssh" {
  description = "SSH par NetBird (client NetBird connecté), alias définis dans ssh_config"
  value = merge(
    { for name, n in local.nodes : name => "ssh ${name}" },
    {
      "gcp-us"    = "ssh gcp-us"
      "oci-paris" = "ssh oci-paris"
    },
  )
}

output "kubectl" {
  description = "API k3s joignable par NetBird (client NetBird connecté)"
  value       = "export KUBECONFIG=${abspath(path.module)}/kubeconfig.yml"
}

output "gatus" {
  description = "Interface Gatus en HTTPS (monitoring externe, DNS privé NetBird uniquement)"
  value       = "https://${var.gatus_domain}"
}

output "vpn_exit_us" {
  description = "Activer l'exit node US (GCP us-east1) en plus des routes k3s"
  value       = "netbird networks select -a vpn-exit-us"
}
