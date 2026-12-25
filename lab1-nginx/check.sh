#!/usr/bin/env bash
set -u

RESOLVE_APP="--resolve app.local:80:127.0.0.1 --resolve app.local:443:127.0.0.1"
RESOLVE_OTHER="--resolve other.local:80:127.0.0.1 --resolve other.local:443:127.0.0.1"

echo "=== 1. Редирект HTTP (80) -> HTTPS (443) ==="
curl -sS -I $RESOLVE_APP http://app.local | grep -iE "^HTTP/|^Location:"

echo ""
echo "=== 2. Статика фронтенда и alias /docs/ ==="
echo -n "GET / -> HTTP "
curl -sS -k $RESOLVE_APP -o /dev/null -w "%{http_code}\n" https://app.local/
echo -n "GET /docs/ -> HTTP "
curl -sS -k $RESOLVE_APP -o /dev/null -w "%{http_code}\n" https://app.local/docs/

echo ""
echo "=== 3. Балансировка /api/notes между 2 инстансами ==="
for i in 1 2 3 4; do
  inst=$(curl -sS -k -D - $RESOLVE_APP https://app.local/api/notes -o /dev/null | grep -i "^x-backend-instance:" | tr -d '\r')
  echo "Запрос $i: $inst"
  sleep 0.6
done

echo ""
echo "=== 4. Защита /admin (Basic Auth) ==="
echo -n "Без пароля -> HTTP "
curl -sS -k $RESOLVE_APP -o /dev/null -w "%{http_code}\n" https://app.local/admin
echo -n "С паролем (admin:admin123) -> HTTP "
curl -sS -k $RESOLVE_APP -u admin:admin123 -o /dev/null -w "%{http_code}\n" https://app.local/admin

echo ""
echo "=== 5. Ограничение частоты запросов (limit_req -> 429) ==="
sleep 2
codes=""
for i in $(seq 1 10); do
  code=$(curl -sS -k $RESOLVE_APP -o /dev/null -w "%{http_code}" https://app.local/api/health)
  codes="$codes $code"
done
echo "Коды ответов при 10 быстрых запросах:$codes"

echo ""
echo "=== 6. Виртуальный хост other.local (изоляция проектов) ==="
curl -sS -k $RESOLVE_OTHER https://other.local/ | grep -o "<h1>.*</h1>"
echo -n "Запрос /api/notes на чужом домене other.local -> HTTP "
curl -sS -k $RESOLVE_OTHER -o /dev/null -w "%{http_code}\n" https://other.local/api/notes

echo ""
echo "=== 7. Кастомная страница 404 ==="
code404=$(curl -sS -k $RESOLVE_APP -o /tmp/page404.html -w "%{http_code}" https://app.local/no-such-page)
echo "HTTP $code404"
grep -o "<p>.*</p>" /tmp/page404.html
