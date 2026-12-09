output "reserved_ip" {
  description = "Постоянный IP узла: в inventory Ansible, сертификат и OPENAI_BASE_URL / NOTIFICATION_SERVICE_HOST бэкендов."
  value       = digitalocean_reserved_ip.edge.ip_address
}

output "droplet_ip" {
  description = "Собственный IP droplet. Меняется при пересоздании; исходящий трафик идёт с него."
  value       = digitalocean_droplet.edge.ipv4_address
}

output "ansible_inventory_hint" {
  description = "Строка для infra/ansible/inventory.yml."
  value       = "edge-1: { ansible_host: ${digitalocean_reserved_ip.edge.ip_address}, ansible_user: ops }"
}
