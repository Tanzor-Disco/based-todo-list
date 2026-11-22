# Лабораторная работа 1

## Тема работы

Настройка nginx как точки входа и балансировщика для приложения со списком задач.

## Цель работы

Обеспечить HTTPS, раздачу frontend через nginx и доступ к API при отказе одной из двух копий backend.

## Используемые технологии

- Go, React и PostgreSQL — исходное приложение.
- Docker Compose — выбранная среда локального запуска.
- nginx — планируемый обратный прокси и балансировщик.

## Подготовка backend

Работа выполняется в ветке `lab1`.

Добавлены настройки через переменные окружения:

| Переменная | Назначение | Значение по умолчанию |
| --- | --- | --- |
| `URI` | Строка подключения к PostgreSQL | Обязательна |
| `LISTEN_ADDR` | Адрес и порт HTTP-сервера | `:8080` |
| `INSTANCE_ID` | Идентификатор копии backend | `backend-1` |

Backend добавляет в HTTP-ответы заголовок `X-Backend-ID`. Он позволит определить, какая копия обработала запрос. Для лабораторной предполагаются разные порты и идентификаторы двух копий.

Файл `.env` стал необязательным: настройки можно передавать через окружение контейнера. Если `URI` отсутствует, программа завершается с понятной ошибкой. Ошибки запуска HTTP-сервера теперь также выводятся в журнал.


## Проверка и текущий статус

### Этап 1: подготовка PostgreSQL

Создан `compose.yaml` - описание запуска приложения, с сервисом `postgres` на основе образа `postgres:17`. При первой инициализации создаются пользователь `todo`, база `todo` и таблицы из `001_init.up.sql`.

Данные размещаются в именованном томе `postgres_data`.
Пароль хранится в локальном корневом `.env`.
Будущие backend будут обращаться к базе по внутренней сети Compose.

1. Запуск сервиса postgres
2. Потом проверка состояния
3. docker compose exec postgres - выполни команду внутри postgres  
psql -U todo -d todo - запусти клиент PostgreSQL и подключись к базе todo
пользователем todo  
-c '\dt' - выполни команду показа таблиц и заверши работу

```powershell
docker compose up -d --wait postgres
docker compose ps
docker compose exec postgres psql -U todo -d todo -c '\dt'
``` 

Скриншот:

![alt text](lab1/01-1.png)

Получен статус `healthy`; существуют таблицы `users`, `tasks`, `user_sessions`.


### Этап 2: запуск двух копий backend

Добавлен `backend/Dockerfile`. На стадии сборки образ `golang:1.26.4` загружает зависимости и компилирует приложение. В итоговый образ `scratch` копируются исполняемый файл и корневые сертификаты. Файлы `.env` исключены из контекста сборки через `.dockerignore`.

Обе копии используют один образ `based-todo-backend:lab1`, но разные настройки:

| Сервис | Адрес для проверки с Windows | `INSTANCE_ID` |
| --- | --- | --- |
| `backend-1` | `http://localhost:8081` | `backend-1` |
| `backend-2` | `http://localhost:8082` | `backend-2` |

Обе копии подключаются к `postgres:5432/todo` по внутренней сети Compose и запускаются после успешной проверки готовности базы.

Из корня репозитория выполнены команды:

```sh
docker compose build backend-1
docker compose up -d --wait backend-1 backend-2
docker compose ps
```
Скриншот:
![based-todo-list/reports/lab1/02-containers.png](lab1/02-1.png)

Сборка завершилась успешно.

Проверка работы с помощью утилиты curl

![alt text](lab1/03-1.png)

Регистрация тестового пользователя
Запрос POST направлен к первой копии backend по адресу    http://localhost:8081/api/register  
Статус 200 и KIND_ERR_NONE - значит успешно зарегестрирован пользователь.  
$cookies хранит сессию

![text](lab1/03-2.png)

Запрос POST направлен к первой копии backend на  
http://localhost:8081/api/main/task/create  
Получен HTTP-статус 200  
заголовок X-Backend-Id: backend-1 подтверждает обработку запроса первой копией.

![alt text](lab1/03.png)

получение задачи через обе копии.  
Для проверки совместного использования данных выполнены GET-запросы /api/main/tasks к первой и второй копиям backend на портах 8081 и 8082.

В результате второго этапа запущены две копии backend на разных портах, подключённые к общей базе PostgreSQL. Ручная проверка показала, что обе копии принимают одну сессию пользователя и возвращают одну и ту же созданную задачу. Теперь их можно подключить к nginx для распределения запросов.


### Этап 3: nginx и балансировка API

Добавлен сервис `nginx` на основе `nginx:1.28-alpine`. Общие настройки находятся в nginx/nginx.conf. Этот файл подключает nginx/default.conf, содержащий группу backend и правила обработки запросов сайта. Подключены к контейнеру только для чтения.  
Группа `upstream todo_backend` содержит адреса `backend-1:8081` и `backend-2:8082`.  
В `location /api/` директива `proxy_pass http://todo_backend` передаёт запрос группе без удаления префикса `/api/`.  
Мы не указали специальный алгоритм распределения, поэтому применяется стандартный round-robin — распределение по кругу. Сначало backend-1 потом backend-2 и тд. 

Время установления соединения с backend ограничено двумя секундами, а пауза между операциями чтения ответа - десятью секундами. При ошибке связи или таймауте nginx может обратиться к другой копии, общее число попыток ограничено двумя. Принудительное повторение уже переданных POST-запросов не включено, чтобы избежать повторного создания данных. 

При использовании порта 80 возник конфликт. Занят другим процессом. (ниже исправлю)

Корневой адрес `http://localhost:8080/` пока возвращает текст nginx. Frontend через nginx будет подключён следующим этапом.

Выполнены команды из корня проекта:

```sh
docker compose up -d --wait nginx
docker compose exec nginx nginx -t
```

![based-todo-list/reports/lab1/04-2.png](lab1/04-2.png)

```bash
Honor Pro@LAPTOP-HONMUVU7 MINGW64 ~/vscode-dir/devops-lab/based-todo-list (lab1)
$ cookies=$(mktemp)

Honor Pro@LAPTOP-HONMUVU7 MINGW64 ~/vscode-dir/devops-lab/based-todo-list (lab1)
$ username="balance-demo-$(date +%s)"

Honor Pro@LAPTOP-HONMUVU7 MINGW64 ~/vscode-dir/devops-lab/based-todo-list (lab1)
$ curl -sS \
  -c "$cookies" \
  -H 'Content-Type: application/json' \
  -d "{\"Username\":\"$username\",\"Password\":\"local-demo-password\"}" \
  http://localhost:8080/api/register
{"error_kind":"KIND_ERR_NONE","data":null}
Honor Pro@LAPTOP-HONMUVU7 MINGW64 ~/vscode-dir/devops-lab/based-todo-list (lab1)
$ curl -sS -i -b "$cookies" http://localhost:8080/api/main/tasks
HTTP/1.1 200 OK
Server: nginx/1.28.3
Date: Sun, 15 Nov 2026 17:35:00 GMT
Content-Type: application/json
Content-Length: 40
Connection: keep-alive
X-Backend-Id: backend-1

{"error_kind":"KIND_ERR_NONE","data":[]}
Honor Pro@LAPTOP-HONMUVU7 MINGW64 ~/vscode-dir/devops-lab/based-todo-list (lab1)
$ curl -sS -i -b "$cookies" http://localhost:8080/api/main/tasks
HTTP/1.1 200 OK
Server: nginx/1.28.3
Date: Sun, 15 Nov 2026 17:35:03 GMT
Content-Type: application/json
Content-Length: 40
Connection: keep-alive
X-Backend-Id: backend-2

{"error_kind":"KIND_ERR_NONE","data":[]}
```

Для проверки балансировки выполнены два запроса на один адрес nginx — http://localhost:8080/api/main/tasks — с одной cookie сессии. Оба запроса завершились со статусом HTTP 200, но заголовки X-Backend-Id содержат разные значения: backend-1 и backend-2. Это подтверждает, что nginx передаёт запросы обеим копиям backend.

### Этап 4: раздача frontend через nginx

Вместо использования готовых файлов из backend/server/static используется отдельный сервис frontend-build, который будет собирать статику и из общего тома frontend_dist, nginx будет забирать файлы оттуда.

#### Сборка frontend в общий том

`frontend-build` собирает интерфейс в `/app/dist`, затем заменяет содержимое отдельного тома `frontend_dist`, подключённого как `/output`. nginx читает этот том через `/usr/share/nginx/html` только для чтения.

Перед обновлением тома остановите nginx: копирование файлов не является атомарным. Команды выполняются вручную из корня `based-todo-list`:

```sh
docker compose stop nginx
docker compose build frontend-build
docker compose up -d nginx
```

```sh
$ docker compose stop nginx
[+] Stopping 1/1
 ✔ Container based-todo-lab1-nginx-1  Stopped                              0.5s 

$ docker compose build frontend-build
[+] Building 92.4s (13/13) FINISHED  ...


$ docker compose up -d nginx
[+] Running 6/6
 ✔ Volume based-todo-lab1_frontend_dist        Created                     0.0s 
 ✔ Container based-todo-lab1-postgres-1        Healthy                     1.4s 
 ✔ Container based-todo-lab1-backend-1-1       Running                     0.0s 
 ✔ Container based-todo-lab1-backend-2-1       Running                     0.0s 
 ✔ Container based-todo-lab1-frontend-build-1  Exited                      6.4s 
 ✔ Container based-todo-lab1-nginx-1           Started                     6.3s 
```

React собирается при запуске контейнера, когда общий том уже подключён. Изменения исходников требуют повторной сборки образа `frontend-build`.

Старый обработчик статики Go и `backend/server/static` теперь удалены из исходников. Backend требуется пересобрать и пересоздать.

![alt text](lab1/05-2.png)


![alt text](lab1/05-3.png)


![Состояние сервисов после сборки frontend](lab1/05-1.png)

Как видим, контейнер frontend-build уже выполнился передал файлы в том и закрылся.

Проверим работу конфига default

![based-todo-list/reports/lab1/05-4.png](lab1/05-4.png)

Проверка интерфейса в браузере: открыть `http://localhost:8080/register`

![based-todo-list/reports/lab1/05-4.png](lab1/05-5.png)

Страница с задачами, добавление работает.

![based-todo-list/reports/lab1/05-4.png](lab1/05-6.png)

### Этап 5: HTTPS и самоподписанный сертификат

Для локального HTTPS создан самоподписанный сертификат средствами OpenSSL. Сертификат предназначен для имени localhost и адреса 127.0.0.1, срок действия — 365 дней. Файл localhost.crt содержит публичный сертификат, а localhost.key — закрытый ключ. Папка с ними исключена из Git.

Освободил порт 80 и поменял в конфиге и compose порты на 80 и 443.

Скрипт для создания сертификата - create-local-cert.sh

![alt text](lab1/06-1.png)

Скрипт создал ключ и сертификат.
Папка nginx/certs подключена внутрь контейнера nginx по пути 
/etc/nginx/certs только для чтения.

#### Настройки HTTP и HTTPS

default.conf:

```
server {
    listen 80;
    server_name localhost;
    return 301 https://localhost$request_uri;
}

server {
    listen 443 ssl;
    server_name localhost;
    ssl_certificate /etc/nginx/certs/localhost.crt;
    ssl_certificate_key /etc/nginx/certs/localhost.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ...

```

nginx возвращает перенаправление 301 на HTTPS.  
Переменная $request_uri сохраняет путь и параметры исходного запроса.

На порту 443 nginx принимает HTTPS-соединения, используя созданные сертификат и закрытый ключ.

Все работает
![alt text](lab1/06-2.png)

### Этап 6 — раздача документации через `alias`

Создал страницу `docs/index.html`. Чтобы nginx видел её внутри контейнера, подключил папку проекта в разделе `volumes` сервиса `nginx` в `compose.yaml`:

```yaml
- ./docs:/srv/lab-docs:ro
```

В HTTPS-блоке файла `nginx/default.conf` указал, по какому адресу открывать документы:

```nginx
location /docs/ {
    alias /srv/lab-docs/;
}
```

При запросе `/docs/index.html` nginx заменяет префикс `/docs/` на `/srv/lab-docs/` и читает файл `/srv/lab-docs/index.html`. По короткому адресу `/docs/` открывается та же страница благодаря настройке `index index.html`.

Проверка:

![alt text](lab1/07-1.png)


### Этап 7 — виртуальные хосты

Настроил два сайта на одном IP-адресе и порту 443. В `nginx/default.conf` для каждого сайта указан свой `server_name`. Для `localhost` nginx отдаёт приложение со списком задач. Для `second.localhost` он читает страницу из `/srv/second-site`. В Compose эта папка подключена как `./second-site:/srv/second-site:ro`.

Для второго имени создал отдельный локальный сертификат.  
Затем `docker compose up -d nginx`. 
Также корректируем default.conf.  
На порту 80 оба известных имени перенаправляются на HTTPS. Переменная `$host` в `return 301 https://$host$request_uri` сохраняет имя выбранного сайта.

Проверил из корня проекта в PowerShell:

![alt text](lab1/08-1.png)

```powershell
curl.exe -si --cacert nginx/certs/localhost.crt https://localhost/
curl.exe -si --resolve second.localhost:443:127.0.0.1 --cacert nginx/certs/second.localhost.crt https://second.localhost/
curl.exe -sI --cacert nginx/certs/localhost.crt -H "Host: unknown.test" https://localhost/
```

```
PS C:\Users\Honor Pro\vscode-dir\devops-lab\based-todo-list> curl.exe -si --cacert nginx/certs/localhost.crt https://localhost/                                                       
HTTP/1.1 200 OK
Server: nginx/1.28.3
Date: Sat, 21 Nov 2026 23:47:13 GMT
Content-Type: text/html
Content-Length: 477
Last-Modified: Sat, 21 Nov 2026 23:34:33 GMT
Connection: keep-alive
ETag: "6b022a89-1dd"
Accept-Ranges: bytes

<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <link rel="icon" type="image/svg+xml" href="/favicon.png" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>cloud-base-app</title>
    <script type="module" crossorigin src="/assets/index-CvawxKk1.js"></script>
    <link rel="stylesheet" crossorigin href="/assets/index-BFn6SXaV.css">
  </head>
  <body>
    <div id="root"></div>
  </body>
</html>
PS C:\Users\Honor Pro\vscode-dir\devops-lab\based-todo-list> curl.exe -si --resolve second.localhost:443:127.0.0.1 --cacert nginx/certs/second.localhost.crt https://second.localhost/
HTTP/1.1 200 OK
Server: nginx/1.28.3
Date: Sat, 21 Nov 2026 23:47:24 GMT
Content-Type: text/html
Content-Length: 145
Last-Modified: Sat, 21 Nov 2026 23:38:49 GMT
Connection: keep-alive
ETag: "6b022b89-91"
Accept-Ranges: bytes

<!doctype html>
<html lang="ru">
<meta charset="utf-8">
<title>Второй проект</title>
<h1>Тебе сюда нельзя</h1>
</html>
PS C:\Users\Honor Pro\vscode-dir\devops-lab\based-todo-list> curl.exe -sI --cacert nginx/certs/localhost.crt -H "Host: unknown.test" https://localhost/                               
HTTP/1.1 404 Not Found
Server: nginx/1.28.3
Date: Sat, 21 Nov 2026 23:47:29 GMT
Content-Type: text/html
Content-Length: 153
Connection: keep-alive

```

Первые два запроса вернули `200 OK`. В первом HTML заголовок страницы — `cloud-base-app`, во втором — `Второй проект`. Параметр `--resolve` направляет запрос для второго имени на тот же локальный IP. В третьей проверке HTTPS-соединение установлено с `localhost`, а в самом HTTP-запросе передано неизвестное имя. Его обработал блок `default_server` и вернул `404 Not Found`.

### Этап 8 — ограничение частоты запросов к API

В `nginx/default.conf` перед блоками `server` задал среднюю частоту запросов для каждого IP-адреса клиента:

```nginx
limit_req_zone $binary_remote_addr zone=api_clients:1m rate=2r/s;
```

В существующий блок `location /api/` добавил две строки:

```nginx
limit_req zone=api_clients burst=2 nodelay;
limit_req_status 429;
```

Средняя частота для одного IP составляет два запроса в секунду - rate=2r/s.   Параметр `burst=2` допускает два дополнительных запроса в короткой серии, а `nodelay` сразу передаёт их backend.  

![alt text](lab1/09-1.png)

работает.

### Этап 9 — своя страница 404

Добавил в `frontend/public/404.html` сообщение об ошибке и ссылку на главную. При сборке фронтенда файл попадает в общий том `frontend_dist`, откуда nginx читает файлы сайта. В HTTPS-блок основного сайта `localhost` добавил правило:

```nginx
error_page 404 /404.html;

location = /404.html {
    internal;
}
```

Если файл по запрошенному пути отсутствует, существующая директива `try_files` возвращает 404. По правилу `error_page` nginx подставляет содержимое `404.html` в ответ с этим кодом. Директива `internal` оставляет точный путь `/404.html` для внутренних обращений nginx.

![reports/lab1/09-2.png](lab1/09-2.png)

### Этап 10 — защита /admin паролем

Создал отдельную учебную учётную запись `admin` утилитой `htpasswd`. Для первого запуска на этом компьютере файл можно создать из папки проекта в PowerShell командой ниже. Ключ `-c` создаёт файл заново, поэтому для последующей смены пароля его нужно убрать. Ключ `-B` выбирает bcrypt для хранения хэша.

```powershell
& C:/Apache24/bin/htpasswd.exe -cB nginx/admin.htpasswd admin
```

В Compose подключил файл с хэшем и страницу `nginx/admin.html` в контейнер nginx только для чтения.  
В HTTPS-блок сайта `localhost` добавил

```nginx
location = /admin {
    auth_basic "Lab admin";
    auth_basic_user_file /etc/nginx/admin.htpasswd;
    alias /srv/admin.html;
    default_type text/html;
}
```

Применил изменения через `docker compose up -d nginx`.   Проверил:

![alt text](lab1/10-0.png)

![alt text](lab1/10-2.png)

![alt text](lab1/10-1.png)

Без учётных данных nginx вернул `401 Unauthorized`

### Итоговая проверка

Итоговый скрипт: `sh scripts/check.sh`. Скрипт вошёл под отдельной учебной учётной записью и использовал одну и ту же сессию для всех запросов списка задач.

Исполнение скрипта:
```
$ sh scripts/check.sh

===== 1. HTTP → HTTPS (ожидаем 301) =====
301 -> https://localhost/

===== 2. Статика и API на одном хосте =====
    <title>cloud-base-app</title>
HTTP 200
GET /api/main/tasks: 401 backend-1

===== 3. Балансировка =====
200 backend-1
200 backend-2
200 backend-1
200 backend-2

===== 4. Документация через alias =====
<title>Docs</title>
HTTP 200

===== 5. Виртуальные хосты =====
second.localhost — ожидаем страницу второго проекта
<title>Второй проект</title>
HTTP 200
unknown.test — ожидаем 404
404

===== 6. Частые запросы (ожидаем 429 в серии) =====
200 backend-1
200 backend-2
200 backend-1
429 
200 backend-2
429 
429 
200 backend-1

===== 7. Своя страница 404 =====
    <h1>404 - страница не найдена</h1>
HTTP 404

===== 8. /admin без пароля (ожидаем 401) =====
401

===== 9. Остановка backend-1 (ожидаем 200 backend-2) =====
[+] Stopping 1/1
 ✔ Container based-todo-lab1-backend-1-1  Stopped                                             0.5s 
200 backend-2
[+] Running 2/2
 ✔ Container based-todo-lab1-postgres-1   Healthy                                             0.5s 
 ✔ Container based-todo-lab1-backend-1-1  Started                                             0.7s 
```
