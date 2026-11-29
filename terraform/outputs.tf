output "ssh" {
  value = { for name, n in local.nodes : name => "ssh ubuntu@${n.ip}" }
}

output "kubectl" {
  description = "API k3s joignable par NetBird (client NetBird connecté)"
  value       = "export KUBECONFIG=${abspath(path.module)}/kubeconfig.yml"
}
