locals {
  ssh_private_key = file(pathexpand(var.ssh_key))
  ssh_public_key  = trimspace(file(pathexpand("${var.ssh_key}.pub")))
  ssh_opts        = "-i ${pathexpand(var.ssh_key)} -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"

  system_script = templatefile("${path.module}/templates/system.sh.tftpl", {
    hostname         = var.name
    netbird_range    = var.netbird_range
    authorized_keys  = var.ssh_authorized_keys
    peer_ips         = var.peer_ips
    apparmor_profile = file("${path.module}/templates/apparmor-cri-containerd")
  })

  k3s_config = yamlencode(merge(
    {
      "node-name"        = var.name
      "node-ip"          = var.ip
      "node-external-ip" = var.ip
      "token"            = var.token
      "node-taint"       = var.taints
      # kubelet refuse de démarrer si les paramètres noyau diffèrent (posés par system.sh)
      "protect-kernel-defaults" = true
      "node-label"              = var.labels
      "kubelet-arg" = var.role == "server" ? [
        "kube-reserved=memory=2560Mi",
        "system-reserved=memory=512Mi",
        "eviction-hard=memory.available<500Mi,nodefs.available<5%,imagefs.available<5%",
        ] : [
        "kube-reserved=memory=768Mi",
        "system-reserved=memory=256Mi",
        "eviction-hard=memory.available<300Mi,nodefs.available<5%,imagefs.available<5%",
      ]
    },
    {
      server = {
        "tls-san"               = concat([var.ip], var.api_names)
        "flannel-backend"       = "wireguard-native" # trafic inter-nœuds chiffré
        "flannel-external-ip"   = true               # indispensable pour les nœuds derrière NAT 1:1 (ex. OCI)
        "secrets-encryption"    = true
        "write-kubeconfig-mode" = "0600"
        "disable"               = ["traefik"] # déployé par ArgoCD
      }
      agent = {
        "server" = "https://${var.server_ip}:6443"
      }
    }[var.role],
  ))
}

# Une fois par installation : attendre le nœud (sur le nouvel OS s'il vient d'être
# réinstallé) puis créer le compte ubuntu avec le compte initial du fournisseur.
resource "terraform_data" "bootstrap" {
  triggers_replace = var.rebuilt_at

  connection {
    host        = var.ip
    user        = var.initial_user
    private_key = local.ssh_private_key
  }

  provisioner "local-exec" {
    command     = "${path.module}/wait-ssh.sh ${var.initial_user}@${var.ip} ${can(tonumber(var.rebuilt_at)) ? var.rebuilt_at : 0}"
    environment = { SSH_OPTS = local.ssh_opts }
  }

  provisioner "file" {
    content     = templatefile("${path.module}/templates/admin-user.sh.tftpl", { ssh_public_key = local.ssh_public_key })
    destination = "/tmp/admin-user.sh"
  }

  provisioner "remote-exec" {
    inline = ["sudo bash /tmp/admin-user.sh && rm /tmp/admin-user.sh"]
  }
}

resource "terraform_data" "system" {
  triggers_replace = [terraform_data.bootstrap.id, sha256(local.system_script)]
  depends_on       = [terraform_data.netbird]

  lifecycle {
    precondition {
      condition     = contains([for k in var.ssh_authorized_keys : split(" ", k)[1]], split(" ", local.ssh_public_key)[1])
      error_message = "La clé utilisée par Terraform (${var.ssh_key}.pub) doit rester dans ssh_keys/, sinon il ne pourra plus se connecter."
    }
  }

  connection {
    host        = var.netbird_host
    user        = "ubuntu"
    private_key = local.ssh_private_key
  }

  provisioner "file" {
    content     = local.system_script
    destination = "/tmp/system.sh"
  }

  provisioner "remote-exec" {
    inline = ["sudo bash /tmp/system.sh && rm /tmp/system.sh"]
  }
}

# Une fois par installation, encore par l'IP publique : rejoindre le réseau NetBird (groupe k3s-nodes, via la setup key).
# Port WireGuard 51830 : 51820 est pris par flannel. DNS NetBird inutile sur un nœud.
resource "terraform_data" "netbird" {
  triggers_replace = terraform_data.bootstrap.id

  connection {
    host        = var.ip
    user        = "ubuntu"
    private_key = local.ssh_private_key
  }

  provisioner "file" {
    content     = var.netbird_setup_key
    destination = "/home/ubuntu/netbird.key"
  }

  provisioner "remote-exec" {
    inline = [
      "command -v netbird >/dev/null || curl -fsSL https://pkgs.netbird.io/install.sh | sudo sh",
      "sudo netbird up --setup-key-file /home/ubuntu/netbird.key --hostname ${var.name} --wireguard-port 51830 --disable-dns",
      "rm -f /home/ubuntu/netbird.key",
    ]
  }
}

resource "terraform_data" "k3s" {
  triggers_replace = [
    terraform_data.bootstrap.id,
    nonsensitive(sha256(local.k3s_config)),
    var.k3s_version,
  ]
  depends_on = [terraform_data.system]

  connection {
    host        = var.netbird_host
    user        = "ubuntu"
    private_key = local.ssh_private_key
  }

  provisioner "file" {
    content     = local.k3s_config
    destination = "/home/ubuntu/k3s.yaml"
  }

  provisioner "remote-exec" {
    inline = concat(
      [
        "sudo install -D -m 600 /home/ubuntu/k3s.yaml /etc/rancher/k3s/config.yaml && rm /home/ubuntu/k3s.yaml",
        "curl -sfL https://get.k3s.io | sudo env INSTALL_K3S_VERSION=${var.k3s_version} sh -s - ${var.role}",
        # L'installeur ne redémarre pas k3s si seul config.yaml a changé.
        "sudo systemctl restart ${var.role == "server" ? "k3s" : "k3s-agent"}",
      ],
      # Les agents se raccrochent seuls au server dès qu'il répond.
      var.role == "server" ? [
        "timeout 300 sh -c 'until sudo k3s kubectl get node ${var.name} >/dev/null 2>&1; do sleep 5; done'",
        "sudo k3s kubectl wait --for=condition=Ready node/${var.name} --timeout=300s",
      ] : [],
    )
  }
}
