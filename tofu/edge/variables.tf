variable "name" {
  description = "Имя узла: droplet, firewall и теги."
  type        = string
  default     = "seonsai-edge"
}

variable "region" {
  description = "Регион DigitalOcean. fra1 (Франкфурт) или ams3 (Амстердам) — рядом с OpenAI и с хорошим каналом до РФ."
  type        = string
  default     = "fra1"
}

variable "size" {
  description = "Тариф droplet. Тонким прокси хватает минимального."
  type        = string
  default     = "s-1vcpu-1gb"
}

variable "image" {
  description = "Образ ОС. Роли Ansible рассчитаны на Ubuntu 24.04."
  type        = string
  default     = "ubuntu-24-04-x64"
}

variable "ops_ssh_public_keys" {
  description = "Публичные SSH-ключи администраторов: пользователь ops с sudo, через него работает Ansible."
  type        = list(string)

  validation {
    condition     = length(var.ops_ssh_public_keys) > 0
    error_message = "Нужен хотя бы один ключ администратора, иначе на сервер не попасть."
  }
}

variable "deploy_ssh_public_keys" {
  description = "Публичные SSH-ключи CI: пользователь deploy без sudo, только docker."
  type        = list(string)
  default     = []
}

variable "service_allowed_cidrs" {
  description = "Кому открыты порты сервисов (443 — ai-service, 8443 — notify-service): IP серверов проектов в виде x.x.x.x/32."
  type        = list(string)

  validation {
    condition     = length(var.service_allowed_cidrs) > 0 && !contains(var.service_allowed_cidrs, "0.0.0.0/0")
    error_message = "Порты сервисов открываются только для конкретных адресов, не для всех."
  }
}

variable "service_open_to_all" {
  description = "Открыть порты сервисов всем адресам (на время разработки): доступ остаётся только по токенам клиентов. В проде — false, пускаем только service_allowed_cidrs."
  type        = bool
  default     = false
}

variable "ssh_allowed_cidrs" {
  description = "Кому открыт SSH. По умолчанию всем: деплой идёт с раннеров GitHub, у которых нет постоянных адресов. Вход только по ключу, перебор режет fail2ban."
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}

variable "service_ports" {
  description = "Порты сервисов на узле."
  type        = list(number)
  default     = [443, 8443]
}

variable "swap_mb" {
  description = "Размер swap-файла, МБ (0 — без swap). На 1 ГБ RAM запас не помешает."
  type        = number
  default     = 1024
}
