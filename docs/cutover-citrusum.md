# Переключение Citrusum на общий фронт

Сейчас на ru-1 (89.108.81.66) порты 80/443 держит `citrusum-caddy`, а
compose, Caddyfile и env Citrusum пишет CI его репозиториев в
`~deploy/citrusum`. После переключения:

- 80/443 держит `front-caddy` (infra), сертификаты Citrusum переезжают к нему
  без перевыпуска;
- стек Citrusum живёт в `~deploy/apps/citrusum`, его ведёт infra;
- CI Citrusum только собирает образ и вызывает `deploy.sh` своим ключом.

Простой: 1–2 минуты (пересоздаются Caddy, бэкенд и Strapi; Strapi стартует
до минуты). Лучше ночью.

## 1. Подготовка (без простоя)

1. **Репозиторий.** Эта папка — отдельный репозиторий вне организаций
   citrusum и seonsai. Пароль vault: `~/.ansible/infra-vault-pass`.
   `group_vars/edge/vault.yml` перенесён из `seonsai/infra` и зашифрован
   прежним паролем — положите его в этот файл.

2. **Ключ CI Citrusum:**

   ```bash
   ssh-keygen -t ed25519 -N '' -C citrusum-ci -f ~/.ssh/citrusum_ci
   ```

   `~/.ssh/citrusum_ci.pub` → `ci_ssh_public_keys` в
   `ansible/projects/citrusum/project.yml`.

3. **Вход Ansible на сервер по ключу.** Сейчас root входит по паролю.
   Положите свой ключ, чтобы не вводить пароль на каждом шаге:

   ```bash
   ssh-copy-id -i ~/.ssh/<ваш ключ>.pub root@89.108.81.66
   ```

   Вход по паролю при этом остаётся: SSH роль не трогает
   (`common_ssh_manage: false`).

4. **Первый прогон — база и фронт, без проектов.** В `host_vars/ru-1.yml`
   `host_projects: []` и `front_active: false`:

   ```bash
   cd ansible
   ansible-playbook playbooks/apps.yml --check --diff
   ansible-playbook playbooks/apps.yml
   ```

   Что произойдёт: пакеты и fail2ban, сеть `front`, копия сертификатов
   `citrusum_caddy_data` → `front_caddy_data`, файлы фронта в
   `~deploy/front`, `/usr/local/bin/project-deploy`. Ни один контейнер не
   перезапускается, `authorized_keys` не меняется.

5. **CI Citrusum — подготовить, не мержить.** В каждом репозитории ветка, где
   job `deploy` заменён на job из [ci/project-deploy.yml](../ci/project-deploy.yml):

   | Репозиторий | `IMAGE_NAME` | `IMAGE_VAR` | Что ещё убрать |
   |---|---|---|---|
   | server | `citrusum-backend` | `BACKEND_IMAGE` | копирование compose и Caddyfile, `ENV_FILE` |
   | cabinet | `citrusum-cabinet` | `CABINET_IMAGE` | |
   | admin | `citrusum-admin` | `ADMIN_IMAGE` | |
   | site | `citrusum-site` | `SITE_IMAGE` | (`ENV_FILE` для сборки остаётся) |
   | strapi | `citrusum-cms` | `CMS_IMAGE` | `CMS_ENV_FILE` |

   `server/deploy/docker-compose.prod.yml` и `server/deploy/Caddyfile` после
   переключения не нужны: их место — `ansible/projects/citrusum/`. `deploy-usa.yml`
   не трогаем.

   Секреты в каждом репозитории: `DEPLOY_HOST=89.108.81.66`,
   `DEPLOY_SSH_KEY` (`~/.ssh/citrusum_ci`), `DEPLOY_SSH_KNOWN_HOSTS`
   (`ssh-keyscan -t ed25519 89.108.81.66`).

## 2. Переключение

1. **Заморозка.** Никаких пушей в master репозиториев Citrusum до конца.
2. В `host_vars/ru-1.yml`:

   ```yaml
   front_active: true
   host_projects: [citrusum]
   ```

3. Посмотреть изменения:

   ```bash
   ansible-playbook playbooks/apps.yml --check --diff
   ```

   Ожидаемо: новый `~deploy/apps/citrusum` (compose, Caddyfile, deploy.sh),
   маршрут `front/caddy/sites/citrusum.caddy`, `authorized_keys` deploy —
   только ключ `citrusum_ci` с `project-deploy citrusum` (старый ключ CI с
   полным доступом удаляется, копия файла остаётся рядом).

4. Применить:

   ```bash
   ansible-playbook playbooks/apps.yml
   ```

   Порядок внутри: файлы проекта (`.images.env`, `backend.env`, `cms.env`
   копируются из `~deploy/citrusum`) → `deploy.sh` пересоздаёт стек
   `citrusum` уже без портов → фронт запускается на 80/443.

## 3. Проверка

```bash
for d in citrusum.ru app.citrusum.ru admin.citrusum.ru cms.citrusum.ru; do
  curl -sS -o /dev/null -w "%{http_code} $d\n" https://$d/
done
curl -sS https://app.citrusum.ru/api/v1/health   # или любой открытый эндпоинт API
```

- Сертификаты те же, что были (`curl -vI https://app.citrusum.ru 2>&1 | grep expire`).
- Вход в кабинет и админку, админка Strapi.
- В журнале бэкенда реальные IP клиентов, а не 172.x:
  `docker logs citrusum-backend --since 5m | grep -i ip`. Это важно для
  проверки IP вебхуков Тинькофф.
- `docker logs front-caddy --since 5m` — без ошибок выпуска сертификатов.

## 4. После

1. Смержить ветки CI, запустить `deploy` в server вручную (workflow_dispatch)
   и убедиться, что деплой проходит.
2. Через неделю без проблем:
   - перенести `backend.env` и `cms.env` в `projects/citrusum/secrets/` (`ansible-vault create`)
     (`ssh root@89.108.81.66 cat /home/deploy/apps/citrusum/backend.env`) и
     убрать `migrate_from` из `project.yml`;
   - удалить старую папку `~deploy/citrusum` и том `citrusum_caddy_data`;
   - удалить секреты `ENV_FILE`, `CMS_ENV_FILE`, `SSH_HOST`, `SSH_KEY`,
     `GHCR_USERNAME`, `GHCR_TOKEN` из репозиториев Citrusum.

## Откат

Старые файлы и том с сертификатами остаются нетронутыми, поэтому откат —
вернуть старый Caddy на порты:

```bash
ssh root@89.108.81.66
cd /home/deploy/front && sudo -u deploy docker compose down
cd /home/deploy/citrusum && sudo -u deploy docker compose \
  --env-file backend.env --env-file .images.env -f docker-compose.prod.yml \
  --profile cms up -d caddy backend cms
# ключ старого CI:
ls /home/deploy/.ssh/authorized_keys.*~   # копия до переключения
cp /home/deploy/.ssh/authorized_keys.<время>~ /home/deploy/.ssh/authorized_keys
```

И в `host_vars/ru-1.yml` вернуть `front_active: false`, `host_projects: []`,
чтобы следующий прогон Ansible не переключил всё снова.
