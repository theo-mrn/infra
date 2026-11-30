output "setup_key" {
  value     = netbird_setup_key.nodes.key
  sensitive = true
}

output "router_setup_key" {
  value     = netbird_setup_key.routers.key
  sensitive = true
}

output "vpn_exit_setup_key" {
  value     = netbird_setup_key.vpn_exit.key
  sensitive = true
}

output "vpn_exit_group_id" {
  value = netbird_group.vpn_exit.id
}
