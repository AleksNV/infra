# Новый проект на сервере

На примере Seonsai — он заезжает на ru-1 вторым, после
[переключения Citrusum](cutover-citrusum.md).

## 1. Описание

`ansible/projects/<имя>/`:

- `project.yml` — домены, сервисы, проверки, файлы секретов (поля — в README);
- `compose.yaml.j2` — стек. Обязательно: `name: <имя>`, веб-сервис в сети
  `{{ front_network }}` с алиасом `<имя>-web`, без `ports`;
- `Caddyfile.j2` — внутренний Caddy: адреса `http://<домен>`, в глобальных
  настройках `auto_https off` и `trusted_proxies static private_ranges`
  (иначе бэкенд увидит IP фронта вместо клиента, а PHP за ним — http вместо https);
- `secrets/<имя файла>` — файлы секретов (`backend.env`, …), каждый зашифрован
  ansible-vault (`ansible-vault create`), шаблоны — `*.example`.

Тяжёлым сервисам — `mem_limit`, чтобы проекты не делили память вслепую.

## 2. База

Postgres — на общем кластере Рег.облака (`79.174.89.251:15265`, там же база
Citrusum). В панели Рег.облака:

1. база `<имя>` и пользователь `<имя>` с доступом только к ней;
2. в `POSTGRES_DSN` проекта — этот пользователь, не `citrusum`;
3. если у кластера список разрешённых IP — IP сервера проектов в нём.

Справочные данные (настройки, промпты, цены моделей, тарифы) переносятся
отдельно: миграции создают пустые таблицы.

## 3. Домены

A-записи всех `domains` — на IP сервера проектов. Фронт выпустит сертификаты
при первом запросе к домену; пока записи не смотрят на сервер, выпуск будет
падать в журнале фронта — это не мешает другим проектам.

## 4. Ключ CI

```bash
ssh-keygen -t ed25519 -N '' -C <имя>-ci -f ~/.ssh/<имя>_ci
```

Публичный — в `ci_ssh_public_keys`. В каждом репозитории проекта: workflow
из [ci/project-deploy.yml](../ci/project-deploy.yml) и секреты
`DEPLOY_HOST`, `DEPLOY_SSH_KEY`, `DEPLOY_SSH_KNOWN_HOSTS`.

Для Seonsai:

| Репозиторий | `IMAGE_NAME` | `IMAGE_VAR` |
|---|---|---|
| server | `seonsai-backend` | `BACKEND_IMAGE` |
| cabinet | `seonsai-cabinet` | `CABINET_IMAGE` |
| admin | `seonsai-admin` | `ADMIN_IMAGE` |
| site | `seonsai-site` | `SITE_IMAGE` |

## 5. Включить

`host_projects` в `host_vars/<хост>.yml` — добавить имя, затем:

```bash
ansible-playbook playbooks/apps.yml --check --diff
ansible-playbook playbooks/apps.yml
```

Ansible разложит файлы, поднимет базовые сервисы (Caddy, база сайта) и
добавит маршрут во фронт. Сервисы с образами из CI появятся после первого
деплоя каждого репозитория.

## Перед первым проектом на новом сервере

Новый хост — в группу `apps` в `inventory.yml` и свой
`host_vars/<хост>.yml` (`front_acme_email`, `front_active: true`,
`host_projects`). Остальное делают те же роли.
