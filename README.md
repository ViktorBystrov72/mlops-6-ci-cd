# MLOps: CI/CD Variables, Part 2

Локальный GitLab для задания `task2`: pipeline скачивает файл из MinIO через `mc` и проверяет MD5.

## Запуск

```bash
docker compose up -d
```

Первый запуск GitLab занимает несколько минут.

| Параметр | Значение |
|---|---|
| GitLab | http://localhost:8080 |
| Логин | `root` |
| Пароль | `MLOps1234` |
| Проект | http://localhost:8080/root/mlops-6-ci-cd |

`gitlab-init` автоматически создаёт проект, CI/CD-переменные, ветки `master` и `task2`, Merge Request `task2 -> master` и регистрирует runner.

## CI/CD-Переменные

| Key | Value |
|---|---|
| `MINIO_URL` | `http://85.239.47.84:9000` |
| `BUCKET_NAME` | `mlops-data` |
| `FILE_PATH` | `lesson6_data/image-6.jpg` |
| `LOCAL_PATH` | `/data/image-6.jpg` |
| `ACCESS_KEY` | `Bystrov` |
| `SECRET_KEY` | берётся из `.env` и хранится в GitLab masked |
| `HASH_STRING` | `44a97906008913b2777dae91c86b8960` |

## Pipeline

В `.gitlab-ci.yml` одна стадия `downloading` и одна job `load_image` на образе `ubuntu:22.04`.

Job устанавливает `mc`, настраивает alias MinIO, скачивает файл и проверяет:

```bash
echo "$HASH_STRING $LOCAL_PATH" | md5sum -c
```

Ожидаемый результат:

```text
/data/image-6.jpg: OK
```
