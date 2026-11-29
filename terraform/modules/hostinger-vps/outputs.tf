output "rebuilt_at" {
  value = { for name, t in time_static.rebuild : name => t.unix }
}
