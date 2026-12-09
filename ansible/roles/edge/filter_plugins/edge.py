"""Фильтры роли edge: конфиги ai-service и notify-service из переменных.

В конфигах (YAML, монтируются в контейнеры) секретов нет, только ссылки
${VAR}; сами значения уходят в *.env. Имена переменных строятся из имён:
  клиент seonsai-prod → AI_TOKEN_SEONSAI_PROD_1, _2…
  проект seonsai      → SEONSAI_BOT_TOKEN, SEONSAI_API_TOKEN_1…, SEONSAI_CALLBACK_TOKEN
"""

import re

TLS = {"cert_file": "/etc/edge/tls/cert.pem", "key_file": "/etc/edge/tls/key.pem"}
LISTEN = "0.0.0.0:8443"


def _prefix(name):
    return re.sub(r"[^A-Z0-9]", "_", str(name).upper())


def _ref(var):
    return "${" + var + "}"


def edge_ai_config(clients, routes):
    out = []
    for c in clients:
        p = _prefix(c["name"])
        out.append({
            "name": c["name"],
            "tokens": [_ref(f"AI_TOKEN_{p}_{i}") for i in range(1, len(c["tokens"]) + 1)],
        })
    return {"listen": LISTEN, "tls": dict(TLS), "clients": out, "routes": list(routes)}


def edge_ai_env(clients, provider_env, log_level="info"):
    env = {str(k): str(v) for k, v in dict(provider_env).items()}
    for c in clients:
        p = _prefix(c["name"])
        for i, t in enumerate(c["tokens"], 1):
            env[f"AI_TOKEN_{p}_{i}"] = str(t)
    env["LOG_LEVEL"] = str(log_level)
    return env


def edge_notify_config(projects, telegram_api_url, defaults):
    out = []
    for pr in projects:
        p = _prefix(pr["name"])
        item = {
            "name": pr["name"],
            "bot_token": _ref(f"{p}_BOT_TOKEN"),
            "api_tokens": [_ref(f"{p}_API_TOKEN_{i}") for i in range(1, len(pr["api_tokens"]) + 1)],
        }
        if pr.get("callback_url"):
            item["callback_url"] = pr["callback_url"]
            item["callback_token"] = _ref(f"{p}_CALLBACK_TOKEN")
        for key in ("allowed_updates", "rate"):
            if key in pr:
                item[key] = pr[key]
        out.append(item)
    return {
        "listen": LISTEN,
        "tls": dict(TLS),
        "telegram_api_url": telegram_api_url,
        "defaults": dict(defaults),
        "projects": out,
    }


def edge_notify_env(projects, log_level="info"):
    env = {}
    for pr in projects:
        p = _prefix(pr["name"])
        env[f"{p}_BOT_TOKEN"] = str(pr["bot_token"])
        for i, t in enumerate(pr["api_tokens"], 1):
            env[f"{p}_API_TOKEN_{i}"] = str(t)
        if pr.get("callback_url"):
            env[f"{p}_CALLBACK_TOKEN"] = str(pr["callback_token"])
    env["LOG_LEVEL"] = str(log_level)
    return env


def edge_env_lines(env):
    """Строки KEY=VALUE для env_file docker compose. Перевод строки в значении — ошибка."""
    lines = []
    for k in sorted(env):
        v = str(env[k])
        if "\n" in v or "\r" in v:
            raise ValueError(f"значение {k} содержит перевод строки")
        lines.append(f"{k}={v}")
    return "\n".join(lines)


class FilterModule:
    def filters(self):
        return {
            "edge_ai_config": edge_ai_config,
            "edge_ai_env": edge_ai_env,
            "edge_notify_config": edge_notify_config,
            "edge_notify_env": edge_notify_env,
            "edge_env_lines": edge_env_lines,
        }
