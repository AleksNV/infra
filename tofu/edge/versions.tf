terraform {
  required_version = ">= 1.8"

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.100"
    }
  }

  # Состояние — в S3 Рег.облака. Параметры подключения не храним в коде:
  #   tofu init -backend-config=backend.hcl
  # (шаблон — backend.hcl.example). Ключи доступа к S3 — в
  # AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY.
  backend "s3" {}
}

# Токен DigitalOcean — переменная окружения DIGITALOCEAN_TOKEN.
provider "digitalocean" {}
