output "instance_id" {
  value = google_compute_instance.this.instance_id
}

output "external_ip" {
  value = google_compute_instance.this.network_interface[0].access_config[0].nat_ip
}

output "zone" {
  value = google_compute_instance.this.zone
}

output "netbird_host" {
  value = var.netbird_host
}

output "netbird_ready_id" {
  value = terraform_data.netbird.id
}
