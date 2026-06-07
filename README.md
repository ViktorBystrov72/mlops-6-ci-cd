# MLOps: CI/CD (GitLab)

Локальный GitLab с автоматической настройкой CI/CD-пайплайна.

## Запуск

```bash
docker compose up -d
```

Первый запуск занимает **5–10 минут** (скачивание образов + инициализация GitLab).  
Нужно ~4 ГБ RAM.

После готовности:

| | |
|---|---|
| GitLab | [http://localhost:8080](http://localhost:8080) |
| Логин | `root` |
| Пароль | `MLOps1234` (из `.env`) |
| Проект | [http://localhost:8080/root/mlops-6-ci-cd](http://localhost:8080/root/mlops-6-ci-cd) |

`docker compose up -d` автоматически:

1. Поднимает GitLab и GitLab Runner (docker executor, образ `python:3.8`)
2. Создаёт проект `mlops-6-ci-cd`
3. Задаёт CI/CD-переменные `MY_LOGIN` и `MY_PASSWORD` (пароль masked)
4. Публикует в локальный GitLab ветки `master` и `auto-tests`
5. Создаёт Merge Request `auto-tests` → `master` (пайплайн запускается сам)

Переменные можно переопределить в `.env`:

```env
MY_LOGIN=user0123
MY_PASSWORD=mypassword123
```

## Пайплайн (`.gitlab-ci.yml`)

| Stage | Job | Описание |
|-------|-----|----------|
| `greeting` | `greet` | Приветствие с `$MY_LOGIN` / `$MY_PASSWORD` |
| `test` | `linter` | `flake8` (`allow_failure: true`) |
| `test` | `unit_tests` | `pytest tests/unit` |
| `test` | `integration_tests` | `pytest tests/integration` (ручной запуск после unit) |

Все job'ы используют `python:3.8` и запускаются при MR в `master`.

## Остановка

```bash
docker compose down
```

Полная очистка (включая данные GitLab):

```bash
docker compose down -v
```

После `down -v` при следующем `up -d` инициализация выполнится заново.
