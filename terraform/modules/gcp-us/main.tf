terraform {
  required_providers {
    google = { source = "hashicorp/google" }
  }
}

locals {
  ssh_private_key = file(pathexpand(var.ssh_key))
  ssh_public_key  = trimspace(file(pathexpand("${var.ssh_key}.pub")))
  ssh_opts        = "-i ${pathexpand(var.ssh_key)} -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"

  system_script = templatefile("${path.module}/templates/system.sh.tftpl", {
    hostname        = var.name
    netbird_range   = var.netbird_range
    authorized_keys = var.ssh_authorized_keys
  })

  gatus_config = templatefile("${path.module}/templates/gatus.yaml.tftpl", {
    discord_webhook_url = var.discord_webhook_url
    gatus_domain        = var.gatus_domain
  })

  gatus_service = templatefile("${path.module}/templates/gatus.service.tftpl", {
    gatus_image = var.gatus_image
  })

  gatus_proxy_conf = templatefile("${path.module}/templates/gatus-proxy.conf.tftpl", {
    gatus_domain = var.gatus_domain
  })

  gatus_proxy_service = templatefile("${path.module}/templates/gatus-proxy.service.tftpl", {
    nginx_image = var.nginx_image
  })

  gatus_cert_script = templatefile("${path.module}/templates/gatus-cert.sh.tftpl", {
    gatus_domain = var.gatus_domain
    acme_email   = var.acme_email
    lego_image   = var.lego_image
  })

  cloudflare_env = "CF_DNS_API_TOKEN=${var.cloudflare_dns_token}\n"
}

# Seul port ouvert publiquement : NetBird (WireGuard UDP 51830).
resource "google_compute_firewall" "netbird_udp" {
  name      = "${var.name}-allow-netbird-udp"
  network   = "default"
  direction = "INGRESS"

  allow {
    protocol = "udp"
    ports    = ["51830"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = [var.name]
}

# VM Always Free GCP : e2-micro non-preemptible, us-east1, disque 30 Go pd-standard, réseau STANDARD.
resource "google_compute_instance" "this" {
  name                      = var.name
  machine_type              = "e2-micro"
  zone                      = var.zone
  tags                      = [var.name]
  can_ip_forward            = true
  allow_stopping_for_update = true

  boot_disk {
    auto_delete = true
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 30
      type  = "pd-standard"
    }
  }

  network_interface {
    network = "default"
    access_config {
      network_tier = "STANDARD"
    }
  }

  scheduling {
    preemptible         = false
    automatic_restart   = true
    on_host_maintenance = "MIGRATE"
    provisioning_model  = "STANDARD"
  }

  metadata = {
    enable-oslogin = "FALSE"
    ssh-keys       = "ubuntu:${local.ssh_public_key}"
  }
}

# Inscription NetBird par l'IP publique (avant activation d'ufw qui fermera le port 22 public).
resource "terraform_data" "netbird" {
  triggers_replace = google_compute_instance.this.instance_id
  depends_on       = [google_compute_firewall.netbird_udp]

  connection {
    host        = google_compute_instance.this.network_interface[0].access_config[0].nat_ip
    user        = "ubuntu"
    private_key = local.ssh_private_key
  }

  provisioner "local-exec" {
    command     = "${path.module}/wait-ssh.sh ubuntu@${google_compute_instance.this.network_interface[0].access_config[0].nat_ip}"
    environment = { SSH_OPTS = local.ssh_opts }
  }

  provisioner "file" {
    content     = var.netbird_setup_key
    destination = "/home/ubuntu/netbird.key"
  }

  provisioner "remote-exec" {
    inline = [
      "command -v netbird >/dev/null || curl -fsSL https://pkgs.netbird.io/install.sh | sudo sh",
      "sudo netbird up --setup-key-file /home/ubuntu/netbird.key --hostname ${var.name} --wireguard-port 51830",
      "rm -f /home/ubuntu/netbird.key",
    ]
  }
}

# Durcissement système, swap 2 Go, podman et pare-feu ufw (SSH et Gatus par NetBird uniquement).
resource "terraform_data" "system" {
  triggers_replace = [google_compute_instance.this.instance_id, sha256(local.system_script)]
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

  provisioner "local-exec" {
    command     = "${path.module}/wait-ssh.sh ubuntu@${var.netbird_host}"
    environment = { SSH_OPTS = local.ssh_opts }
  }

  provisioner "file" {
    content     = local.system_script
    destination = "/tmp/system.sh"
  }

  provisioner "remote-exec" {
    inline = ["sudo bash /tmp/system.sh && rm /tmp/system.sh"]
  }
}

# Gatus (monitoring HTTP/TLS externe + alertes Discord) en HTTPS natif via certificat Let's Encrypt DNS-01 (lego one-shot).
resource "terraform_data" "gatus" {
  triggers_replace = [
    google_compute_instance.this.instance_id,
    nonsensitive(sha256(local.gatus_config)),
    sha256(local.gatus_service),
    sha256(local.gatus_proxy_conf),
    sha256(local.gatus_proxy_service),
    nonsensitive(sha256(local.cloudflare_env)),
    sha256(local.gatus_cert_script),
    file("${path.module}/templates/gatus-cert.service"),
    file("${path.module}/templates/gatus-cert.timer"),
    var.gatus_image,
    var.nginx_image,
    var.lego_image,
    var.gatus_domain,
  ]
  depends_on = [terraform_data.system]

  connection {
    host        = var.netbird_host
    user        = "ubuntu"
    private_key = local.ssh_private_key
  }

  provisioner "local-exec" {
    command     = "sleep 4 && ${path.module}/wait-ssh.sh ubuntu@${var.netbird_host}"
    environment = { SSH_OPTS = local.ssh_opts }
  }

  provisioner "file" {
    content     = local.cloudflare_env
    destination = "/tmp/cloudflare.env"
  }

  provisioner "file" {
    content     = local.gatus_cert_script
    destination = "/tmp/gatus-cert.sh"
  }

  provisioner "file" {
    source      = "${path.module}/templates/gatus-cert.service"
    destination = "/tmp/gatus-cert.service"
  }

  provisioner "file" {
    source      = "${path.module}/templates/gatus-cert.timer"
    destination = "/tmp/gatus-cert.timer"
  }

  provisioner "file" {
    content     = local.gatus_config
    destination = "/tmp/gatus.yaml"
  }

  provisioner "file" {
    content     = local.gatus_service
    destination = "/tmp/gatus.service"
  }

  provisioner "file" {
    content     = local.gatus_proxy_conf
    destination = "/tmp/gatus-nginx.conf"
  }

  provisioner "file" {
    content     = local.gatus_proxy_service
    destination = "/tmp/gatus-proxy.service"
  }

  provisioner "remote-exec" {
    inline = [
      "set -eu",
      "sudo install -D -m 600 -o root -g root /tmp/cloudflare.env /etc/gatus/cloudflare.env && rm -f /tmp/cloudflare.env",
      "sudo install -D -m 700 -o root -g root /tmp/gatus-cert.sh /usr/local/sbin/gatus-cert.sh && rm -f /tmp/gatus-cert.sh",
      "sudo install -D -m 644 -o root -g root /tmp/gatus-cert.service /etc/systemd/system/gatus-cert.service && rm -f /tmp/gatus-cert.service",
      "sudo install -D -m 644 -o root -g root /tmp/gatus-cert.timer /etc/systemd/system/gatus-cert.timer && rm -f /tmp/gatus-cert.timer",
      "sudo install -D -m 600 -o 65001 -g 65001 /tmp/gatus.yaml /etc/gatus/config.yaml && rm -f /tmp/gatus.yaml",
      "sudo install -D -m 644 -o root -g root /tmp/gatus.service /etc/systemd/system/gatus.service && rm -f /tmp/gatus.service",
      "sudo install -D -m 640 -o root -g 65001 /tmp/gatus-nginx.conf /etc/gatus/nginx.conf && rm -f /tmp/gatus-nginx.conf",
      "sudo install -D -m 644 -o root -g root /tmp/gatus-proxy.service /etc/systemd/system/gatus-proxy.service && rm -f /tmp/gatus-proxy.service",
      "sudo podman pull ${var.lego_image}",
      "sudo podman pull ${var.gatus_image}",
      "sudo podman pull ${var.nginx_image}",
      "sudo /usr/local/sbin/gatus-cert.sh",
      "sudo systemctl daemon-reload",
      "sudo systemctl enable --now gatus-cert.timer",
      "sudo systemctl enable gatus gatus-proxy",
      "sudo systemctl restart gatus gatus-proxy",
    ]
  }
}
