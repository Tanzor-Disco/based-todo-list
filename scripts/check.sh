#!/bin/sh
# Из корня проекта в Git Bash: sh scripts/check.sh
set -eu

site=https://localhost
cert=nginx/certs/localhost.crt

section() {
    printf '\n===== %s =====\n' "$1"
}

section '1. HTTP → HTTPS (ожидаем 301)'
curl -sS -o /dev/null -w '%{http_code} -> %{redirect_url}\n' http://localhost/

section '2. Статика и API на одном хосте'
curl -sS --cacert "$cert" -w '\nHTTP %{http_code}\n' "$site/" | grep -E '<title>|^HTTP'
curl -sS --cacert "$cert" -o /dev/null -w 'GET /api/main/tasks: %{http_code} %header{x-backend-id}\n' "$site/api/main/tasks"

section '3. Балансировка'
cookies=$(mktemp)
trap 'rm -f "$cookies"' EXIT
account='{"Username":"lab1-check-demo","Password":"local-demo-check"}'
# Первый запуск на чистой базе создаёт учебного пользователя.
auth() {
    curl -fsS --cacert "$cert" -c "$cookies" -H 'Content-Type: application/json' \
        -d "$account" -o /dev/null "$site/api/$1"
}
if ! auth login; then
    auth register
fi

# Одна строка на запрос: HTTP-код и имя ответившего backend.
tasks() {
    curl -sS --cacert "$cert" -b "$cookies" -o /dev/null \
        -w '%{http_code} %header{x-backend-id}\n' "$site/api/main/tasks"
}

for i in 1 2 3 4; do
    sleep 1
    tasks
done

section '4. Документация через alias'
curl -sS --cacert "$cert" -w '\nHTTP %{http_code}\n' "$site/docs/" | grep -E '<title>|^HTTP'

section '5. Виртуальные хосты'
echo 'second.localhost — ожидаем страницу второго проекта'
curl -sS --cacert nginx/certs/second.localhost.crt --resolve second.localhost:443:127.0.0.1 \
    -w '\nHTTP %{http_code}\n' https://second.localhost/ | grep -E '<title>|^HTTP'
echo 'unknown.test — ожидаем 404'
curl -sS --cacert "$cert" -H 'Host: unknown.test' -o /dev/null -w '%{http_code}\n' "$site/"

section '6. Частые запросы (ожидаем 429 в серии)'
sleep 2
for i in 1 2 3 4 5 6 7 8; do
    tasks
done

section '7. Своя страница 404'
curl -sS --cacert "$cert" -w '\nHTTP %{http_code}\n' "$site/missing-page" | grep -E '<h1>|^HTTP'

section '8. /admin без пароля (ожидаем 401)'
curl -sS --cacert "$cert" -o /dev/null -w '%{http_code}\n' "$site/admin"

section '9. Остановка backend-1 (ожидаем 200 backend-2)'
# Возвращаем контейнер даже при прерывании проверки.
(
    trap 'docker compose start backend-1' EXIT
    trap 'exit 1' HUP INT TERM
    docker compose stop backend-1
    sleep 2
    tasks
)
