# SiteHub

Входной контейнер для сервера Ubuntu: [Traefik](https://traefik.io/) v3 терминирует HTTPS,
автоматически выпускает и продлевает wildcard-сертификат Let's Encrypt для всех поддоменов
вашего домена и подключает новые сайты-контейнеры **без правок конфигурации и перезапусков**.

```
                 Интернет
                    │
   Cloudflare DNS:  A *.ваш-домен → IP сервера   (одна разовая запись; для Access — проксируется)
                    │
           ┌────────▼─────────┐
           │ traefik (SiteHub) │  :80 → редирект :443
           │ Let's Encrypt     │  :443 TLS, сертификат *.ваш-домен
           │ автообнаружение   │  (DNS-01 через Cloudflare API)
           └───┬────┬────┬────┘
               │    │    │     docker-сеть "proxy"
            site1 site2 siteN  (контейнеры сайтов из других репозиториев)
```

## Структура репозитория

```
├── docker-compose.yml      # входной контейнер traefik
├── traefik/traefik.yml     # шаблон статической конфигурации (рендерится при старте)
├── traefik/dynamic/        # bootstrap-роутер, security-заголовки, VPN-маршруты (hot-reload)
├── access/                 # защита от обхода Cloudflare Access
│   ├── systemd/            #   ipset-диапазоны CF и правило DOCKER-USER (юниты, таймер)
│   └── verifier/           #   forwardAuth-сервис проверки Access-JWT (Node, без зависимостей)
├── softether/              # VPN-сервер SoftEther (compose, systemd-юниты, шаблон секретов)
├── .env.example            # шаблон настроек (секреты — в .env, не в git)
├── scripts/
│   ├── install.sh          # идемпотентная установка на Ubuntu
│   ├── check.sh            # диагностика (read-only)
│   ├── install-vpn.sh      # идемпотентная установка варианта «сайты за VPN»
│   ├── check-vpn.sh        # диагностика VPN-варианта (read-only)
│   ├── install-access-guard.sh   # защита от обхода Access (диапазоны CF + недельный таймер)
│   ├── install-access-verify.sh  # проверка Access-JWT на входе (forwardAuth)
│   ├── install-vpn-trigger.sh    # флаг разрешения VPN для Windows (vpnwatch, vpn-window)
│   ├── vpn-window                # команда флага: -2, -1, 0 или минуты
│   └── windows/Check-VpnFlag.ps1 # минутная проверка флага на Windows: SoftEther + AnyDesk
├── examples/stub-site/     # сайт-заглушка для проверки
└── examples/vpn-site-windows/  # эталон сайта на Windows за VPN
```

## Требования

- Сервер Ubuntu (поддерживается 24.04 LTS) с публичным IP; свободные порты **80** и **443**.
- Домен с DNS на **Cloudflare**.
- API-токен Cloudflare с минимальными правами:
  1. Откройте <https://dash.cloudflare.com/profile/api-tokens> → **Create Token**.
  2. Шаблон **Edit DNS** → Permissions: `Zone — DNS — Edit`.
  3. Zone Resources: **только ваш домен** (не All zones).
  4. Скопируйте токен — он понадобится для `.env`.
- Email для аккаунта Let's Encrypt (уведомления о проблемах с сертификатами).

## Установка

```bash
git clone https://github.com/northis/sitehub
cd sitehub
chmod +x ./scripts/install.sh
sudo ./scripts/install.sh
```

Скрипт **идемпотентен**: каждый шаг пропускается, если уже выполнен, — безопасный
повторный запуск в любой момент. Гарантии: существующие Docker-контейнеры не
перезапускаются, конфигурация Docker-демона не меняется, правила ufw только
добавляются. Если `.env` отсутствует, скрипт создаст его интерактивно
(спросит `DOMAIN`, `LE_EMAIL`, `CF_DNS_API_TOKEN`; права файла — 600).

Что делает скрипт:

1. **Preflight** (до любых изменений): порты 80/443 свободны (иначе — выход с именем
   процесса), `.env` заполнен, мягкая проверка wildcard-DNS.
2. Docker — устанавливает только если отсутствует (официальный apt-репозиторий).
3. ufw — разрешает `OpenSSH`, `80/tcp`, `443/tcp`; включает, только если ещё не активен.
4. Создаёт docker-сеть `proxy`.
5. Поднимает traefik (`docker compose up -d`), ждёт healthy-статуса и выпуска
   wildcard-сертификата `*.<ваш-домен>` (запрос сертификата запускает
   bootstrap-роутер в `traefik/dynamic/bootstrap.yml`, сайты для этого не нужны).

### Разовая DNS-запись

В панели Cloudflare создайте запись (один раз на домен):

| Тип | Имя | Содержимое |
|---|---|---|
| A | `*` | публичный IP сервера |
| A | `@` | публичный IP сервера (опционально, для apex-домена) |

Proxy-статус (оранжевое облачко) — **DNS only** (серое), чтобы трафик шёл напрямую
на сервер. После этого новые поддомены DNS-действий **не требуют**.

Если вы планируете закрывать сайты через Cloudflare Access, запись `*` должна
быть **проксируемой** (оранжевое облачко) — см. раздел «Доступ только для
своих». В этом режиме `check.sh` показывает WARN по DNS — это ожидаемо.

## Добавление сайта

Новый сайт — это контейнер из любого репозитория, подключённый по простому контракту:
внешняя сеть `proxy` + три метки. Ничего в SiteHub менять и перезапускать не нужно —
Traefik подхватит сайт за несколько секунд (hot-plug).

Минимальный `docker-compose.yml` сайта:

```yaml
services:
  site1:
    image: myrepo/site1:latest   # любой HTTP-сервис (без TLS внутри)
    restart: unless-stopped
    networks:
      - proxy
    labels:
      traefik.enable: "true"
      traefik.http.routers.site1.rule: "Host(`site1.ваш-домен`)"
      traefik.http.services.site1.loadbalancer.server.port: "8080"
    # ports: НЕ указывать — внешний трафик приходит только через Traefik

networks:
  proxy:
    external: true
```

Деплой: `docker compose up -d` — и сайт доступен на `https://site1.ваш-домен`.

Если сайт приватный и вы включили проверку Access-JWT на входе (см. «Доступ
только для своих»), добавьте четвёртую метку — без неё проверка не применится:

```yaml
      traefik.http.routers.site1.middlewares: "cf-access-verify@file"
```

Что гарантирует Traefik каждому подключённому сайту:

- валидный wildcard-сертификат Let's Encrypt (автопродление, действий не требует);
- редирект всех HTTP-запросов на HTTPS (301/308);
- HSTS (`Strict-Transport-Security`: год, включая поддомены) на всех сайтах;
- заголовки `X-Forwarded-For`, `X-Forwarded-Proto`, `X-Forwarded-Host`,
  `X-Forwarded-Port` — приложение должно их учитывать (например, для https-ссылок);
- 503, пока контейнер сайта не запущен, и автоматическое восстановление после запуска.

Ограничения:

- wildcard-сертификат покрывает **один уровень** поддоменов: `site1.ваш-домен` — да,
  `a.b.ваш-домен` — нет;
- значение `Host(...)` должно быть уникальным на сервере (при дубле Traefik логирует
  конфликт, и поведение зависит от порядка обнаружения);
- TLS-метки сайтам не нужны: certresolver и домены заданы по умолчанию на входе.

## Доступ только для своих: Cloudflare Access (Zero Trust)

Опциональный режим: сайты можно закрыть от посторонних **беспарольной
авторизацией** [Cloudflare Access](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/)
(Zero Trust). Проверка входа происходит на сети Cloudflare, **до сервера**:
Traefik и сайт об авторизации не знают и по-прежнему доверяют любому запросу,
который до них дошёл. Пока пользователь не вошёл, запрос до контейнера сайта
просто не доходит — менять сайты не нужно.

```
Браузер → Cloudflare (Access: вход, политика) → Traefik → сайт
                ↑ без входа не пропускает      ↑ об авторизации не знает
```

- вход **без пароля**: пользователь вводит свой email и получает одноразовый
  код письмом (One-time PIN) — пароль не создаётся и не хранится;
- доступ — только у адресов из политики: вы и те, кого вы добавите;
- wildcard-приложение покрывает все поддомены сразу — новые сайты защищены
  автоматически;
- бесплатный план Zero Trust — до 50 пользователей.

### Как это работает

Access — identity-aware proxy: Cloudflare пропускает к серверу только запросы
с действующей сессией Access, остальные получают страницу входа. Сайт
продолжает получать обычные HTTP-запросы и о защите не знает (при желании он
может прочитать email вошедшего из заголовка `Cf-Access-Jwt-Assertion`, но
это не обязательно).

Условие — **проксируемая DNS-запись** (оранжевое облачко): Access видит только
трафик, проходящий через сеть Cloudflare. При сером облачке запросы идут
напрямую на сервер, и Access их не касается.

Wildcard-сертификат это не ломает: Let's Encrypt выпускается через DNS-01 (не
HTTP-01), проксирование ему не мешает. Проверьте, что режим шифрования зоны —
**Full (strict)** (**SSL/TLS → Overview**): Cloudflare будет проверять
сертификат на сервере, а не игнорировать его.

### Включение

1. **Проксируйте запись**: в Cloudflare включите оранжевое облачко у записи
   `A *` (см. «Разовая DNS-запись»).
2. **Создайте организацию Zero Trust**: Dashboard → **Zero Trust**, задайте
   team name и план (Free).
3. **Добавьте беспарольный вход**: Zero Trust → **Integrations** →
   **Identity providers** → **Add new identity provider** → **One-time PIN**.
   Новым организациям Cloudflare по умолчанию включает вход через аккаунт
   Cloudflare — его можно оставить, но беспарольный вход даёт именно
   One-time PIN.
4. **Создайте приложение**: Zero Trust → **Access controls** →
   **Applications** → **Create new application** → **Self-hosted and private**:
   - **Public hostname**: Subdomain `*`, Domain `ваш-домен` — покроет все
     текущие и будущие поддомены. Чтобы закрыть только отдельные сайты,
     укажите конкретный поддомен (`site1`);
   - **Policy**: Action **Allow**, Include → **Emails** — ваш адрес (по адресу
     на строку);
   - **Login methods**: включите **One-time PIN**;
   - **Session duration**: например, `24 hours` — как часто придётся входить
     заново.
5. **Включите deny-by-default (рекомендуется)**: Zero Trust → **Access
   controls** → **Access settings** → **Block traffic to all domains in this
   account**. Тогда поддомен без приложения будет закрыт (Error 1050), и новый
   сайт не окажется публичным по ошибке. Настройка действует на **все домены
   аккаунта Cloudflare** — публичные сайты придётся перечислить явно (ниже).

Проверка: откройте `https://site1.ваш-домен` в приватном окне — вместо сайта
должна открыться страница входа Cloudflare, после ввода кода — сайт. `curl`
без сессии получает редирект на страницу входа:

```bash
curl -sS -o /dev/null -w '%{http_code} -> %{redirect_url}\n' https://site1.ваш-домен/
# ожидание: 302 -> https://<team-name>.cloudflareaccess.com/...
```

### Кого пускать

- **Добавить человека**: приложение → **Policies** → правило **Allow** →
  **Include → Emails** — добавьте адрес. Письмо с кодом приходит только
  адресам из политики; остальным страница всё равно говорит «код отправлен».
- **Убрать человека**: удалите адрес из политики. Действующие сессии доживут
  до конца Session duration; прервать сразу — Zero Trust → **Team &
  Resources** → **Users** → **Revoke**.
- **Не делайте** политику с Include → **Everyone** и не оставляйте в политике
  только **Login Methods → One-time PIN**: так Access пустит любого, кто
  введёт свой email.
- Для программного доступа (скрипты, мониторинг) у Cloudflare есть
  **service tokens** — вход в браузере не нужен.
- Нативным приложениям (Windows/Android-клиенты) нужен токен аутентификации;
  как его получить и вернуть в приложение — в разделе
  [«Клиенты кроме браузера: Access и фолбэк»](#клиенты-кроме-браузера-access-и-фолбэк).


### Клиенты кроме браузера: Access и фолбэк

Браузеру и PWA Access **не нужен**: защита целиком на стороне Cloudflare, а
сам сайт (в том числе тот, что на Windows за VPN) об авторизации ничего не
знает — он получает обычный HTTP-запрос. Но у нативного клиента
(Windows-приложение, Android-приложение, CLI) нет браузера, который сам держит
сессию Access. Ему нужен токен аутентификации, иначе на закрытом сайте он
упрётся в 302 на страницу входа.

Всё ниже — про **любой сайт, проксируемый через SiteHub**: клиент не знает
внутренностей сайта, он работает только с доменом и cookie. Сайт для этого
менять не нужно.

Два способа получить доступ:

- **Браузерный вход (как у сайта).** Клиент открывает в системном браузере
  `https://<домен>/login`; Cloudflare Access показывает страницу входа и после
  неё ставит на домен cookie `CF_Authorization`. Дальше клиент ходит с этой
  cookie — для Traefik и сайта это обычный запрос.
- **Service token (без браузера).** Zero Trust → Access controls → **Service
  auth** → Create service token; клиент шлёт `CF-Access-Client-Id` и
  `CF-Access-Client-Secret`, браузер не нужен. Удобно для фоновых запросов
  (обновление, синхронизация) и для клиентов, где входа в браузере нет.

**Фолбэк для не-веб клиентов.** Если приложение должно уметь **явно**
выходить и входить заново (и не хранить статический service token), одного
браузерного входа мало: cookie `CF_Authorization` живёт на домене, и браузер
не отдаст её стороннему приложению — ни через JS (она `HttpOnly`), ни через
loopback-порт (другой origin, cookie туда не поедет). Поэтому после входа
Access клиент возвращается в приложение по его URI-схеме (`<scheme>://callback`)
с токеном в параметрах — это и есть «войти в браузере → оказаться в
приложении». Приложение сохраняет токен защищённо (DPAPI/Credential Manager
на Windows, Keystore на Android), при 401 просит войти снова, а кнопка
«Выйти» стирает токен.

Механика простая: на входе (Traefik) нужен небольшой путь-возврат, который
после того, как Access пропустил запрос, отдаёт `CF_Authorization` в редиректе
на URI-схему конкретного клиента:

```
Браузер → https://<домен>/login                 (Access пускает после входа)
        → https://<домен>/__app/callback        (Access уже пропустил)
        → 302 <scheme>://callback?token=<CF_Authorization>
        → приложение сохраняет токен и ходит с ним в запросах
```

Cookie-значение передаётся в URL один раз (клиент забирает его и сразу
сохраняет), дальше клиент шлёт `Cookie: CF_Authorization=...`. Путь-возврат
должен быть закрыт тем же Access (иначе это открытая выдача сессии), а его
домен и redirect-путь прописываются в приложении Access. Без Access
(обычный сайт без CF) путь-возврат не нужен вовсе — клиент ходит напрямую.

Для мобильного клиента (Android) та же схема: приложение регистрирует
intent-filter на свою URI-схему, после входа Access браузер открывает
`<scheme>://callback?token=...`, приложение забирает токен и хранит его в
Keystore. Если платформа не даёт зарегистрировать схему — тот же токен можно
вернуть на loopback `http://127.0.0.1:PORT/callback?token=...` (порт слушает
само приложение на время входа); меняется только точка возврата.

`CF_Authorization` проверяется только Cloudflare: сам сервер сайта её не
читает и не проверяет, а forwardAuth-верификатор `cf-access-verify` проверяет
только заголовок `Cf-Access-Jwt-Assertion`, который Cloudflare подставляет к
запросу (в том числе с валидной cookie). Поэтому:
- без Access (обычный сайт без CF, VPN-сайт без middleware) нативный клиент
  идёт напрямую, как PWA;
- с Access клиент обязан иметь действующую cookie или service token;
- session duration и политика задаются в приложении Access и действуют на
  клиент так же, как на браузер;
- сам сайт при этом не меняется: путь-возврат — это отдельный маршрут на
  входе (Traefik/верификатор) и настройка приложения Access, а не код сайта.

**Чего фолбэк не делает.** Экспортировать `CF_Authorization` из веб-части
нельзя: её ставит Cloudflare, до сайта она не доходит в читаемом виде
(приходит только заголовок `Cf-Access-Jwt-Assertion`), а из JS она
недоступна — `HttpOnly`. Экспортировать из JS можно только **собственные
cookie сайта**, если сайт их заведёт и отдаст (например, JSON-эндпоинт вида
`GET /api/session`). Это дополнение к пути-возврату, а не его замена: путь
на входе даёт `CF_Authorization` для самого гейта, а свои cookie клиент
забирает у сайта, если они появятся. Читать cookie-базу браузера (метод
yt-dlp) — не фолбэк, а обход: это не «явный вход», и современный Chrome его
блокирует.

### Публичные сайты-исключения

Если большинство сайтов приватные, а отдельные должны быть открыты всем:

- проще всего не использовать wildcard-приложение, а завести приложения
  только для приватных поддоменов;
- либо оставить wildcard и добавить отдельное приложение для публичного
  поддомена (`public.ваш-домен`) с политикой **Bypass** (Include → Everyone):
  по документации Cloudflare более специфичное правило имеет приоритет, но
  поведение стоит проверить именно в вашем аккаунте.

**Bypass** полностью отключает Access для поддомена и не логирует запросы —
для внутренних сайтов он не подходит.

Если включена проверка Access-JWT на входе (см. ниже), публичный поддомен
оставляйте **без** метки `cf-access-verify@file`, а глобальный режим проверки
(`--global`) с публичными сайтами несовместим: у Bypass-запросов токена нет.

### Чтобы Access не обошли напрямую

Access защищает только трафик через Cloudflare. Сервер по-прежнему слушает
443 на публичном IP: зная IP, можно обратиться к Traefik напрямую с нужным
заголовком `Host` и попасть на сайт мимо Access. Закройте это, разрешив
80/443 (опубликованные порты входного контейнера) только с диапазонов
Cloudflare. Важно: **ufw порты Docker-контейнеров
не фильтрует** — правило нужно в цепочке `DOCKER-USER`. Включайте после того,
как Access настроен, а запись `*` проксируется:

```bash
chmod +x ./scripts/install-access-guard.sh   # если файл ещё не исполняемый
sudo ./scripts/install-access-guard.sh
```

Скрипт **идемпотентен** и делает всё сам:

- создаёт наборы `cloudflare4`/`cloudflare6` (ipset) и правило `DOCKER-USER`:
  80/443 на внешнем интерфейсе доступны только с диапазонов Cloudflare (если
  у сервера есть IPv6 и Docker управляет им — то и в `ip6tables`). Правило
  матчит **исходный** порт назначения (до DNAT), поэтому другие сервисы на
  сервере не затрагиваются, даже если их внутренний порт — 80 или 443
  (например, VPN, опубликованный как `8433:443`);
- ставит systemd-юниты: `sitehub-cf-ips.service` применяет правило при
  загрузке и после `systemctl restart docker` (перезапуск Docker очищает
  цепочку), а `sitehub-cf-ips-refresh.timer` **раз в неделю** (по
  понедельникам) скачивает актуальные `ips-v4`/`ips-v6`, атомарно подменяет
  содержимое наборов и повторно применяет правило, если оно пропало. При
  ошибке загрузки или подозрительно коротком ответе старые диапазоны
  остаются в силе — трафик не обрывается;
- отказывается включаться, если запись `*` резолвится напрямую на IP сервера:
  тогда правило отрезало бы сайты от интернета. Включите оранжевое облачко и
  повторите; проверку можно пропустить флагом `--force`.

Правило действует только на пакеты с внешнего интерфейса: SSH, VPN-сайты и
трафик внутри Docker не затрагиваются.

Проверка и откат:

```bash
systemctl list-timers sitehub-cf-ips-refresh.timer   # следующий запуск
sudo systemctl start sitehub-cf-ips-refresh.service  # обновить сейчас
journalctl -u sitehub-cf-ips-refresh.service         # логи обновления
sudo ipset save cloudflare4 | head                   # текущие диапазоны
sudo iptables -L DOCKER-USER -v -n | grep DROP       # счётчики сработавших правил
sudo ./scripts/install-access-guard.sh remove        # снять защиту
```

Отключать защиту только через `remove`: юниты сами возвращают правило
(например, после перезапуска Docker), поэтому `systemctl stop` — не выключатель.

Проверка, что прямой доступ по IP закрыт (запускать **не на сервере**, а с любой
внешней машины: трафик с самого сервера правило не фильтрует — он не проходит
цепочку `FORWARD`, и проверка будет ложно-успешной):

```bash
./access/check-direct-access.sh site.ваш-домен 203.0.113.10
```

Ожидание: шаг 1 — `OK` (правило `DROP` молча роняет пакеты, поэтому именно
таймаут, а не «connection refused»); шаг 2 — `200` (сайт) или `302` на
`https://<team>.cloudflareaccess.com/...` (страница входа Access). Если шаг 2
тоже не отвечает — запись не проксируется либо скрипт запущен на сервере.

На сервере в этот момент видно, что сработало именно правило защиты (счётчик
пакетов растёт):

```bash
sudo iptables -L DOCKER-USER -v -n | grep ctorigdstport
```

**Важно:** фильтр проверяет только источник запроса — что он пришёл из сети
Cloudflare, — но не то, что посетитель прошёл Access. Кто может отправить
запрос с CF-адреса (например, Worker в вашей же зоне), обойдёт такую защиту;
закрывает это проверка Access-JWT ниже.

### Проверка Access-JWT на входе (опционально)

Cloudflare добавляет к каждому запросу, прошедшему Access, заголовок
`Cf-Access-Jwt-Assertion`. Если проверять его на входе, запрос дойдёт до
сайта только с действующей сессией: подпись RS256, срок действия, `iss` и
`aud` сверяются с ключами и приложением вашей команды. Запрос с CF-адреса без
сессии получает 401/403 — обход через Workers перестаёт работать.

Установка (идемпотентно):

```bash
chmod +x ./scripts/install-access-verify.sh   # если файл ещё не исполняемый
sudo ./scripts/install-access-verify.sh
```

Скрипт спросит **team domain** (`https://<team-name>.cloudflareaccess.com`) и
**Application Audience (AUD)** приложения (Zero Trust → Access controls →
Applications → Configure → Additional settings), создаст
`access/verifier/.env`, соберёт и запустит контейнер `cf-access-verify`:
наружу портов нет, он доступен только Traefik из docker-сети `proxy`.

Дальше включите проверку на приватных сайтах — четвёртая метка на роутере
(Traefik подхватит её без перезапуска):

```yaml
      traefik.http.routers.site1.middlewares: "cf-access-verify@file"
```

Или сразу для всех сайтов:

```bash
sudo ./scripts/install-access-verify.sh --global   # CF_ACCESS_VERIFY_GLOBAL=true
```

Глобальный режим строже, но публичные сайты-исключения (политика **Bypass**)
начнут получать 401 — если они нужны, используйте метки.

Что проверяется: подпись RS256 по публичным ключам команды
(`https://<team>.cloudflareaccess.com/cdn-cgi/access/certs`; кэш на час,
перечитывается при ротации ключей), `iss`, `aud` (AUD приложения),
`exp`/`nbf`. Клиентские заголовки в сервис проверки не передаются, а
`Cf-Access-Authenticated-User-Email`, который сервис возвращает из
проверенного токена, Traefik **перезаписывает** — сайт может ему доверять.

Проверка и откат:

```bash
docker logs cf-access-verify    # отказы с причиной (allow/deny + email)
# локальный запрос идёт мимо Cloudflare, поэтому 401 — это ожидаемо:
curl -ks -o /dev/null -w '%{http_code}\n' -H "Host: site1.ваш-домен" https://localhost/
sudo ./scripts/install-access-verify.sh remove
```

`remove` не убирает метки с сайтов: снимите их сами, иначе сайты будут
отвечать 500 (цель middleware исчезла).

### Ограничения

- Access действует только на проксируемые (оранжевые) записи.
- **Фильтр по диапазонам Cloudflare — это фильтр источника, а не проверка
  входа.** Диапазоны общие для всех клиентов Cloudflare, и запрос из сети CF
  такой фильтр пропустит: например, отправленный Worker'ом **в вашей же
  зоне** (по умолчанию он обращается к своему домену напрямую к origin, минуя
  Access — см. флаг `global_fetch_strictly_public`). Хостинг собственного
  сайта за Cloudflare обхода не даёт: браузер посетителя подключается со
  своего адреса, подставить чужой `Host` нельзя, `resolveOverride` работает
  только внутри своей зоны. Дыру закрывает проверка Access-JWT на входе (см.
  выше), а максимально строгий вариант — **Cloudflare Tunnel** (origin вообще
  не слушает публично).
- Wildcard `*.ваш-домен` покрывает **один уровень** поддоменов, как и
  сертификат: `site1.ваш-домен` — да, `a.b.ваш-домен` — нет.
- Код One-time PIN одноразовый и живёт 10 минут; письма приходят с
  `noreply@notify.cloudflare.com` — добавьте адрес в allowlist, если почта
  фильтрует такие письма.
- При включённом Access `check.sh` показывает WARN по DNS: запись `*`
  проксируется, и wildcard отвечает адресами Cloudflare, а не IP сервера, —
  это ожидаемо.

## Диагностика

```bash
./scripts/check.sh        # сводка OK/WARN/FAIL: traefik, порты, сеть, сертификат, DNS, редирект
docker logs traefik       # логи входного контейнера
docker logs <сайт>        # логи контейнера сайта
docker logs cf-access-verify   # проверка Access-JWT (если установлена)
```

`check.sh` ничего не изменяет (read-only) и показывает остаток срока действия
сертификата (WARN, если меньше 21 дня).

## Пример: сайт-заглушка

Для сквозной проверки после установки:

```bash
cd examples/stub-site
DOMAIN=ваш-домен docker compose up -d
```

Откройте `https://stub.ваш-домен` — страница должна открыться с валидным
сертификатом; `http://` редиректит на `https://`. Удаление примера:
`docker compose down` из каталога `examples/stub-site`.

## Сайты за VPN (SoftEther)

Вариант для сайтов, которые работают на Windows-машине за NAT (например, за
MikroTik): машина подключается к SoftEther-серверу на Ubuntu исходящим
соединением, получает постоянный адрес в VPN `10.77.77.0/24`, а Traefik
маршрутизирует к её сайтам через туннель. Сайты на Ubuntu продолжают работать
как раньше — варианты не конфликтуют.

```
Windows (за NAT)                      Ubuntu (публичный IP)
┌───────────────────┐                ┌─────────────────────────────────────┐
│ SoftEther Client  │ ── TCP/8443 ─▶ │ softether: хаб REMOTE, local bridge │
│ 10.77.77.21       │ ◀── VPN (L2) ─ │ tap_vpn 10.77.77.1/24               │
│ Docker Desktop    │                │ traefik → vpn-sites.yml             │
│ site1 :8080       │ ◀───────────── │   http://10.77.77.21:8080           │
└───────────────────┘                └─────────────────────────────────────┘
```

### Установка на Ubuntu

На сервере с уже установленным SiteHub:

```bash
sudo ./scripts/install-vpn.sh
```

Скрипт **идемпотентен**: каждый шаг пропускается, если уже выполнен. Что он делает:

1. **Preflight** (до изменений): root, Docker, docker-сеть `proxy`, свободный порт
   `8443/tcp` (занят — выход с именем процесса; при работающем контейнере
   `softether` — SKIP).
2. **Секреты**: создаёт `softether/.env` (права 600, в git не попадает; шаблон —
   `softether/.env.example`) и **один раз** печатает сгенерированный пароль
   `VPN_USER_PASSWORD` — сохраните его для Windows.
3. **systemd-юниты**: `sitehub-vpn-tap.service` создаёт `tap_vpn`
   (`10.77.77.1/24`, MTU 1400) до старта Docker; `sitehub-vpn-net.service`
   добавляет правила iptables после старта Docker. Скрипты ставятся в
   `/usr/local/sbin/`, юниты — в `/etc/systemd/system/`.
4. **Firewall**: `ufw allow 8443/tcp` (только добавление).
5. **SoftEther**: хаб `REMOTE`, пользователь `site1` с адресом `10.77.77.21`,
   SecureNAT с DHCP (`10.77.77.100–200`), единственный TCP-слушатель `8443`
   (443/992/1194/5555 удалены), UDP выключен; сертификат сервера сохраняется в
   `softether/data/server.cer`.
6. **Мост**: контейнер `softether` (host net, `restart: unless-stopped`,
   `softether/compose.yaml`) и local bridge `REMOTE ↔ tap_vpn`.

Если Traefik установлен до появления file provider, один раз примените изменения
входного контейнера (ro-монтирование `traefik/dynamic`):

```bash
docker compose up -d
```

Добавление ещё одного сайта-хоста (например, второй Windows-машины): адрес —
внутри `10.77.77.0/24`, вне DHCP-пула `10.77.77.100–200`, не `.1` и не `.254`:

```bash
sudo ./scripts/install-vpn.sh add-user site2 10.77.77.22
```

Скрипт напомнит добавить маршрут в `traefik/dynamic/vpn-sites.yml`.

### Настройка Windows

1. Установите **SoftEther VPN Client** и создайте подключение (**New Connection
   Setting**):
   - **Host Name** — `IP-сервера`, **Port Number** — `8443`;
   - **Virtual Hub Name** — `REMOTE`;
   - **User Name** — `site1`, **Password** — `VPN_USER_PASSWORD` из вывода
     `install-vpn.sh` (или из `softether/.env`).
2. **Сертификат сервера (pinning)**: скопируйте `softether/data/server.cer` с
   Ubuntu на Windows; в свойствах подключения включите **Always Verify Server
   Certificate** и зарегистрируйте перенесённый сертификат через **Specify
   Individual Cert**. Сертификат самоподписанный — отключать проверку не следует,
   pinning защищает от подмены сервера.
3. **Ускорение UDP — выключить**: в **Advanced Settings** включите флаг
   **Disable UDP Acceleration** (по умолчанию флаг снят, ускорение разрешено).
4. **Автоподключение**: выберите подключение в VPN Client Manager и нажмите
   **Set as Startup Connection** в меню **Connect**; при необходимости включите
   **Reconnection Endless (Keep VPN Session Always)**.
5. Проверьте, что SoftEther-адаптер получил адрес `10.77.77.21` (DHCP по note
   пользователя); шлюз и DNS клиенту не выдаются.

**Docker Desktop.** Сайты — обычные контейнеры, но порт должен публиковаться на
**все интерфейсы**, а не на `127.0.0.1`: Traefik подключается к адресу
`10.77.77.21`, а не к localhost Windows-машины. Готовый пример —
`examples/vpn-site-windows/`:

```yaml
services:
  site1:
    image: nginx:alpine
    container_name: vpn-site1
    restart: unless-stopped
    ports:
      - "8080:80"          # на все интерфейсы; не 127.0.0.1
    volumes:
      - ./index.html:/usr/share/nginx/html/index.html:ro
```

Деплой (из каталога примера на Windows):

```bash
docker compose up -d
```

**Windows Firewall.** Разрешите входящие на порт сайта только с `10.77.77.1`
(адрес tap после MASQUERADE на Ubuntu) — в PowerShell от администратора:

```powershell
New-NetFirewallRule `
  -Name "SiteHub-VPN-Site1" `
  -DisplayName "SiteHub: site1 from VPN" `
  -Direction Inbound -Action Allow -Protocol TCP `
  -LocalPort 8080 `
  -RemoteAddress 10.77.77.1 `
  -Profile Any
```

**Автозапуск.** VPN-клиент поднимает стартовое подключение при загрузке Windows;
Docker Desktop запускается только после входа пользователя, поэтому включите
автологин. Альтернатива — Docker Engine в WSL2 (запускается как служба, без
Docker Desktop).

### Маршрут в Traefik

На Ubuntu добавьте запись в `traefik/dynamic/vpn-sites.yml` — файл смонтирован в
Traefik ro, `watch: true` подхватывает изменения без перезапуска:

```yaml
http:
  routers:
    site1-vpn:
      rule: "Host(`site1.ваш-домен`)"
      service: site1-vpn
  services:
    site1-vpn:
      loadBalancer:
        servers:
          - url: "http://10.77.77.21:8080"
```

Правила:

- имя роутера и сервиса (`site1-vpn`) должно быть уникальным на сервере;
- значение `Host(...)` уникально; поддомен — один уровень (`site1.ваш-домен` —
  да, `a.b.ваш-домен` — нет);
- TLS и редирект HTTP→HTTPS наследуются с entrypoint — отдельные TLS-настройки
  не нужны;
- сайты на одном Windows-хосте используют один адрес (`10.77.77.21`) и разные
  порты.

### Проверка

С Ubuntu — доступность сайта внутри VPN:

```bash
curl -sS http://10.77.77.21:8080/ -o /dev/null -w '%{http_code}\n'    # ожидание: 200
```

Из контейнера Traefik — это тот же путь, что у реального трафика (ловит
случай «с хоста видно, а Traefik — нет»: не поднят tap, нет правил или в
контейнере закэширован ICMP «сеть недоступна»):

```bash
docker compose exec -T traefik wget -qO- --timeout=5 http://10.77.77.21:8080/ >/dev/null \
  && echo "traefik -> site OK" || echo "traefik -> site FAIL"
```

Снаружи — через Traefik:

```bash
curl -sS https://site1.ваш-домен/ -o /dev/null -w '%{http_code} %{ssl_verify_result}\n'    # ожидание: 200 0
```

Общая диагностика VPN-варианта (read-only, код 1 при FAIL; проверяет и
доступность сайтов с хоста, и из контейнера Traefik):

```bash
sudo ./scripts/check-vpn.sh
```

### Диагностика

`check-vpn.sh` проверяет контейнер `softether`, `tap_vpn` и адрес, local bridge,
слушатель `8443`, правила iptables, ufw, сессии/DHCP и доступность сайтов из
`traefik/dynamic/vpn-sites.yml` — как с хоста, так и из контейнера `traefik`
(второй путь и есть путь реального трафика); каждая строка — `OK`/`WARN`/`FAIL`
с подсказкой.

Логи:

```bash
docker logs softether    # сервер, мост, подключения клиентов
docker logs traefik      # маршрутизация и ошибки в vpn-sites.yml
```

Сессии и выдачи DHCP внутри контейнера (hub-команды, пароль — `VPN_HUB_PASSWORD`
из `softether/.env`):

```bash
sudo docker exec softether vpncmd localhost:8443 /SERVER /HUB:REMOTE /PASSWORD:'<пароль хаба>' /CMD:"SessionList"
sudo docker exec softether vpncmd localhost:8443 /SERVER /HUB:REMOTE /PASSWORD:'<пароль хаба>' /CMD:"DhcpTable"
```

### Обновление

```bash
docker compose -f softether/compose.yaml pull && docker compose -f softether/compose.yaml up -d
```

Повторный `sudo ./scripts/install-vpn.sh` также идемпотентен и не затрагивает
Ubuntu-сайты.

### Откат

```bash
# 1. Остановить и удалить контейнер SoftEther:
docker compose -f softether/compose.yaml down

# 2. Остановить юниты: их ExecStop снимет правила iptables и удалит tap_vpn:
sudo systemctl disable --now sitehub-vpn-tap.service sitehub-vpn-net.service

# 3. Удалить юниты и скрипты:
sudo rm /etc/systemd/system/sitehub-vpn-tap.service /etc/systemd/system/sitehub-vpn-net.service
sudo rm /usr/local/sbin/sitehub-vpn-tap /usr/local/sbin/sitehub-vpn-net
sudo systemctl daemon-reload

# 4. Закрыть порт:
sudo ufw delete allow 8443/tcp
```

Если юниты уже удалены, а правила или `tap_vpn` остались, удалите их вручную:

```bash
sudo iptables -D DOCKER-USER -i tap_vpn -j ACCEPT
sudo iptables -D DOCKER-USER -o tap_vpn -j ACCEPT
sudo iptables -t nat -D POSTROUTING -s <подсеть proxy> -d 10.77.77.0/24 -o tap_vpn -j MASQUERADE
sudo iptables -t mangle -D FORWARD -p tcp --tcp-flags SYN,RST SYN -o tap_vpn -j TCPMSS --clamp-mss-to-pmtu
sudo iptables -t mangle -D FORWARD -p tcp --tcp-flags SYN,RST SYN -i tap_vpn -j TCPMSS --clamp-mss-to-pmtu
sudo ip link del tap_vpn
```

Удалите (или закомментируйте) записи VPN-сайтов в `traefik/dynamic/vpn-sites.yml`.
Ubuntu-сайты при откате не затрагиваются; файлы `softether/.env`, `softether/data/`,
`softether/logs/` можно удалить, если вариант больше не нужен.

## VPN по требованию (флаг разрешения)

Дополнительный режим к схеме [«Сайты за VPN»](#сайты-за-vpn-softether): вторая
Windows-машина держит SoftEther-подключение только пока на Ubuntu есть
разрешение, а в аварийной ситуации включает службу AnyDesk (`-2`), а на
обычных значениях держит её остановленной и `Disabled`. Сайты на Ubuntu не
затрагиваются.

```
Ubuntu /var/lib/vpn-trigger/win2.until   Windows №2
0                                        VPN отключён; служба AnyDesk остановлена и Disabled
-1                                       VPN включён постоянно; служба AnyDesk остановлена и Disabled
-2                                       VPN не меняется; служба AnyDesk запущена
1..240 минут                             VPN включён до указанного времени; служба AnyDesk остановлена и Disabled
```

Задачу на Windows (`scripts/windows/Check-VpnFlag.ps1`) Планировщик запускает
раз в минуту; она читает флаг по SSH под пользователем `vpnwatch` и кэширует
последнее успешно полученное значение. Если SSH недоступен, действует кэш:
`-1` продолжает держать VPN, `-2` — службу AnyDesk.

### Ubuntu

```bash
sudo ./scripts/install-vpn-trigger.sh
```

Скрипт идемпотентен и:

1. создаёт `/var/lib/vpn-trigger/win2.until` со значением `0` (существующее
   значение не меняет);
2. ставит команду `/usr/local/sbin/vpn-window`;
3. заводит пользователя `vpnwatch` без пароля и с оболочкой `/bin/sh` — ему
   разрешён только вход по ключу и только чтение флага.

Публичный ключ с Windows (`C:\ProgramData\VpnTrigger\id_ed25519.pub`)
добавляется одной командой:

```bash
sudo ./scripts/install-vpn-trigger.sh add-key 'ssh-ed25519 AAAA... win2-vpn-trigger'
```

Скрипт сам добавит ограничение
`restrict,command="/usr/bin/cat /var/lib/vpn-trigger/win2.until"` и выставит
права `root:vpnwatch 640`. Если в SSH включён `AllowUsers` или `AllowGroups`,
он предупредит: добавьте `vpnwatch` в список и перезагрузите SSH.

### Windows

Однократная подготовка Windows (каталог, ключ, `ssh_config`, `known_hosts`,
права `SYSTEM` на приватный ключ) — по гайду «SoftEther VPN по запросу»,
части IV–VII. В `C:\ProgramData\VpnTrigger` положите `Check-VpnFlag.ps1` из
`scripts/windows/`; профиль SoftEther должен называться как
`$VpnConnectionName` (по умолчанию `Ubuntu-Backup`).

На Windows должен быть установлен AnyDesk **как служба** — любым установщиком,
по любому пути:

```powershell
Get-Service AnyDesk | Select-Object Name,Status,StartType
```

Скрипт службу не устанавливает и не удаляет: он только запускает её на `-2`
и останавливает/переводит в `Disabled` на остальных значениях.

#### Служба AnyDesk

- `-2`: если служба `Disabled`, скрипт переводит её в `Manual`, запускает и
  проверяет `Running`. VPN не трогает.
- `0`, `-1` и минуты: скрипт останавливает службу и переводит её в `Disabled`;
  дальше VPN работает по флагу (`-1` — постоянно, `0` — выключен, минуты —
  окно).
- Служба управляется по имени `AnyDesk`, путь установки не важен. Если у
  кастомного клиента другое имя — поправьте `$AnyDeskService` в начале
  `Check-VpnFlag.ps1`.
- Если службы нет: на `-2` в журнал пишется ошибка, на остальных значениях
  скрипт просто не трогает AnyDesk.
- Пароль unattended-доступа задайте один раз в AnyDesk (Settings → Access →
  Unattended Access). Служба работает без залогиненного пользователя, в том
  числе на экране входа.

#### Если SSH недоступен 10 минут

Если чтение флага по SSH падает (например, `ssh: connect to host ...:
Connection timed out`), скрипт запоминает время первой ошибки в
`C:\ProgramData\VpnTrigger\ssh-failure-since.txt`. Пока сбой длится меньше
10 минут, используется последний успешно прочитанный флаг из
`allowed-until.txt` (без кэша — `0`).

После 10 минут непрерывных ошибок эффективный флаг считается равным `-2`:
скрипт запускает службу AnyDesk и один раз пишет в журнал
`SSH unavailable for N minutes; using emergency -2`. VPN при этом не трогается.

При первом успешном чтении флага файлы `ssh-failure-since.txt` и
`ssh-emergency.active` удаляются, в журнал пишется
`SSH restored; using flag <значение>`, и скрипт действует по фактическому
флагу. Удалить эти файлы вручную — сбросить таймер.

#### Таймаут SSH: AdGuard VPN

Если ошибка чтения флага — таймаут (`Connection timed out` или `Timeout:
ssh.exe`), с первой же минуты скрипт делает два шага от залогиненного
пользователя:

```
C:\Program Files\AdGuardVpn\AdguardVpn.Launcher.exe
# через 10 секунд:
C:\Program Files\AdGuardVpn\AdguardVpn.Launcher.exe /customProtocol "adguardvpn:connect_to_preferred"
```

Для этого создаются две одноразовые задачи: `SiteHub-AdGuardVpnLaunch`
(лаунчер без аргументов) и `SiteHub-AdGuardVpnConnect` (с URI), обе с
`-LogonType Interactive` (консоль или RDP). Если залогиненного пользователя
нет, AdGuard-попытка пропускается, в журнал пишется причина; остальная логика
продолжается. Первая попытка — на первом таймауте, затем не чаще раза в
10 минут; время последней попытки хранится в
`C:\ProgramData\VpnTrigger\adguard-last-attempt.txt`. При переходе в `-2`
(10 минут ошибок) попытка выполняется принудительно и дальше повторяется
каждые 10 минут, пока SSH не восстановится. При первом успешном чтении флага
обе задачи и файл времени удаляются. Если лаунчер не найден, в журнал пишется
причина, остальная логика продолжается.

Через 10 минут недоступности SSH включается аварийный `-2` (служба AnyDesk),
и в этот момент AdGuard-попытка выполняется принудительно — эти механизмы
работают совместно.

#### Общая задача-триггер

Затем зарегистрируйте задачу от `SYSTEM` раз в минуту (PowerShell от
администратора):

```powershell
$Action = New-ScheduledTaskAction `
  -Execute "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" `
  -Argument '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\ProgramData\VpnTrigger\Check-VpnFlag.ps1"'

$EveryMinute = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
  -RepetitionInterval (New-TimeSpan -Minutes 1)

$Settings = New-ScheduledTaskSettingsSet -StartWhenAvailable `
  -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Seconds 45) `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

Register-ScheduledTask -TaskName "SoftEther-VpnTrigger" `
  -Action $Action -Trigger @($EveryMinute, (New-ScheduledTaskTrigger -AtStartup)) `
  -Settings $Settings `
  -Principal (New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest) `
  -Force
```

Перед первым запуском разрешите окно, иначе задача сразу отключит VPN:

```bash
sudo vpn-window 60
```

### Использование

```bash
sudo vpn-window 60    # разрешить на час
sudo vpn-window 120   # продлить: срок считается от текущего момента
sudo vpn-window -1    # включить навсегда (автоотключение выключено)
sudo vpn-window -2    # аварийный режим: запустить службу AnyDesk
sudo vpn-window 0     # выключить VPN; службу AnyDesk остановить и Disabled
```

- `-2` не трогает состояние VPN: запускает службу `AnyDesk`. Если она была
  `Disabled`, скрипт переводит её в `Manual` и запускает.
- `-1`, `0` и минуты останавливают службу `AnyDesk` и переводят её в
  `Disabled`; дальше VPN работает по флагу. Служба управляется по имени,
  путь установки не важен.
- Срок из `1..240` не продлевается сам; истечение разрешения разрывает
  активную RDP-сессию.
- Время на Ubuntu и Windows должно быть синхронизировано.
- Журнал Windows: `C:\ProgramData\VpnTrigger\watch.log`.

## Дашборд Traefik (опционально)

По умолчанию дашборд выключен. Чтобы включить его **только за BasicAuth**:

1. Сгенерируйте хэш пароля:
   ```bash
   docker run --rm httpd:2.4 htpasswd -nbB admin 'ваш-пароль'
   ```
2. В `traefik/traefik.yml` замените `dashboard: false` на `dashboard: true`
   (в секции `api`).
3. В `docker-compose.yml` добавьте сервису `traefik` метки (в `$` хэша удвойте:
   `$$` — иначе compose интерпретирует их как переменные):
   ```yaml
       labels:
         traefik.enable: "true"
         traefik.http.routers.api.rule: "Host(`traefik.ваш-домен`) && (PathPrefix(`/api`) || PathPrefix(`/dashboard`))"
         traefik.http.routers.api.service: "api@internal"
         traefik.http.routers.api.middlewares: "auth"
         traefik.http.middlewares.auth.basicauth.users: "admin:$$apr1$$...ваш-хэш..."
   ```
4. Примените: `docker compose up -d`. Дашборд: `https://traefik.ваш-домен/dashboard/`.

Никогда не включайте `api.insecure: true` на сервере с публичным IP.

## Обновление и откат

```bash
# Обновление в рамках линии v3.7 (образ закреплён по минорной версии):
docker compose pull && docker compose up -d

# Применить изменения traefik.yml:
docker compose up -d          # пересоздание контейнера, сертификаты сохраняются в volume

# Временный останов (сертификаты сохраняются):
docker compose down

# Полное удаление (ВНИМАНИЕ: сертификат и ключ аккаунта LE будут удалены):
docker compose down -v
docker network rm proxy
sudo ufw delete allow 80/tcp && sudo ufw delete allow 443/tcp
```

Переход на новую мажорную версию Traefik выполняйте осознанно, по
[миграционному гайду](https://doc.traefik.io/traefik\/migration/).

## Бэкапы сайтов

Проекты на этой машине (`duosave`, `PinSaver`, `memsave`, `soundsave`) снимают
инкрементальные бэкапы сами; `backup_all.ps1` только запускает их и уносит новые архивы на
шару. Скрипт ничего не знает о конкретных путях и проектах — всё задано в `.env` (образец
блока — в `.env.example`), поэтому новый проект добавляется одной строкой.

```ini
SITEHUB_BACKUP_DEST=\\10.77.77.11\backup
SITEHUB_BACKUP_PYTHON=C:\Python\python.exe

# <каталог на шаре>=<репозиторий> | <куда пишутся архивы> | <файл состояния> | <команда> [| --since]
SITEHUB_BACKUP_duosave=C:\0GitHub\duosave | data\backups\incremental | backup-state.json | docker compose exec duosave python -m duosave backup | --since
SITEHUB_BACKUP_soundsave=C:\0GitHub\soundsave | backup | state.json | soundsave backup | --since
```

- Имя переменной после `SITEHUB_BACKUP_` — это каталог на шаре.
- Строки обрабатываются в том порядке, в котором написаны.
- Пятое поле `--since` нужно только инструментам, чей первый инкрементальный бэкап требует
  дату отсчёта: скрипт подставит её из самого свежего архива — локального или уже лежащего
  на шаре, — так что первый архив не окажется всей библиотекой.
- Команда разбивается по пробелам, поэтому путь с пробелами внутри неё не поддерживается.

### Что делает прогон

1. Читает `.env`. Нет файла, нет `SITEHUB_BACKUP_DEST` или ни одной строки проекта — предупреждение
   и выход.
2. **Проверяет шару.** Недоступна — прогон заканчивается сразу: ни бэкапов, ни локальных архивов,
   которые некуда деть.
3. Ждёт Docker Desktop до двух минут (при входе по RDP он обычно ещё поднимается). Не дождался —
   предупреждает и идёт дальше, чтобы не страдали проекты без Docker.
4. Запускает команду бэкапа в каталоге проекта.
5. Копирует на шару только те `*.zip` и `*.json`, которых там ещё нет (`robocopy /XO`): одинаковые
   пропускаются. Нет нового — не копируется ничего.
6. **Только когда отработали все проекты**, пишет в лог
   `All new archives are on the share: it is safe to disconnect it now.` — с этого момента шару
   можно отключать: дальше идёт только локальная работа.
7. Затем по тем проектам, где что-то скопировалось, схлопывает локальные инкременты в один
   `merged-*.zip` (`squash_backups.py --delete`). Сквош намеренно идёт после всех заливок, чтобы
   не держать шару подключённой, пока он считает. Если копирование где-то сломалось — сквоша нет
   и строка выше не печатается: удаляется только то, что подтверждённо уехало на шару.

`merged-*` на шару не отправляется никогда: это та же информация, и второй раз гонять её по SMB
незачем. Шара сама складывает свою цепочку недельной задачей (см. ниже), поэтому восстановление
с любой стороны — это `full` + последний `merged-*` + инкременты после него. Лог — `backup_all.log`
рядом со скриптом, обрезается после 5 МБ; при недоступной шаре код выхода 0 и предупреждение в логе.

### Задача планировщика

`install_backup_task.ps1` регистрирует задачу `SiteHub backups` от текущего пользователя (иначе
нет ни сохранённых credentials к шаре, ни Docker Desktop) с двумя триггерами: вход в систему и
разблокировка сессии — то есть и новый вход по RDP, и переподключение к уже открытой сессии.
Запускать от администратора, скрипт сам запрашивает повышение.

### Сквош инкрементов

`squash_backups.py <каталог> [--delete] [--max-size-mb 5120]` собирает все инкременты каталога в
один архив: последняя версия каждого файла, свежая база, `deleted.txt` с учётом повторно
добавленных файлов, плюс `merge-manifest.json` со списком источников. Архив больше лимита (по
умолчанию 5 ГиБ) не растёт: он запечатывается, а следующий сквош начинает новый рядом. Источники
удаляются только с `--delete` и только после CRC-проверки результата.

На приёмной машине (той, что держит шару) это отдельная недельная задача:

```powershell
$script = 'C:\sitehub\squash_backups.py'
$run = 'duosave','pinsave','memsave','soundsave' | ForEach-Object {
    "& 'C:\Python\python.exe' '$script' '\\10.77.77.11\backup\$_' --delete"
}
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -Command `"$($run -join '; ')`""
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 3am
Register-ScheduledTask 'SiteHub squash' -Action $action -Trigger $trigger -Force
```

## Troubleshooting

| Симптом | Причина и решение |
|---|---|
| `install.sh` падает: «port 80/443 is already in use» | Порт занят другим процессом (имя показано). Освободите порт и запустите снова |
| В логах traefik: `unable to solve challenge` / сертификат не выпускается | Неверный `CF_DNS_API_TOKEN` или у токена нет прав `Zone — DNS — Edit` на вашу зону. Исправьте `.env`, затем `docker compose up -d` и повторите `install.sh` |
| `check.sh`: FAIL «acme.json is missing or empty» | Сертификат запрашивается при старте (bootstrap-роутер); проверьте `docker logs traefik` — типовая причина: неверный `CF_DNS_API_TOKEN` |
| Ошибка rate-limit от Let's Encrypt | Упрётесь в лимиты при экспериментах. Поставьте `LE_CA_SERVER` в staging-значение (см. комментарий в `.env.example`), `docker compose up -d`, устраните причину, верните production-значение |
| `check.sh`: WARN «wildcard DNS does not resolve» | Нет записи `A: * → IP` в Cloudflare, либо она ещё не распропагировалась, либо включён оранжевый proxy-режим: нужен DNS only для прямого режима, а при Cloudflare Access WARN ожидаем (см. «Доступ только для своих») |
| Сайт открывается без входа, хотя приложение Access создано | Запись не проксируется (серое облачко): трафик идёт мимо Cloudflare. Включите оранжевое облачко у записи `*` |
| Письмо с кодом One-time PIN не приходит | Адрес не добавлен в Allow-политику приложения (Cloudflare не отправляет письма «чужим» и не сообщает об этом) либо почтовый фильтр режет `noreply@notify.cloudflare.com` — добавьте его в allowlist |
| «This One-Time PIN has already been used» | Код одноразовый и живёт 10 минут; сканеры почты иногда «используют» его первыми. Нажмите **Request new code** |
| Сайт виден всем, хотя политика настроена | В политике Include → **Everyone** или только **Login Methods → One-time PIN** — Access пускает любого. Ограничьте правило списком **Emails** |
| Сайт открывается по `IP:443` напрямую, минуя Access | Закройте 80/443 диапазонами Cloudflare: `sudo ./scripts/install-access-guard.sh` (см. «Чтобы Access не обошли напрямую») |
| После установки защиты сайты недоступны снаружи | Запись `*` не проксируется через Cloudflare — трафик идёт напрямую, и правило его не пропускает. Включите оранжевое облачко; временно снять защиту: `sudo ./scripts/install-access-guard.sh remove` |
| Диапазоны Cloudflare не обновляются | `journalctl -u sitehub-cf-ips-refresh.service`: при ошибке загрузки наборы не меняются, старые диапазоны продолжают работать. Ручной запуск: `sudo systemctl start sitehub-cf-ips-refresh.service` |
| Правило пропало после `systemctl restart docker` | Возвращается автоматически (юнит привязан к `docker.service`); если нет — `sudo systemctl restart sitehub-cf-ips.service` |
| После включения защиты отвалился другой сервис (VPN и т.п.) | Правило ограничивает только опубликованные 80/443 входного контейнера. Проверьте счётчики сработавших правил: `sudo iptables -L DOCKER-USER -v -n`, и что публикует спорный порт: `sudo iptables -t nat -S DOCKER \| grep <порт>`. Если защита ставилась старой версией — просто повторите `sudo ./scripts/install-access-guard.sh`: устаревшее правило удаляется автоматически |
| Сайт отдаёт 401 «missing Cf-Access-Jwt-Assertion header» | Запрос дошёл до Traefik минуя Cloudflare Access. Локальная проверка с `https://localhost/` так и должна отвечать — токена в этом пути нет, это ожидаемо. Если это в браузере через домен: проверьте, что запись проксируется (`dig +short stub.ваш-домен` возвращает адреса Cloudflare, а не IP сервера) и что приложение Access покрывает этот поддомен (Bypass-политика токена не добавляет); публичному сайту метка `cf-access-verify@file` не нужна |
| Сайт открывается сразу, без страницы входа, хотя включена глобальная проверка | Скорее всего жива сессия Access (cookie `CF_Authorization`, срок — Session duration приложения). Откройте сайт в приватном окне — должна появиться страница входа; прервать сессии сразу: Zero Trust → **Team & Resources** → **Users** → **Revoke**. Признак, что защита работает: при заходе в `docker logs cf-access-verify` появляется `allow ... <email>` |
| Сайт отдаёт 403 «invalid Access JWT: ...» | Причина в тексте ответа и в `docker logs cf-access-verify`: `unexpected audience` — в `access/verifier/.env` AUD другого приложения; `unknown signing key` — не тот team domain; `token expired` — сессия истекла, обновите страницу |
| Все сайты отдают 500 после включения проверки Access-JWT | Контейнер `cf-access-verify` не запущен (проверка fail-closed): `docker ps -a`, `docker logs cf-access-verify`; перезапуск: `docker compose -f access/verifier/compose.yaml up -d` |
| `install-access-verify.sh` падает: «could not load the signing keys» | Неверный `TEAM_DOMAIN` в `access/verifier/.env` или сервер не может достучаться до `*.cloudflareaccess.com`; исправьте и повторите |
| Cloudflare отдаёт 522 (origin недоступен) | CF не может подключиться к 443 на сервере: проверьте `docker ps` (traefik healthy), что фильтр Cloudflare не пуст (`sudo ipset list cloudflare4`, счётчики `sudo iptables -L DOCKER-USER -v -n`), `sudo ufw status` и что запись поддомена проксируется и указывает на IP сервера |
| Сайт отдаёт 404 | Неизвестный Host: проверьте метку `Host(...)` и что контейнер подключён к сети `proxy` (`docker inspect <контейнер>`) |
| Сайт отдаёт 503 | Контейнер сайта не запущен или не отвечает на указанном в метке порту: `docker ps`, `docker logs <сайт>` |
| Два сайта конфликтуют | Дубль значения `Host(...)` в метках: найдите `docker inspect` обоих и исправьте; конфликт виден в `docker logs traefik` |
| После reboot что-то не поднялось | Не должно случаться: Docker включён на boot, traefik — `restart: unless-stopped`. Проверьте `./scripts/check.sh` и `docker ps -a` |
| Windows-машина offline или VPN отвалился | 503 только на её сайтах — это штатно, Ubuntu-сайты работают. Проверьте питание/сон Windows-машины и автоподключение VPN |
| Сайт на Windows недоступен из VPN | Порт опубликован на `127.0.0.1` — в compose сайта укажите `ports: "8080:80"` (все интерфейсы) |
| Сайт на Windows недоступен из VPN (порт опубликован) | Windows Firewall блокирует входящие: добавьте правило для порта с `-RemoteAddress 10.77.77.1` (см. раздел «Сайты за VPN (SoftEther)») |
| DHCP не выдал адрес VPN-адаптеру | Задайте статический адрес на SoftEther-адаптере: `10.77.77.21`, маска `255.255.255.0`, шлюз и DNS не указывать |
| Крупные файлы через VPN-сайт загружаются медленно или обрываются | MTU/фрагментация в туннеле: `tap_vpn` — 1400, MSS clamp включён; при проблемах уменьшите MTU адаптера на Windows |
| После `systemctl restart docker` VPN-сайты отдают 503 | Правила iptables потеряны: `sudo systemctl restart sitehub-vpn-net.service`; проверка — `sudo ./scripts/check-vpn.sh` |
| С сервера сайт на Windows открывается, а через поддомен — 502/504 | Traefik (контейнер) не может дойти до VPN-адреса, хотя хост может: у трафика из docker-сети другой путь. Проверьте правила для tap: `sudo iptables -S DOCKER-USER \| grep tap_vpn` (должны быть ACCEPT в обе стороны) и `sudo iptables -t nat -S POSTROUTING \| grep 10.77.77.0`; восстановить: `sudo systemctl restart sitehub-vpn-net.service`. Если из контейнера видно `Network unreachable`, хотя маршрут в контейнере есть — сбросьте кэш негативных маршрутов: `docker compose exec -T traefik ip route flush cache` (или пересоздайте traefik) |

## Приёмочный чек-лист

Проверьте после установки (соответствует критериям успеха проекта):

- [ ] Установка на сервере: `sudo ./scripts/install.sh` — traefik healthy, сертификат
      `*.<домен>` выпущен, `curl https://<домен>` отвечает по валидному TLS (404 допустим),
      HTTP редиректит на HTTPS.
- [ ] Идемпотентность: повторный `sudo ./scripts/install.sh` завершается кодом 0 без изменений.
- [ ] Сосуществование: уже работавшие на сервере контейнеры не затронуты; при занятом порте 80
      скрипт падает **до** внесения изменений.
- [ ] Сайт-заглушка: `https://stub.<домен>` открывается с валидным сертификатом ≤ ~1 минуты
      после деплоя, `http://` редиректит.
- [ ] Отказ бэкенда: `docker compose stop` у заглушки → 503; `start` → снова работает.
- [ ] Диагностика: `./scripts/check.sh` — все пункты OK, включая остаток срока сертификата.
- [ ] Перезагрузка: после `sudo reboot` HTTPS и маршрутизация восстанавливаются сами.
