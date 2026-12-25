# DevOps Лабораторные работы (2 курс)

Простой сервис заметок **DevOps Notes**, который переиспользуется в лабах 0–3:

- **Бэкенд:** Python 3.11 + FastAPI (`backend/main.py`)
- **Фронтенд:** HTML + CSS + JS (`frontend/`)
- **База данных:** PostgreSQL 16 (отдельный сетевой сервис)

---

## Лаба 0 — Локальный запуск

### 1. Запустить PostgreSQL

```powershell
docker run -d --name devops-pg `
  -e POSTGRES_USER=devops `
  -e POSTGRES_PASSWORD=devops_pass `
  -e POSTGRES_DB=devops_db `
  -p 5433:5432 `
  postgres:16.8-alpine
```

### 2. Запустить бэкенд

```powershell
cd backend
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements-dev.txt

$env:DATABASE_URL = "postgresql://devops:devops_pass@localhost:5433/devops_db"
$env:INSTANCE_ID = "local-1"
uvicorn main:app --host 0.0.0.0 --port 8000
```

Проверка:

```powershell
curl.exe http://localhost:8000/api/health
```

### 3. Запустить фронтенд

В другом терминале:

```powershell
cd frontend
python -m http.server 3000
```

Открыть `http://localhost:3000`, добавить заметку, перезагрузить страницу — заметка останется, потому что она сохранена в PostgreSQL.

### 4. Линтер и тесты

```powershell
cd backend
.\.venv\Scripts\ruff.exe check .
.\.venv\Scripts\pytest.exe -v
```

---

## Отчёты по лабораторным работам

- [Лаба 0 — свой сервис](reports/lab0.md)
- [Лаба 1 — nginx](reports/lab1.md)
- [Лаба 2 — Docker (обычная + со звёздочкой)](reports/lab2.md)
- [Лаба 3 — CI/CD (обычная + со звёздочкой)](reports/lab3.md)
