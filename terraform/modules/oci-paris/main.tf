terraform {
  required_providers {
    oci = { source = "oracle/oci" }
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
    peer_ips        = var.peer_ips
  })
}

data "oci_identity_availability_domains" "this" {
  compartment_id = var.compartment_id
}

data "oci_core_images" "ubuntu" {
  compartment_id           = var.compartment_id
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"

  filter {
    name   = "display_name"
    values = ["^Canonical-Ubuntu-24\\.04-aarch64-"]
    regex  = true
  }
}

# Réseau dédié minimal (VCN Always Free, zéro NAT/LB payant).
resource "oci_core_vcn" "this" {
  compartment_id = var.compartment_id
  cidr_blocks    = ["10.20.0.0/16"]
  display_name   = "${var.name}-vcn"
  dns_label      = "ociparis"
}

resource "oci_core_internet_gateway" "this" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.name}-igw"
  enabled        = true
}

resource "oci_core_route_table" "this" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.name}-rt"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.this.id
  }
}

# Security List : UDP 51830 public (NetBird) + TCP 22 uniquement pour le bootstrap initial
# (ufw sur l'hôte ferme ensuite TCP 22 à tout ce qui ne vient pas de NetBird).
resource "oci_core_security_list" "this" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.name}-sl"

  egress_security_rules {
    protocol    = "all"
    destination = "0.0.0.0/0"
  }

  ingress_security_rules {
    protocol = "17" # UDP
    source   = "0.0.0.0/0"
    udp_options {
      min = 51830
      max = 51830
    }
  }

  ingress_security_rules {
    protocol = "6" # TCP (bootstrap SSH avant activation d'ufw)
    source   = "0.0.0.0/0"
    tcp_options {
      min = 22
      max = 22
    }
  }

  dynamic "ingress_security_rules" {
    for_each = toset(var.peer_ips)
    content {
      protocol = "17" # UDP (Flannel wireguard-native)
      source   = "${ingress_security_rules.value}/32"
      udp_options {
        min = 51820
        max = 51820
      }
    }
  }

  dynamic "ingress_security_rules" {
    for_each = toset(var.peer_ips)
    content {
      protocol = "6" # TCP (kubelet depuis les autres nœuds k3s)
      source   = "${ingress_security_rules.value}/32"
      tcp_options {
        min = 10250
        max = 10250
      }
    }
  }
}

resource "oci_core_subnet" "this" {
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.this.id
  cidr_block                 = "10.20.1.0/24"
  display_name               = "${var.name}-subnet"
  dns_label                  = "public"
  route_table_id             = oci_core_route_table.this.id
  security_list_ids          = [oci_core_security_list.this.id]
  prohibit_public_ip_on_vnic = false
}

# VM Always Free OCI (eu-paris-1) : Ampere A1.Flex 4 OCPU / 24 Go RAM / 100 Go (0,00 €/mois).
resource "oci_core_instance" "this" {
  availability_domain = data.oci_identity_availability_domains.this.availability_domains[0].name
  compartment_id      = var.compartment_id
  display_name        = var.name
  shape               = "VM.Standard.A1.Flex"

  shape_config {
    ocpus         = var.ocpus
    memory_in_gbs = var.memory_in_gbs
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = var.boot_volume_gb
    boot_volume_vpus_per_gb = 10
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.this.id
    assign_public_ip = true
    hostname_label   = "ociparis"
  }

  metadata = {
    ssh_authorized_keys = local.ssh_public_key
  }

  lifecycle {
    ignore_changes = [source_details[0].source_id]
  }
}

# Inscription NetBird par l'IP publique (avant activation d'ufw qui fermera le port 22 public).
resource "terraform_data" "netbird" {
  triggers_replace = oci_core_instance.this.id

  connection {
    host        = oci_core_instance.this.public_ip
    user        = "ubuntu"
    private_key = local.ssh_private_key
  }

  provisioner "local-exec" {
    command     = "${path.module}/wait-ssh.sh ubuntu@${oci_core_instance.this.public_ip}"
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

# Durcissement système, purge iptables-persistent OCI, podman et pare-feu ufw (SSH par NetBird uniquement).
resource "terraform_data" "system" {
  triggers_replace = [oci_core_instance.this.id, sha256(local.system_script)]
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
