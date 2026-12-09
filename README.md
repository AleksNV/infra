# infra

Инфраструктура всех проектов в одном репозитории: серверы, общий фронт,
стеки проектов и общие сервисы. Проекты (Citrusum, Seonsai и следующие)
ничего не знают о серверах: их CI собирает образ и просит сервер его
запустить.

```
Рег.ру: ru-1 (apps)                                 DigitalOcean: edge-1
┌─────────────────────────────────────────────┐     ┌──────────────────────┐
│ front-caddy :80/:443 — TLS всех доменов     │     │ ai-service  :443     │
│   citrusum.ru, app.… ──► citrusum-web:80 ─┐ │ ──► │ notify-service :8443 │
│   seonsai.ru, app.…  ──► seonsai-web:80 ─┐│ │     │ (общие для проектов) │
│                                          ││ │     └──────────────────────┘
│ apps/citrusum: caddy, backend, cms, …  ◄─┘│ │
│ apps/seonsai:  caddy, backend, wp, …   ◄──┘ │     Postgres: кластер
└─────────────────────────────────────────────┘     Рег.облака, база на проект
```

## Три слоя

1. **Хосты** (`inventory.yml`, `host_vars/`, роли `common`, `docker`):
   пользователи, Docker, fail2ban, обновления безопасности.
2. **Общий фронт** на сервере проектов (роль `front`): единственный Caddy на
   80/443. Выпускает сертификаты и отправляет каждый домен во внутренний веб
   своего проекта. Больше ничего о проектах не знает.
3. **Проекты** (`ansible/projects/<имя>/`, общая роль `project`): у каждого
   свой изолированный стек в `~deploy/apps/<имя>/`. Правила проекта (SPA,
   `/api`, кэш) — во внутреннем Caddy проекта.

Общие сервисы на зарубежном узле — [docs/edge.md](docs/edge.md).

## Структура

```
ansible/
  inventory.yml            хосты: apps (серверы проектов), edge
  host_vars/ru-1.yml       что запущено на сервере: host_projects, фронт
  group_vars/              общие настройки, vault групп
  playbooks/
    apps.yml               серверы проектов: база + фронт + проекты
    edge.yml               зарубежный узел
    check.yml              связь серверов проектов с edge
  roles/
    common, docker         база хоста
    front                  общий Caddy
    deploy_access          ключи CI проектов, /usr/local/bin/project-deploy
    project                стек одного проекта по его описанию
    edge                   ai-service и notify-service
  projects/<имя>/
    project.yml            домены, сервисы, проверки, секреты, ключи CI
    secrets/<файл>         файлы секретов (backend.env, …), каждый зашифрован
    compose.yaml.j2        стек проекта
    Caddyfile.j2           внутренний Caddy (http за фронтом)
ci/project-deploy.yml      шаблон workflow для репозиториев проектов
tofu/edge                  droplet, IP и фаервол узла в DigitalOcean
docs/                      ранбуки
```

## Изоляция проектов

- **Сети.** Общая сеть `front` — только фронт и веб-контейнеры проектов
  (`<проект>-web`). Внутренние сети у проектов свои: Citrusum не видит
  бэкенд Seonsai и наоборот.
- **Деплой.** У каждого проекта свой SSH-ключ CI. В `authorized_keys` он
  привязан к `project-deploy <проект>`: ключ может только запустить
  `deploy.sh` своего проекта с образом из своего реестра. Это важно:
  пользователь в группе docker фактически root.
- **Секреты.** У каждого проекта свои файлы в `secrets/`, каждый
  зашифрован ansible-vault целиком.
- **Память.** Тяжёлым сервисам — `mem_limit` в compose проекта.
- **Очередь.** `deploy.sh` всех проектов сервера выполняются по одному
  (`~/apps/.deploy.lock`): `docker image prune` одного деплоя иначе
  обрывает `pull` другого.

## Описание проекта (`project.yml`)

| Поле | Что это |
|---|---|
| `registry` | реестр образов проекта, например `ghcr.io/seonsai`. Чужие образы `deploy.sh` не примет |
| `domains` | все домены проекта; фронт выпускает на них сертификаты |
| `web` | внутренний Caddy: `service` (сервис compose), `port` (80) |
| `base_services` | всегда запущены, образ не из CI (Caddy, база сайта) |
| `images` | `<VAR>_IMAGE` → `service` и проверка после запуска |
| `secret_files` | файлы секретов: содержимое — `secrets/<имя>`; `required`, `recreate` (что пересоздать при смене) |
| `env_checks` | значения, которые должны совпадать в env проекта (домены в `backend.env`) |
| `migrate_from` | старая папка стека: оттуда при первом запуске берутся `.images.env` и секреты |
| `ci_ssh_public_keys` | публичные ключи CI проекта |
| остальное | свои переменные для шаблонов (`site_domain`, `app_domain`, …) |

Проверки (`check`): `running` (по умолчанию), `http` (`url`, запрос из
веб-контейнера), `healthy` (healthcheck compose), `cmd` (`cmd` внутри
сервиса), `oneshot` (контейнер завершился с кодом 0), `none`; `timeout` —
секунды, по умолчанию 60.

Добавить проект — [docs/new-project.md](docs/new-project.md).

## Деплой из CI проекта

Шаблон — [ci/project-deploy.yml](ci/project-deploy.yml). CI собирает
образ и выполняет:

```bash
echo "$GITHUB_TOKEN" | ssh deploy@<сервер> deploy GHCR_USER=<actor> BACKEND_IMAGE=ghcr.io/<org>/<образ>:<sha>
```

`project-deploy` на сервере входит в GHCR этим временным токеном,
вызывает `~/apps/<проект>/deploy.sh`, а тот скачивает образ, перезапускает
сервис и проверяет его. Не поднялся — возвращает прежний образ и роняет
job. compose, Caddyfile и env CI не трогает — их ведёт этот репозиторий.

## Секреты

Каждый файл секретов проекта — отдельный файл в `projects/<проект>/secrets/`,
зашифрованный ansible-vault целиком. Редактор открывает его как обычный
`.env`, с подсветкой:

```bash
export EDITOR="code --wait"
ansible-vault create projects/seonsai/secrets/backend.env   # новый
ansible-vault edit projects/seonsai/secrets/backend.env     # правки
```

Шаблоны — рядом, `*.example`. Защита от коммита открытым текстом —
хук `.githooks/pre-commit`, включается один раз:
`git config core.hooksPath .githooks`. Роль `project` тоже не применит
незашифрованный файл.

## Что нужно

- Ansible ≥ 2.15 (`brew install ansible`), коллекции:
  `cd ansible && ansible-galaxy collection install -r requirements.yml -p .collections`.
- Пароль vault вне репозитория:
  `export ANSIBLE_VAULT_PASSWORD_FILE=~/.ansible/infra-vault-pass`.
- OpenTofu ≥ 1.8 — только для узла в DigitalOcean ([docs/edge.md](docs/edge.md)).

## Повседневное

| Задача | Как |
|---|---|
| Посмотреть изменения | `ansible-playbook playbooks/apps.yml --check --diff` |
| Применить | `ansible-playbook playbooks/apps.yml` |
| Только проекты (без базы и фронта) | `... apps.yml --tags projects` |
| Поменять секрет проекта | `ansible-vault edit projects/<проект>/secrets/backend.env` → `apps.yml --tags projects` (сервисы из `recreate` пересоздадутся) |
| Поменять Caddyfile или compose проекта | `projects/<проект>/*.j2` → `--check --diff` → применить |
| Новый домен проекта | `domains` в `project.yml` (+ блок в `Caddyfile.j2`) → применить: фронт выпустит сертификат |
| Откатить сервис | `ssh root@<сервер> 'sudo -u deploy ~deploy/apps/<проект>/deploy.sh BACKEND_IMAGE=<прежний образ>'` или перезапустить старый job в Actions |
| Ротация ключа CI проекта | новый ключ в `ci_ssh_public_keys` → применить → секрет `DEPLOY_SSH_KEY` в репозиториях → убрать старый ключ |

## Заметки

- Kubernetes и Helm намеренно не используются: пара серверов и десяток
  контейнеров не окупают их сложности.
- Ansible ходит на сервер проектов под root (`inventory.yml`). Пока SSH
  не настроен ролью (`common_ssh_manage: false` в `host_vars/ru-1.yml`),
  вход по паролю остаётся. Ansible удобнее пускать по ключу:
  `ssh-copy-id root@<сервер>`.
- Бэкапы: Postgres — на стороне Рег.облака. Баз в Docker на сервере
  нет; появятся — нужна роль `backup`.
- Citrusum в США (`deploy-usa.yml` репозитория server) сюда не входит.
