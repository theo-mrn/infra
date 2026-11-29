output "ssh" {
  value = { for name, n in local.nodes : name => "ssh ubuntu@${n.ip}" }
}

output "kubectl" {
  description = "L'API k3s n'est ouverte qu'aux nœuds : on passe par un tunnel SSH."
  value       = "ssh -fN -L 6443:127.0.0.1:6443 ubuntu@${local.nodes[local.server].ip} && export KUBECONFIG=${abspath(path.module)}/kubeconfig.yml"
}
