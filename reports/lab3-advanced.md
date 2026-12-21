# Лабораторная работа № 3 со звёздочкой
# CI/CD: откат релиза, или как я уложил прод спать

## 1. Цель работы

В [основной части](lab3.md) мы научили хороший код сам доезжать до прода. Теперь бахнем rollback, чтобы быстренько откатить код "хорошего" кодера.

План простой: запомнить рабочую версию, выкатить заведомо битую, откатиться одной командой и замерить, сколько времени пройдёт до первого успешного `curl`.

## 2. Введение
### 2.1. Файлики

| Файл | Назначение |
| --- | --- |
| [ci-good.yml](../.github/workflows/ci-good.yml) | После публикации передаёт digest в скрипт деплоя |
| [release.sh](../scripts/release.sh) | Деплоит, ломает, откатывает. За всё отвечает один Вася |
| [compose.deploy.good.yaml](../compose.deploy.good.yaml) | Обычный backend и PostgreSQL из основной части |
| [Dockerfile.broken](../backend/Dockerfile.broken) | Собирает отдельный образ с неправильной командой запуска |
| [compose.deploy.broken.yaml](../compose.deploy.broken.yaml) | Ускоряет healthcheck на время эксперимента |

### 2.2. А на что откатываться-то?

В Good CI образ уезжает в GHCR с тегом `sha-<полный SHA коммита>`. По тегу удобно найти исходники, а для деплоя берётся конкретный образ по `@sha256:…`. Даже если Вася перезапишет тег, сохранённый digest на другой образ не переедет.

На машине self-hosted runner скрипт хранит два файла вне checkout, по умолчанию в `~/.local/state/todo-lab3-good/`:

- `healthy` — последний образ, который прошёл `compose up --wait` и проверку `curl` с хоста.
- `rollback` — куда возвращаться. Перед заменой образа сюда записывается прежний `healthy`. Повторный деплой того же digest не затирает предыдущую версию.

Например, работал A, выкатываем B. Если B помер на старте, в `healthy` остался A. Если B успешно запустился, но потом выяснилось, что он удаляет задачи вместе с пользователями, в `healthy` уже B, а в `rollback` всё ещё A. Команда в обоих случаях одна и та же.

На первом деплое предыдущей версии ещё нет. Для эксперимента `break` сначала проверяет живой сервис и сохраняет его рабочий digest. Битый образ в GHCR не отправляется.

## 3. Сломали

Эксперимент провёл локально через Podman и `podman-compose` в отдельном проекте `todo-lab3-drill`. Порт тот же, что в основной части, — `127.0.0.1:18081`, а база и том свои. За основу взял опубликованный образ из [Good CI № 11](https://github.com/Tanzor-Disco/based-todo-list/actions/runs/38802504601).

### 3.1. Пока всё хорошо

Команды для повторения из корня репозитория в одном терминале. Порт `18081` должен быть свободен.

```fish
export COMPOSE_PROJECT_NAME=todo-lab3-drill
export POSTGRES_PASSWORD=$(cat /proc/sys/kernel/random/uuid)
export APP_IMAGE=ghcr.io/tanzor-disco/based-todo-list@sha256:c5f9f3c1db23e987b74f7ab0c47d2a27d0ed871c35a9654a5dfe9448491e2e3d
bash scripts/release.sh deploy
```

```text
HTTP/1.1 200 OK
Date: Mon, 21 Dec 2026 21:55:30 GMT
Content-Length: 0

deploy: 9119 ms
```

![Первый деплой: backend и PostgreSQL healthy, /health возвращает 200 OK](lab3-advanced/assets/01-healthy.png)

### 3.2. Добавляем долгожданную фичу - кайфовый сон после пуша в прод

```dockerfile
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
CMD ["sleep", "86400"]
```

Внимание, анекдот! Наконец-то нашёл способ на сутки от багов в Go-коде. Можно просто его не запускать.

```fish
bash scripts/release.sh break
echo "exit=$status"
```

Скрипт собрал образ `localhost/todo-lab3-drill:broken` и пересоздал только backend. Вот сокращённый вывод:

```text
STEP 2/2: CMD ["sleep", "86400"]
Successfully tagged localhost/todo-lab3-drill:broken
HTTP/1.1 200 OK
Date: Mon, 21 Dec 2026 22:17:50 GMT
Content-Length: 0

CONTAINER ID  IMAGE                                       COMMAND      STATUS
7a44d4962aff  docker.io/library/postgres:18.6-alpine3.24  postgres     Up 22 minutes (healthy)
14b3728403ff  localhost/todo-lab3-drill:broken            sleep 86400  Up 6 seconds (unhealthy)
curl: (56) Recv failure: Connection reset by peer
exit=56
```

`200 OK` в начале - контрольная проверка **до** замены контейнера. После замены процесс жив, контейнер `Up`, а на порту 8080 внутри него никто не слушает. Вот зачем в прошлой лабе мы писали healthcheck, а не просто радовались слову `Up`.

Перепроверил вручную. Вдруг скрипт врёт?

```console
$ curl -iSsf http://127.0.0.1:18081/health
curl: (56) Recv failure: Connection reset by peer
```

![Битый backend: unhealthy, обе проверки curl завершились ошибкой 56](lab3-advanced/assets/02-broken.png)

## 4. Откатили

```bash
bash scripts/release.sh rollback
```

Скрипт сам читает `rollback`, подставляет digest в `APP_IMAGE` и запускает обычный Compose без экспериментальных настроек:

```bash
docker compose up -d --no-deps --force-recreate --wait --wait-timeout 120 backend
```

`--no-deps` оставляет PostgreSQL в покое, `--force-recreate` заменяет контейнер, `--wait` ждёт готовности. Затем скрипт проверяет `/health` с хоста. Сокращённый вывод:

```text
rollback: ghcr.io/tanzor-disco/based-todo-list@sha256:c5f9f3c1db23e987b74f7ab0c47d2a27d0ed871c35a9654a5dfe9448491e2e3d
WARN[0010] StopSignal SIGTERM failed to stop container todo-lab3-drill_backend_1 in 10 seconds, resorting to SIGKILL
HTTP/1.1 200 OK
Date: Mon, 21 Dec 2026 22:18:56 GMT
Content-Length: 0

rollback: 11884 ms
```

| Контейнер | Сломали | Откатили |
| --- | --- | --- |
| Backend | `14b3728403ff` — `sleep 86400`, unhealthy | `7c1fcdeb01a0` — `./todo-backend`, healthy |
| PostgreSQL | `7a44d4962aff` — healthy | `7a44d4962aff` — healthy |

На всякий случай ещё раз сам:

```console
$ curl -i http://127.0.0.1:18081/health
HTTP/1.1 200 OK
Date: Mon, 21 Dec 2026 22:18:56 GMT
Content-Length: 0
```

![Откат за 11 884 мс: рабочий образ, оба контейнера healthy и два ответа 200 OK](lab3-advanced/assets/03-rollback.png)

## 5. Что там с деньгами (временем)?

**11,884 секунды** от начала операции отката до успешного ответа `/health`. В замер вошли остановка битого контейнера, запуск рабочего, ожидание готовности и `curl`. Образ уже был на машине. Время на обнаружение аварии и раздумья «а кто это сделал?» в замер не входит. А Вася спит, код никто быстро не исправит.

Из них 10 секунд Podman ждал, пока битый контейнер завершится по `SIGTERM`. Не дождался и отправил `SIGKILL`. Вот откуда предупреждение на скрине. Получается, большую часть времени мы не поднимали рабочий backend, а будили спящий. Спойлер: он не встал.

После запуска в `deploy-evidence/` остаются `timing.txt`, `image.txt`, `containers.txt` и `health.txt`. В Good CI они попадают в artifact деплоя. Для ручного отката на runner нужны тот же пользователь, тот же Compose-проект и `POSTGRES_PASSWORD` из секрета `TODO_DB_PASSWORD`. Сам пароль в файлах с digest не хранится.

Откатывается только приложение. Если новая версия успела сделать несовместимую миграцию БД, старый бинарник сам по себе данные не вернёт. И старый образ удалять из GHCR и локального кеша одновременно тоже не стоит.

## 6. Вывод

Даже если бэк упадет как Стас Барецкий, мы можем его поднять секунд за 11, без учёта времени на обнаружение лежащего Стаса.
