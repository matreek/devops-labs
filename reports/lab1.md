# Лабораторная работа 1 — nginx

## Цель и схема стенда

Перед сервисом из Лабы 0 поставлен **nginx** в качестве единой точки входа и балансировщика нагрузки:

- Запущены две копии бэкенда на разных портах:
  - `backend-1` — порт `8001` (`INSTANCE_ID=backend-1`);
  - `backend-2` — порт `8002` (`INSTANCE_ID=backend-2`).
- Обе копии подключены к общей базе PostgreSQL (`localhost:5433`).
- `nginx` (`nginx:1.27.4-alpine`) принимает трафик на портах `80` и `443`, отдаёт статику фронтенда сам, а запросы `/api/` балансирует между обоими инстансами.

## Что настроено в конфигурации

Полный конфиг лежит в [`lab1-nginx/nginx.conf`](../lab1-nginx/nginx.conf), генерация самоподписанного SSL-сертификата и `.htpasswd` выполняется скриптом [`lab1-nginx/setup.ps1`](../lab1-nginx/setup.ps1).

1. **HTTPS и редирект 80 → 443:** самоподписанный сертификат OpenSSL с SAN (`app.local`, `other.local`, `localhost`), на порту 80 стоит `return 301 https://$host$request_uri;`.
2. **Разводка фронта и API:** `location /` отдаёт статику из `frontend/`, `location /api/` проксирует запросы на `upstream backend_pool`.
3. **Балансировка и отказоустойчивость (`upstream`):**
   - два сервера (`host.docker.internal:8001` и `host.docker.internal:8002`) с `max_fails=1 fail_timeout=5s`;
   - `proxy_next_upstream error timeout http_502 http_503 http_504;` автоматически перенаправляет запрос на живой инстанс при падении одного из бэкендов;
   - каждый бэкенд возвращает свой идентификатор в заголовке `X-Backend-Instance` и в JSON-ответе.
4. **Псевдоним пути (`alias`):** `location /docs/` отдаёт документацию из отдельного каталога `/var/www/docs/`.
5. **Виртуальные хосты:** основной домен `app.local` и второй проект `other.local` (отдельный `server`-блок со своей статикой из `vhost2/`, без доступа к `/api/` и `/docs/` основного сайта).
6. **Ограничение частоты запросов (`limit_req`):** зона `api_limit` (`rate=2r/s`, `burst=3 nodelay`) на `/api/` с `limit_req_status 429;`.
7. **Свои страницы ошибок:** кастомные `404.html` и `50x.html` с `internal;`.
8. **Базовая авторизация (`/admin`):** `auth_basic` + `auth_basic_user_file /etc/nginx/.htpasswd` (учётная запись `admin`).

### Конфигурация `lab1-nginx/nginx.conf`

```nginx
events {}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;

    limit_req_zone $binary_remote_addr zone=api_limit:10m rate=2r/s;

    upstream backend_pool {
        server host.docker.internal:8001 max_fails=1 fail_timeout=5s;
        server host.docker.internal:8002 max_fails=1 fail_timeout=5s;
    }

    server {
        listen 80;
        server_name app.local other.local localhost;
        return 301 https://$host$request_uri;
    }

    server {
        listen 443 ssl default_server;
        server_name app.local localhost;

        ssl_certificate     /etc/nginx/certs/server.crt;
        ssl_certificate_key /etc/nginx/certs/server.key;

        error_page 404 /404.html;
        error_page 500 502 503 504 /50x.html;

        location = /404.html {
            root /var/www/error_pages;
            internal;
        }

        location = /50x.html {
            root /var/www/error_pages;
            internal;
        }

        location / {
            root /var/www/frontend;
            index index.html;
            try_files $uri $uri/ =404;
        }

        location /api/ {
            limit_req zone=api_limit burst=3 nodelay;
            limit_req_status 429;

            proxy_pass http://backend_pool;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            proxy_connect_timeout 2s;
            proxy_next_upstream error timeout http_502 http_503 http_504;
        }

        location = /docs {
            return 301 /docs/;
        }

        location /docs/ {
            alias /var/www/docs/;
            index index.html;
            autoindex off;
        }

        location = /admin {
            auth_basic "Admin Area";
            auth_basic_user_file /etc/nginx/.htpasswd;
            alias /var/www/admin/index.html;
        }

        location /admin/ {
            auth_basic "Admin Area";
            auth_basic_user_file /etc/nginx/.htpasswd;
            alias /var/www/admin/;
            index index.html;
        }
    }

    server {
        listen 443 ssl;
        server_name other.local;

        ssl_certificate     /etc/nginx/certs/server.crt;
        ssl_certificate_key /etc/nginx/certs/server.key;

        error_page 404 /404.html;
        location = /404.html {
            root /var/www/error_pages;
            internal;
        }

        location / {
            root /var/www/vhost2;
            index index.html;
            try_files $uri $uri/ =404;
        }
    }
}
```

## Процесс настройки и проверка синтаксиса

Генерация сертификата OpenSSL, создание `.htpasswd`, запуск контейнера `lab1-nginx` и проверка конфигурации `nginx -t`:

![Настройка SSL, htpasswd и проверка nginx -t](images/lab1-setup.png)

## Скрипт проверок и проверка отказоустойчивости

Для проверки всех пунктов написан скрипт [`lab1-nginx/check.sh`](../lab1-nginx/check.sh). В конце эксперимента процесс `backend-2` (порт `8002`) был принудительно остановлен — nginx перевёл все последующие запросы `/api/notes` на живой `backend-1`, и сервис продолжил отвечать `200 OK`.

![Вывод check.sh и проверка отказоустойчивости](images/lab1-checks.png)

### Вывод проверок

```text
=== 1. Редирект HTTP (80) -> HTTPS (443) ===
HTTP/1.1 301 Moved Permanently
Location: https://app.local/

=== 2. Статика фронтенда и alias /docs/ ===
GET / -> HTTP 200
GET /docs/ -> HTTP 200

=== 3. Балансировка /api/notes между 2 инстансами ===
Запрос 1: x-backend-instance: backend-1
Запрос 2: x-backend-instance: backend-2
Запрос 3: x-backend-instance: backend-2
Запрос 4: x-backend-instance: backend-1

=== 4. Защита /admin (Basic Auth) ===
Без пароля -> HTTP 401
С паролем (admin:admin123) -> HTTP 200

=== 5. Ограничение частоты запросов (limit_req -> 429) ===
Коды ответов при 10 быстрых запросах: 200 200 200 200 200 429 429 200 429 429

=== 6. Виртуальный хост other.local (изоляция проектов) ===
<h1>Второй виртуальный хост: other.local</h1>
Запрос /api/notes на чужом домене other.local -> HTTP 404

=== 7. Кастомная страница 404 ===
HTTP 404
<p>Кастомная страница ошибки: запрошенная страница не найдена.</p>

=== 8. FAILOVER: ГАСИМ backend-2 (порт 8002) ===
Запрос 1 после падения backend-2: HTTP/1.1 200 OK | x-backend-instance: backend-1
Запрос 2 после падения backend-2: HTTP/1.1 200 OK | x-backend-instance: backend-1
Запрос 3 после падения backend-2: HTTP/1.1 200 OK | x-backend-instance: backend-1
Запрос 4 после падения backend-2: HTTP/1.1 200 OK | x-backend-instance: backend-1
```
