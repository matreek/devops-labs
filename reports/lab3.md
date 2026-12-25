# Лабораторная работа 3 — CI/CD (обычная + со звёздочкой)

Реализовано на базе **GitHub Actions + GitHub Container Registry (GHCR) + локальный self-hosted runner** на Windows.

---

## Часть 1. Обычная — «плохой» и «хороший» пайплайн, проверки и автодеплой

### 1. «Плохой» пайплайн (`.github/workflows/ci-bad.yml.example`)

```yaml
name: Bad CI/CD Pipeline

on:
  push:
    branches: [ main ]

permissions: write-all

jobs:
  build_and_deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@main

      - name: Login to registry
        run: echo "ghp_FAKE_HARDCODED_TOKEN_12345" | docker login ghcr.io -u myuser --password-stdin

      - name: Build and push
        run: |
          docker build -f backend/Dockerfile.bad -t ghcr.io/myuser/devops-backend:latest backend
          docker push ghcr.io/myuser/devops-backend:latest

      - name: Deploy
        run: |
          echo "Deploying with POSTGRES_PASSWORD=super_secret_password_123"
```

**Какие плохие практики допущены:**
1. **Секреты захардкожены открытым текстом в YAML** (`ghp_...`, `POSTGRES_PASSWORD=...`) — сразу попадают в историю Git (как в истории про Васю).
2. **Незафиксированные версии** экшенов (`@main`), раннера (`ubuntu-latest`) и образа (`:latest`) — пайплайн невоспроизводим и может сломаться в любой момент.
3. **Нет стадий проверки кода и безопасности** — отсутствует линтинг, юнит-тесты и скан уязвимостей (Trivy); любой сломанный или уязвимый код сразу едет в деплой.
4. **Нет кэширования** зависимостей и Docker-слоёв.
5. **Избыточные права (`permissions: write-all`)** вместо принципа минимальных привилегий.

---

### 2. «Хороший» пайплайн (`.github/workflows/ci-cd.yml`)

Файл: [`.github/workflows/ci-cd.yml`](../.github/workflows/ci-cd.yml).

**Как исправлены проблемы:**
- **Секреты через GitHub Secrets:** пароль БД передаётся через `${{ secrets.POSTGRES_PASSWORD }}`, авторизация в GHCR — через временный `${{ secrets.GITHUB_TOKEN }}`.
- **Минимальные права (`permissions`):** на уровне workflow стоит `contents: read`, а `packages: write` выдаётся только джобе публикации.
- **Зафиксированные версии:** `ubuntu-24.04`, `actions/checkout@v7.0.1`, `actions/setup-python@v7.1.0`, `docker/setup-buildx-action@v4.4.1`, `docker/build-push-action@v7.4.0`, `aquasecurity/trivy-action@v0.36.0`, `docker/login-action@v4.8.0`.
- **Кэширование:** `cache: "pip"` в `setup-python` для Python-зависимостей и `cache-from`/`cache-to: type=gha` в Buildx для Docker-слоёв.
- **Полная цепочка стадий:**
  1. `1. Lint & Tests` — `ruff check backend` + `pytest -v`;
  2. `2. Build, Trivy Scan & Push` — сборка образа, скан **Trivy** с падением на `CRITICAL` (`exit-code: "1"`), затем публикация версионированных образов (`v<run_number>-<short_sha>` и `latest`) в GHCR;
  3. `3. Deploy & Verify on local machine` (`runs-on: self-hosted`) — выкатка через `scripts/deploy.ps1` и `docker-compose.deploy.yml` на локальную машину + финальная проверка живого сервиса через `curl`.

---

### 3. Пайплайн ловит плохой код (красный прогон)

В коммите `3d1e447` в [`backend/test_main.py`](../backend/test_main.py) намеренно сломана проверка статус-кода в `test_health_ok` (`assert resp.status_code == 500` вместо `200`).

- Прогон **#5**: https://github.com/matreek/devops-labs/actions/runs/51837229879
- Джоба `1. Lint & Tests` упала на шаге `Run pytest`, а стадии сборки, скана и деплоя были пропущены (`skipped`) — сломанный код до прода не доехал.

![Красный прогон — плохой код заблокирован](images/lab3-red-test.png)

---

### 4. Security-gate (Trivy): ДО и ПОСЛЕ

В пайплайне настроен шаг `Trivy security gate (fail on CRITICAL)` с `exit-code: "1"`.

- **ДО (прогон #2, коммит `0f848db`):** https://github.com/matreek/devops-labs/actions/runs/51834049116
  В образе на базе `python:3.11.11-slim-bookworm` (Debian 12.15) все Python-библиотеки были чистыми, но в системных библиотеках Debian Trivy нашёл **2 `CRITICAL` уязвимости**, из-за чего security-gate заблокировал публикацию и деплой:
  - `libsqlite3-0` (`3.40.1-2+deb12u2`) — `CVE-2025-7458` (`CRITICAL`, патч для Debian 12 недоступен);
  - `zlib1g` (`1:1.2.13.dfsg-1+deb12u1`) — `CVE-2023-45853` (`CRITICAL`, статус `will_not_fix` в Debian 12).
- **Что починили:** в [`backend/Dockerfile`](../backend/Dockerfile) заменили базовый образ Debian 12 на свежий лёгкий **`python:3.11.18-alpine3.25`** и добавили обновление пакетов `apk upgrade --no-cache`.
- **ПОСЛЕ (прогоны #4 и #7):** security-gate позеленел — **0 `CRITICAL`**, сборка прошла до публикации в GHCR и автодеплоя.

| Этап | Базовый образ | `CRITICAL` | Статус security-gate | Что изменено |
| --- | --- | :---: | --- | --- |
| **ДО** (прогон #2) | `python:3.11.11-slim-bookworm` (Debian 12.15) | **2** (`CVE-2025-7458`, `CVE-2023-45853`) | Красный (`exit code 1`), деплой заблокирован | — |
| **ПОСЛЕ** (прогоны #4, #7) | `python:3.11.18-alpine3.25` + `apk upgrade` | **0** | Зелёный (`exit code 0`), образ запушен и задеплоен | Переход на свежий Alpine и обновление пакетов |

![Красный прогон Trivy ДО — 2 CRITICAL уязвимости](images/lab3-trivy-before.png)

---

### 5. Хороший код доезжает сам (зелёный прогон и живой сервис)

После фикса пайплайн полностью проходит все три стадии: `1. Lint & Tests` → `2. Build, Trivy Scan & Push` → `3. Deploy & Verify on local machine`.

- Прогон **#4** (`v4-7c93a8f`): https://github.com/matreek/devops-labs/actions/runs/51836669246
- Прогон **#7** (`v7-544d57e`): https://github.com/matreek/devops-labs/actions/runs/51837937524

![Полный зелёный прогон CI/CD](images/lab3-green-deploy.png)

Вывод проверки живого задеплоенного сервиса (`curl` выполняется и внутри финального шага деплоя, и локально на порту `8081`):

```text
HTTP/1.1 200 OK
Server: nginx/1.27.4
Content-Type: application/json
x-backend-instance: prod-backend
x-app-version: v7-544d57e

{"status":"ok","instance":"prod-backend","version":"v7-544d57e"}
{"instance":"prod-backend","version":"v7-544d57e","notes":[]}
```

![Живой задеплоенный сервис в Docker и ответ curl](images/lab3-live-deploy.png)

---

## Часть 2. Со звёздочкой — быстрый откат (Rollback)

### Схема версионирования и отката

1. **Версионирование образов:** на каждом успешном прогоне в GHCR публикуются неизменяемые теги формата **`v<run_number>-<short_sha>`** (например, `v4-7c93a8f`, `v6-f0df7ab`, `v7-544d57e`), а не только `latest`. Тег передаётся контейнеру бэкенда в переменную `APP_VERSION`, поэтому по `/api/health` и заголовку `X-App-Version` всегда видно, какая версия сейчас работает.
2. **История рабочих релизов:** скрипт [`scripts/deploy.ps1`](../scripts/deploy.ps1) записывает тег в `~/.devops-labs-deploy/releases.log` только после успешного прохождения healthcheck (`200 OK`). Благодаря этому сломанный релиз не перезатирает последний рабочий тег.
3. **Механизм отката:** реализован в [`scripts/rollback.ps1`](../scripts/rollback.ps1) и в ручном workflow [`.github/workflows/rollback.yml`](../.github/workflows/rollback.yml) (`workflow_dispatch`). При запуске отката без указания конкретного тега скрипт автоматически берёт последнюю рабочую версию из `releases.log`, запускает `docker compose -p devops-prod -f docker-compose.deploy.yml up -d --no-build --pull missing` с этим тегом и проверяет `/api/health` до получения `200 OK`, замеряя время восстановления.

### Демонстрация «сломали → откатили → сервис снова живой»

1. **Осознанная поломка прода (прогон #6, коммит `f0df7ab`):** https://github.com/matreek/devops-labs/actions/runs/51837347339
   В `backend/Dockerfile` добавлен флаг `ENV SIMULATE_BROKEN=true` (юнит-тесты и Trivy проходят, но в рантайме `/api/health` начинает отдавать `500 Internal Server Error`). Версия **`v6-f0df7ab`** выкатилась на прод, контейнер перешёл в статус `unhealthy`, а стадия проверки деплоя покраснела.

![Прогон #6 — битый релиз v6-f0df7ab сломал прод](images/lab3-broken-release.png)

2. **Выполнение отката (`Rollback Production #1`):** https://github.com/matreek/devops-labs/actions/runs/51837804943
   В GitHub Actions вручную запущен workflow **Rollback Production** (с пустым `target_tag`). Скрипт автоматически переключил контейнеры обратно на прошлую рабочую версию **`v4-7c93a8f`**.
   - **Время самого отката и восстановления healthcheck (шаг `Run rollback script and check health`):** **~5 секунд** (весь workflow с checkout и логином — 38 сек).

![Успешный запуск джобы Rollback Production](images/lab3-rollback.png)

3. **Проверка `curl` до и после отката:** до отката `/api/health` отдавал `500 Internal Server Error` (`v6-f0df7ab`), после отката — `200 OK` с прежней версией `v4-7c93a8f` и статусом контейнера `healthy`.

![Вывод docker ps и curl до и после отката](images/lab3-star-curl-rollback.png)
