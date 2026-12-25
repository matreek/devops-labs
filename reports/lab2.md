# Лабораторная работа 2 — Docker (обычная + со звёздочкой)

---

## Часть 1. Обычная — упаковка сервиса и Docker Compose

### «Плохой» Dockerfile (`backend/Dockerfile.bad`)

```dockerfile
FROM python:latest

WORKDIR /app

RUN apt-get update && apt-get install -y curl vim git

COPY . .

RUN pip install -r requirements.txt

EXPOSE 8000

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

**Реализованные bad practices:**
1. **Незафиксированный тяжёлый базовый образ (`python:latest`)** — полноценный Debian с кучей лишних утилит, вес почти 2 ГБ, а версия Python может внезапно измениться при следующей сборке.
2. **Лишние пакеты без очистки кэша `apt`** (`curl`, `vim`, `git`) — увеличивают образ и поверхность атаки, списки `/var/lib/apt/lists/*` остаются в слое.
3. **Неправильный порядок слоёв под кэш** — `COPY . .` выполняется до `pip install -r requirements.txt`. Любое изменение в коде `main.py` инвалидирует слой и заставляет каждый раз заново скачивать и ставить все зависимости.
4. **`pip install` без `--no-cache-dir`** — кэш pip остаётся внутри образа.
5. **Отсутствие фильтрации через `.dockerignore`** — в контекст сборки попадают `.venv`, кэш, тесты и служебные файлы.
6. **Запуск от `root` и отсутствие `HEALTHCHECK`** — контейнер работает с правами суперпользователя и не сообщает Docker о состоянии сервиса.

---

### «Хороший» Dockerfile (`backend/Dockerfile`)

```dockerfile
FROM python:3.11.18-alpine3.25 AS builder

WORKDIR /build

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

FROM python:3.11.18-alpine3.25 AS runtime

RUN apk upgrade --no-cache && \
    addgroup -S appuser && \
    adduser -S -G appuser appuser

WORKDIR /app

COPY --from=builder /opt/venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

COPY --chown=appuser:appuser main.py .

USER appuser

EXPOSE 8000

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/api/health', timeout=2)" || exit 1

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

**Как исправлены проблемы:**
1. **Зафиксированная версия лёгкого образа** — `python:3.11.18-alpine3.25` вместо `latest`, плюс `apk upgrade --no-cache` обновляет пакеты без сохранения кэша.
2. **Multi-stage build** — виртуальное окружение `/opt/venv` с зависимостями собирается на стадии `builder`, в финальный `runtime` копируется только готовый `/opt/venv` и `main.py`.
3. **Правильный порядок слоёв под кэш** — сначала копируется только `requirements.txt` и ставятся пакеты (`--no-cache-dir`), а `main.py` копируется последним шагом.
4. **`.dockerignore`** ([`backend/.dockerignore`](../backend/.dockerignore)) — исключает `.venv/`, `__pycache__/`, тесты, `Dockerfile*` и кэши.
5. **Отдельный непривилегированный пользователь** — создаётся системный пользователь `appuser`, процесс запускается через `USER appuser`.
6. **`HEALTHCHECK`** — проверяет `/api/health` встроенным модулем Python `urllib.request` без установки `curl`.

---

### Сравнение образов: размер, пользователь и кэш пересборки

| Метрика | Плохой образ (`devops-backend:bad`) | Хороший образ (`devops-backend:good`) |
| --- | --- | --- |
| Размер образа | **1.95 GB** | **172 MB** (в 11.3 раза меньше) |
| Пользователь (`whoami`) | `root` | `appuser` |
| Пересборка после правки 1 строки кода | **90.98 сек** | **2.39 сек** (в 38 раз быстрее) |

**Почему такая разница во времени пересборки:** в плохом Dockerfile строка `COPY . .` стоит перед `RUN pip install -r requirements.txt`, поэтому правка одной строки в `main.py` сбрасывает кэш и запускает скачивание и установку всех Python-пакетов заново. В хорошем Dockerfile `requirements.txt` не меняется, все слои стадии `builder` и `COPY --from=builder` берутся из кэша (`CACHED`), а пересобирается только финальный слой `COPY main.py .` (~2.4 сек).

![Сравнение размеров, whoami и времени пересборки](images/lab2-images-benchmark.png)

---

### Docker Compose: том БД и сетевая изоляция (`docker-compose.yml`)

```yaml
services:
  db:
    image: postgres:16.8-alpine
    environment:
      POSTGRES_USER: ${POSTGRES_USER:-devops}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:-devops_pass}
      POSTGRES_DB: ${POSTGRES_DB:-devops_db}
    volumes:
      - pgdata:/var/lib/postgresql/data
    networks:
      - backend_net

  backend:
    build:
      context: ./backend
      dockerfile: Dockerfile
    environment:
      DATABASE_URL: postgresql://${POSTGRES_USER:-devops}:${POSTGRES_PASSWORD:-devops_pass}@db:5432/${POSTGRES_DB:-devops_db}
      INSTANCE_ID: compose-backend
      APP_VERSION: "1.0.0"
    depends_on:
      - db
    networks:
      - frontend_net
      - backend_net

  frontend:
    build:
      context: ./frontend
      dockerfile: Dockerfile
    ports:
      - "8080:8080"
    depends_on:
      - backend
    networks:
      - frontend_net

volumes:
  pgdata:

networks:
  frontend_net:
    driver: bridge
  backend_net:
    driver: bridge
    internal: true
```

**Что проверено скриптом [`scripts/lab2_verify.ps1`](../scripts/lab2_verify.ps1):**
- Одной командой `docker compose up -d --build` подняты все три сервиса (`db`, `backend`, `frontend`).
- **Персистентность тома (`pgdata`):** через `POST /api/notes` создана заметка, контейнер БД удалён командой `docker rm -f`, стек поднят заново (`docker compose up -d`) — заметка осталась на месте.
- **Сетевая изоляция:** `frontend` подключён только к `frontend_net`, `db` — только к внутренней сети `backend_net` (`internal: true`), а `backend` — к обеим сетям. Попытка подключиться из `frontend` к `db:5432` завершилась ошибкой (`nc: bad address 'db'`), тогда как из `backend` соединение прошло успешно (`OK: connected to db:5432`).

![Запуск docker compose, проверка тома и сетевой изоляции](images/lab2-compose-checks.png)

---

## Часть 2. Со звёздочкой — устойчивый стек

Конфигурация вынесена в [`docker-compose.resilient.yml`](../docker-compose.resilient.yml), проверки выполняются скриптом [`scripts/lab2_star_verify.ps1`](../scripts/lab2_star_verify.ps1).

### 1. Самовосстановление

Что настроено:
- **`healthcheck`** для всех трёх сервисов:
  - `db`: `pg_isready -U devops -d devops_db`;
  - `backend`: запрос к `http://127.0.0.1:8000/api/health` (проверяет и само приложение, и связь с БД);
  - `frontend`: `wget -q -O /dev/null http://127.0.0.1:8080/`.
- **Политика перезапуска:** `restart: unless-stopped` на всех сервисах.
- **Порядок запуска:** `depends_on` с условием `condition: service_healthy` (`backend` стартует только после готовности `db`, `frontend` — после готовности `backend`).
- **Переподключение в коде:** бэкенд открывает новое соединение к PostgreSQL на запрос, поэтому после перезапуска БД ему не нужен собственный рестарт.

**Демонстрация:** во время работы процесса PostgreSQL внутри контейнера `db` был принудительно завершён сигналом `SIGQUIT` (`kill -QUIT 1`). Docker автоматически перезапустил контейнер БД (`RestartCount` вырос с `0` до `1`, `StartedAt` обновился), бэкенд переподключился, и `curl http://localhost:8080/api/health` снова вернул `200 OK`.

![Самовосстановление после аварийного падения БД](images/lab2-star-selfheal.png)

---

### 2. Лимиты CPU и памяти под нагрузкой

В `docker-compose.resilient.yml` заданы лимиты `cpus` и `mem_limit` для всех сервисов:
- `db`: `0.5` CPU, `256m` RAM;
- `frontend`: `0.25` CPU, `64m` RAM;
- `backend`: настраивается через переменные `BACKEND_CPU_LIMIT` и `BACKEND_MEM_LIMIT`.

Для нагрузки использовался цикл запросов к `/api/load` (CPU-вычисления SHA-256 и выделение памяти).

#### Эксперимент 1 — слишком тесные лимиты для `backend` (`0.1` CPU, `32m` RAM)
- В покое контейнер занимал `21.57 MiB / 32 MiB` (`67.42%`).
- Под CPU-нагрузкой (`12` запросов `/api/load?steps=300000`) в `docker stats` бэкенд упёрся в потолок **10.04% CPU** (ровно `0.1` ядра) и **92.41% памяти**. Внутри cgroup (`/sys/fs/cgroup/cpu.stat`) зафиксирован сильный троттлинг: **`nr_throttled = 300`**, **`throttled_usec = 37403111`** (~37.4 сек задержек).
- При запросе с выделением 40 МБ (`/api/load?mb=40`) контейнер был убит ядром по нехватке памяти (**OOM**): клиент получил `HTTP 502`, в событиях Docker появились **`oom`** и **`die 137`**, после чего политика `restart` подняла контейнер обратно (`RestartCount = 1`).

#### Эксперимент 2 — подобранные стабильные лимиты (`0.5` CPU, `256m` RAM)
- Та же комбинированная нагрузка (`10` запросов `/api/load?mb=40&steps=150000`) прошла без единой ошибки: **`10 / 10` успешных ответов (`200 OK`)**.
- По `docker stats` потребление держалось около **21.60% CPU** (из 50% лимита) и **41.71 MiB / 256 MiB** (**16.29% RAM**).
- **`OOMKilled = false`**, **`RestartCount = 0`**.

| Параметр `backend` | Тесные лимиты (`0.1 CPU / 32m`) | Подобранные лимиты (`0.5 CPU / 256m`) |
| --- | --- | --- |
| CPU под нагрузкой | `10.04%` (потолок, `nr_throttled = 300`) | `21.60%` (запас > 2×) |
| Память под нагрузкой | `29.57 MiB / 32 MiB` (`92.4%`) → **OOM (`die 137`)** | `41.71 MiB / 256 MiB` (`16.3%`) |
| Успешных запросов / рестартов | `HTTP 502`, `RestartCount = 1` | **`10 / 10`**, `RestartCount = 0` |

![Лимиты CPU и RAM, троттлинг, OOM и стабильные значения](images/lab2-star-limits.png)
