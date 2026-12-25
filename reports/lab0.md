# Лабораторная работа 0 — свой сервис

## Описание сервиса

Для лабораторных работ 0–3 собран сервис заметок **DevOps Notes**, состоящий из трёх отдельных частей:

- **Бэкенд** — Python 3.11 + FastAPI + Uvicorn ([`backend/main.py`](../backend/main.py)). Реализованы эндпоинты:
  - `GET /api/health` — проверка подключения к PostgreSQL (`SELECT 1`), возвращает статус, имя инстанса и версию;
  - `GET /api/notes` — получение списка заметок из БД;
  - `POST /api/notes` — сохранение новой заметки в БД;
  - `DELETE /api/notes/{note_id}` — удаление заметки;
  - middleware добавляет заголовки `X-Backend-Instance` и `X-App-Version` во все ответы (используется дальше при балансировке в Лабе 1 и версионировании в Лабе 3).
- **Фронтенд** — статическая страница HTML/CSS/JS ([`frontend/`](../frontend/)): форма добавления заметки, список записей из БД и строка статуса (состояние БД, инстанс, версия).
- **База данных** — отдельный сетевой сервис **PostgreSQL 16** (`postgres:16.8-alpine`), таблица `notes` создаётся автоматически при первом обращении.

## Ссылка на репозиторий и запуск

- Репозиторий: https://github.com/matreek/devops-labs
- Подробная инструкция по локальному запуску находится в [`README.md`](../README.md).

Краткая схема запуска локально:

1. Поднять PostgreSQL на порту `5433` (чтобы не конфликтовать с локально установленным PostgreSQL на `5432`):
   ```powershell
   docker run -d --name devops-pg `
     -e POSTGRES_USER=devops `
     -e POSTGRES_PASSWORD=devops_pass `
     -e POSTGRES_DB=devops_db `
     -p 5433:5432 `
     postgres:16.8-alpine
   ```
2. Запустить бэкенд из виртуального окружения:
   ```powershell
   cd backend
   .\.venv\Scripts\Activate.ps1
   $env:DATABASE_URL = "postgresql://devops:devops_pass@localhost:5433/devops_db"
   $env:INSTANCE_ID = "local-1"
   uvicorn main:app --host 0.0.0.0 --port 8000
   ```
3. Запустить фронтенд:
   ```powershell
   cd frontend
   python -m http.server 3000
   ```

## Проверка работоспособности

После запуска открыт интерфейс по адресу `http://localhost:3000`, через форму добавлены две заметки, затем страница перезагружена. Обе записи остались на месте, так как реально записались в PostgreSQL (также проверено напрямую через `psql -c "SELECT id, title, text FROM notes;"`).

![Работающее приложение после перезагрузки страницы](images/lab0-app.png)
