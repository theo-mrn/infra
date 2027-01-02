output "instance_id" {
  value = oci_core_instance.this.id
}

output "public_ip" {
  value = oci_core_instance.this.public_ip
}

output "private_ip" {
  value = oci_core_instance.this.private_ip
}

output "availability_domain" {
  value = oci_core_instance.this.availability_domain
}

output "image_name" {
  value = data.oci_core_images.ubuntu.images[0].display_name
}
