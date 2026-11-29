output "ssh" {
  description = "SSH par NetBird (client NetBird connecté), alias définis dans ssh_config"
  value       = { for name, n in local.nodes : name => "ssh ${name}" }
}

output "kubectl" {
  description = "API k3s joignable par NetBird (client NetBird connecté)"
  value       = "export KUBECONFIG=${abspath(path.module)}/kubeconfig.yml"
}
