# Зарубежный узел (edge): ai-service и notify-service

Общие сервисы для всех проектов. Узел описан в `tofu/edge` (droplet, IP, фаервол)
и `ansible/roles/edge` (конфиги, секреты, сертификат, compose).

## Что нужно

- OpenTofu ≥ 1.8 (`brew install opentofu`). Terraform тоже подойдёт, но
  его реестр из РФ недоступен.
- Ansible ≥ 2.15 (`brew install ansible` или `pip install ansible-core`).
- Токен DigitalOcean с правами на droplets, reserved IPs, firewalls,
  SSH keys и tags.
- Ключи S3 Рег.облака и приватный бакет под состояние OpenTofu.
- SSH-ключи: свой (пользователь `ops`) и отдельный для CI (пользователь
  `deploy`).

## Первый запуск узла

### 1. Узел в DigitalOcean

```bash
cd tofu/edge
cp backend.hcl.example backend.hcl            # бакет и адрес S3 Рег.облака
cp terraform.tfvars.example terraform.tfvars  # ключи и IP сервера в РФ
export DIGITALOCEAN_TOKEN=...
export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=...   # ключи S3 Рег.облака
tofu init -backend-config=backend.hcl
tofu apply
tofu output -raw reserved_ip
```

`.terraform.lock.hcl` после первого `init` закоммитьте: он фиксирует
версию провайдера.

### 2. Настройка узла

```bash
cd ../../ansible
ansible-galaxy collection install -r requirements.yml -p .collections
```

1. В `inventory.yml` для `edge-1` укажите `ansible_host` = `reserved_ip`.
2. Создайте и зашифруйте секреты:

   ```bash
   cp group_vars/edge/vault.yml.example group_vars/edge/vault.yml
   # заполнить: ключ OpenAI, токены клиентов (openssl rand -hex 32), бот
   ansible-vault encrypt group_vars/edge/vault.yml
   ```

   Пароль vault храните вне репозитория, например в менеджере паролей и
   в `~/.ansible/infra-vault-pass`
   (`export ANSIBLE_VAULT_PASSWORD_FILE=~/.ansible/infra-vault-pass`).
3. Проверьте `callback_url` проектов в `edge_notify_projects`
   (`group_vars/edge/main.yml`): туда notify-service пересылает апдейты ботов.
4. Запустите роль:

   ```bash
   ansible-playbook playbooks/edge.yml
   ```

   Роль выпустит сертификат на IP узла и положит его публичную часть в
   `infra/out/ai-service.cer`.

### 3. Сертификат в vault

Сохраните пару сертификат + ключ в vault. Тогда пересоздание droplet
не поменяет сертификат, и бэкенды не придётся пересобирать.

Пару пишем в vault прямо с узла одной командой, **без редактора и буфера
обмена**: при ручной вставке редактор может исказить PEM, и роль запишет
на узел нечитаемый сертификат. Из папки `infra/ansible`:

```bash
export ANSIBLE_VAULT_PASSWORD_FILE=~/.ansible/infra-vault-pass
{
  ansible-vault view group_vars/edge/vault.yml; echo
  echo "vault_edge_tls_cert_pem: |"
  ssh -i ~/.ssh/seonsai_ops ops@<IP> sudo cat /home/deploy/edge/tls/cert.pem | sed 's/^/  /'
  echo "vault_edge_tls_key_pem: |"
  ssh -i ~/.ssh/seonsai_ops ops@<IP> sudo cat /home/deploy/edge/tls/key.pem | sed 's/^/  /'
} | ansible-vault encrypt --output group_vars/edge/vault.yml.new -
```

Проверка до подмены — сертификат читается, совпадает с выгруженным и
подходит к ключу:

```bash
V=group_vars/edge/vault.yml.new
blk() { ansible-vault view $V | awk -v k="$1" '$0 ~ "^"k":" {f=1; next} f && /^[^ ]/ {f=0} f {sub(/^  /, ""); print}'; }
blk vault_edge_tls_cert_pem | openssl x509 -noout -enddate -fingerprint -sha256
openssl x509 -in ../out/ai-service.cer -noout -enddate -fingerprint -sha256
[ "$(blk vault_edge_tls_cert_pem | openssl x509 -noout -pubkey)" = "$(blk vault_edge_tls_key_pem | openssl pkey -pubout)" ] && echo "ключ подходит"
```

Если отпечатки совпали и ключ подходит:

```bash
mv group_vars/edge/vault.yml.new group_vars/edge/vault.yml
ansible-playbook playbooks/edge.yml     # changed=0, «Сертификат из vault» — ok
```

Если в vault уже есть блоки `vault_edge_tls_*` (например, после
перевыпуска), сначала уберите их:

```bash
ansible-vault view group_vars/edge/vault.yml \
| awk '/^vault_edge_tls_(cert|key)_pem:/ {skip=1; next} skip && /^[^ \t]/ {skip=0} !skip' \
| ansible-vault encrypt --output group_vars/edge/vault.yml.new -
mv group_vars/edge/vault.yml.new group_vars/edge/vault.yml
```

Перевыпуск сертификата (раз в ~2 года — срок 820 дней, больше macOS не
принимает): убрать блоки из vault → `ansible-playbook playbooks/edge.yml -e
'{"edge_cert_force": true}'` → снова этот раздел → шаг 4.

### 4. Бэкенды проектов

1. Скопируйте `out/ai-service.cer` в `server/deploy/certs/ai-service.cer`
   репозитория проекта (Seonsai) и закоммитьте: его Dockerfile добавляет всё
   из `deploy/certs` в доверенные.
2. В `backend.env` проекта (`ansible-vault edit ansible/projects/<проект>/secrets/backend.env`):

   ```
   OPENAI_BASE_URL=https://<IP>/openai/v1
   OPENAI_API_KEY=<vault_ai_tokens.<клиент>[0]>
   OPENAI_PROXY_URL=
   NOTIFICATION_SERVICE_HOST=https://<IP>:8443
   NOTIFICATION_GATEWAY_API_TOKEN=<vault_notify.<проект>.api_tokens[0]>
   NOTIFICATION_GATEWAY_CALLBACK_TOKEN=<vault_notify.<проект>.callback_token>
   TELEGRAM_BOT_USERNAME=<имя бота>
   ```

3. `ansible-playbook playbooks/apps.yml --tags projects` — пересоздаст бэкенд
   с новым `backend.env`.

### 5. Деплой сервисов узла

У `ai-service` и `notify-service` свой самостоятельный workflow
(`.github/workflows/deploy.yml` в их репозиториях): тесты → образ в GHCR →
`deploy.sh` на узле. Секреты репозитория:

| Секрет | Значение |
|---|---|
| `EDGE_SSH_HOST` | reserved IP узла |
| `EDGE_SSH_KEY` | приватный ключ CI (публичная часть — `deploy_ssh_public_keys` в tfvars) |

Образ узел качает временным `GITHUB_TOKEN` запуска, PAT не нужен.

### 6. Проверка связи с серверов проектов

```bash
ansible-playbook playbooks/check.yml
```

С серверов проектов запрашивает `/healthz` обоих сервисов по IP и проверяет
сертификат так же, как бэкенд.
