locals {
  ssh_opts = "-i ${pathexpand(var.ssh_key)} -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"

  sha256_by_arch = {
    amd64 = "fd42696db8287c95f284d092d6377552d87079fdd248a22016602863d573919b"
    arm64 = "defe3c4f0f1f97cead28f280d0792e430d4bc60ca2a441bc5f6362931b51fff7"
  }

  # L'agent ne doit jamais être plus récent que le manager : mettre à jour le manager d'abord.
  install_script = templatefile("${path.module}/templates/install.sh.tftpl", {
    name    = var.name
    version = "5.0.0"
    arch    = var.arch
    sha256  = local.sha256_by_arch[var.arch]
  })
}

resource "terraform_data" "agent" {
  triggers_replace = [
    var.node_id,
    var.manager_address,
    sha256(local.install_script),
    filesha256("${path.module}/enroll.sh"),
  ]

  connection {
    host        = var.netbird_host
    user        = "ubuntu"
    private_key = file(pathexpand(var.ssh_key))
  }

  provisioner "file" {
    content     = local.install_script
    destination = "/home/ubuntu/wazuh-agent.sh"
  }

  provisioner "local-exec" {
    command = "bash ${path.module}/enroll.sh ubuntu@${var.netbird_host} ${var.name} ${var.manager_address}"
    environment = {
      SSH_OPTS   = local.ssh_opts
      KUBECONFIG = var.kubeconfig
    }
  }
}
