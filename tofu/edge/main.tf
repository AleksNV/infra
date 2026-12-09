locals {
  tags = ["seonsai", "edge"]

  user_data = templatefile("${path.module}/cloud-init.yaml.tftpl", {
    ops_keys    = var.ops_ssh_public_keys
    deploy_keys = var.deploy_ssh_public_keys
    swap_mb     = var.swap_mb
  })
}

resource "digitalocean_tag" "this" {
  for_each = toset(local.tags)
  name     = each.value
}

resource "digitalocean_ssh_key" "ops" {
  count      = length(var.ops_ssh_public_keys)
  name       = "${var.name}-ops-${count.index}"
  public_key = var.ops_ssh_public_keys[count.index]
}

resource "digitalocean_droplet" "edge" {
  name       = var.name
  region     = var.region
  size       = var.size
  image      = var.image
  monitoring = true
  ipv6       = false
  ssh_keys   = digitalocean_ssh_key.ops[*].fingerprint
  tags       = [for t in digitalocean_tag.this : t.id]

  user_data = local.user_data

  lifecycle {
    # cloud-init на DigitalOcean читает user-data не как UTF-8: любой не-ASCII
    # символ (кириллица в комментарии, «умные» кавычки в ключе) ломает YAML,
    # и весь конфиг молча отбрасывается — сервер поднимается без ops и с root.
    precondition {
      condition     = can(regex("^[\\x09\\x0A\\x0D\\x20-\\x7E]*$", local.user_data))
      error_message = "cloud-init user-data must be ASCII-only: check cloud-init.yaml.tftpl and the SSH keys in terraform.tfvars."
    }

    # cloud-init отрабатывает один раз при создании, а дальше сервер ведёт
    # Ansible. Правка шаблона или новый образ ОС не должны пересоздавать
    # droplet. Пересоздать осознанно: tofu apply -replace=digitalocean_droplet.edge
    ignore_changes = [user_data, image, ssh_keys]
  }
}

# Постоянный адрес узла. Сертификат ai-service и notify-service выпущен на
# этот IP, а бэкенды проектов ходят по нему. Reserved IP переживает
# пересоздание droplet, поэтому сертификат и доверие к нему не меняются.
resource "digitalocean_reserved_ip" "edge" {
  region = var.region

  lifecycle {
    prevent_destroy = true
  }
}

resource "digitalocean_reserved_ip_assignment" "edge" {
  ip_address = digitalocean_reserved_ip.edge.ip_address
  droplet_id = digitalocean_droplet.edge.id
}

# Облачный фаервол работает снаружи droplet, поэтому Docker не может
# открыть порт в обход него (в отличие от ufw).
resource "digitalocean_firewall" "edge" {
  name        = var.name
  droplet_ids = [digitalocean_droplet.edge.id]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = var.ssh_allowed_cidrs
  }

  dynamic "inbound_rule" {
    for_each = var.service_ports
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = var.service_open_to_all ? ["0.0.0.0/0", "::/0"] : var.service_allowed_cidrs
    }
  }

  inbound_rule {
    protocol         = "icmp"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}
