# Сайты за VPN (SoftEther)

Вариант для сайтов, которые работают на машине за NAT: машина подключается к
SoftEther-серверу на Ubuntu исходящим соединением, получает постоянный адрес в
VPN и становится обычным адресом для Traefik (`http://<vpn-ip>:<порт>`).
Сайты на Ubuntu продолжают работать как раньше — варианты не конфликтуют.

```
Windows (за NAT)                      Ubuntu (публичный IP)
┌───────────────────┐                ┌─────────────────────────────────────┐
│ SoftEther Client  │ ── TCP/8443 ─▶ │ softether: хаб REMOTE, local bridge │
│ 192.168.0.21       │ ◀── VPN (L2) ─ │ tap_vpn 192.168.0.1/24               │
│ Docker Desktop    │                │ traefik → vpn-sites.yml             │
│ site1 :8080       │ ◀───────────── │   http://192.168.0.21:8080           │
└───────────────────┘                └─────────────────────────────────────┘
```

Маршрут в Traefik — `traefik/dynamic/vpn-sites.yml`, общий контракт —
[«Сайт по IP»](../README.md#сайт-по-ip) в главном README.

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
   (`192.168.0.1/24`, MTU 1400) до старта Docker; `sitehub-vpn-net.service`
   добавляет правила iptables после старта Docker. Скрипты ставятся в
   `/usr/local/sbin/`, юниты — в `/etc/systemd/system/`.
4. **Firewall**: `ufw allow 8443/tcp` (только добавление).
5. **SoftEther**: хаб `REMOTE`, пользователь `site1` с адресом `192.168.0.21`,
   SecureNAT с DHCP (`192.168.0.100–200`), единственный TCP-слушатель `8443`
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
внутри `192.168.0.0/24`, вне DHCP-пула `192.168.0.100–200`, не `.1` и не `.254`:

```bash
sudo ./scripts/install-vpn.sh add-user site2 192.168.0.22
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
5. Проверьте, что SoftEther-адаптер получил адрес `192.168.0.21` (DHCP по note
   пользователя); шлюз и DNS клиенту не выдаются.

**Docker Desktop.** Сайты — обычные контейнеры, но порт должен публиковаться на
**все интерфейсы**, а не на `127.0.0.1`: Traefik подключается к адресу
`192.168.0.21`, а не к localhost Windows-машины. Готовый пример —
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

**Windows Firewall.** Разрешите входящие на порт сайта только с `192.168.0.1`
(адрес tap после MASQUERADE на Ubuntu) — в PowerShell от администратора:

```powershell
New-NetFirewallRule `
  -Name "SiteHub-VPN-Site1" `
  -DisplayName "SiteHub: site1 from VPN" `
  -Direction Inbound -Action Allow -Protocol TCP `
  -LocalPort 8080 `
  -RemoteAddress 192.168.0.1 `
  -Profile Any
```

**Автозапуск.** VPN-клиент поднимает стартовое подключение при загрузке Windows;
Docker Desktop запускается только после входа пользователя, поэтому включите
автологин. Альтернатива — Docker Engine в WSL2 (запускается как служба, без
Docker Desktop).

### Проверка

С Ubuntu — доступность сайта внутри VPN:

```bash
curl -sS http://192.168.0.21:8080/ -o /dev/null -w '%{http_code}\n'    # ожидание: 200
```

Из контейнера Traefik — это тот же путь, что у реального трафика (ловит
случай «с хоста видно, а Traefik — нет»: не поднят tap, нет правил или в
контейнере закэширован ICMP «сеть недоступна»):

```bash
docker compose exec -T traefik wget -qO- --timeout=5 http://192.168.0.21:8080/ >/dev/null \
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
sudo iptables -t nat -D POSTROUTING -s <подсеть proxy> -d 192.168.0.0/24 -o tap_vpn -j MASQUERADE
sudo iptables -t mangle -D FORWARD -p tcp --tcp-flags SYN,RST SYN -o tap_vpn -j TCPMSS --clamp-mss-to-pmtu
sudo iptables -t mangle -D FORWARD -p tcp --tcp-flags SYN,RST SYN -i tap_vpn -j TCPMSS --clamp-mss-to-pmtu
sudo ip link del tap_vpn
```

Удалите (или закомментируйте) записи VPN-сайтов в `traefik/dynamic/vpn-sites.yml`.
Ubuntu-сайты при откате не затрагиваются; файлы `softether/.env`, `softether/data/`,
`softether/logs/` можно удалить, если вариант больше не нужен.
