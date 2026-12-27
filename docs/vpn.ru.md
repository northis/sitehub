# Сайты через VPN SoftEther

[English](vpn.md) | **Русский** | [← README](../README.ru.md)

Этот способ подходит, если сайт работает на Windows-машине за NAT и сервер не
может к ней подключиться. Машина сама подключается к серверу и получает
постоянный адрес в VPN. Если сервер уже видит машину по IP, этот VPN не нужен:
см. [Сайт по IP-адресу](sites.ru.md#2-сайт-по-ip-адресу).

```mermaid
flowchart LR
    user([Посетитель]) -->|HTTPS| traefik
    subgraph server["Сервер Ubuntu, в VPN 192.168.0.1"]
        traefik["Traefik"] --> vpn["Сервер SoftEther<br/>хаб REMOTE"]
    end
    subgraph windows["Windows за NAT, в VPN 192.168.0.21"]
        client["Клиент SoftEther"] --> site["Сайт :8080"]
    end
    client -.->|"подключается к TCP 8443"| vpn
    vpn -->|"запросы к сайту"| client
```

> **Внимание:** VPN использует сеть `192.168.0.0/24`. Если сервер или
> Windows-машина уже находится в локальной сети с такими адресами, сети
> конфликтуют. Сначала смените адреса локальной сети.

## 1. Установите VPN-сервер

На сервере с SiteHub, в каталоге `sitehub`:

```bash
sudo bash scripts/install-vpn.sh
```

Скрипт запускает SoftEther, открывает порт 8443/tcp и создаёт пользователя
`site1` с адресом `192.168.0.21`. В конце он показывает параметры подключения.
Сохраните пароль. Он также записан в `softether/.env` как `VPN_USER_PASSWORD`.

Если у хостинга есть свой межсетевой экран, откройте TCP-порт 8443 и в нём.

## 2. Подключите Windows

1. Скопируйте `softether/data/server.cer` с сервера на Windows.
2. Установите **SoftEther VPN Client** и создайте подключение:

   | Поле | Значение |
   | --- | --- |
   | Host Name | публичный IP сервера |
   | Port Number | `8443` |
   | Virtual Hub Name | `REMOTE` |
   | User Name | `site1` |
   | Password | пароль из шага 1 |

3. Включите **Always Verify Server Certificate**. Нажмите **Specify Individual
   Cert** и выберите `server.cer`. Это защищает от подмены сервера.
4. В **Advanced Settings** включите **Disable UDP Acceleration**.
5. Подключитесь. VPN-адаптер должен получить адрес `192.168.0.21`.
6. В меню подключения выберите **Set as Startup Connection**.

## 3. Запустите сайт на Windows

Для проверки используйте пример из этого репозитория. Нужен Docker Desktop:

```powershell
cd examples\vpn-site-windows
docker compose up -d
```

Ваш сайт должен слушать все интерфейсы, а не только `127.0.0.1`. В Docker
укажите `"8080:80"`, а не `"127.0.0.1:8080:80"`.

Разрешите подключения к сайту только с сервера. Выполните в PowerShell от
имени администратора:

```powershell
New-NetFirewallRule -Name "SiteHub-VPN-Site1" `
  -DisplayName "SiteHub: site1 from VPN" `
  -Direction Inbound -Action Allow -Protocol TCP `
  -LocalPort 8080 -RemoteAddress 192.168.0.1 -Profile Any
```

Docker Desktop запускается только после входа пользователя. Чтобы сайты
работали после перезагрузки, включите автоматический вход или используйте
Docker Engine в WSL2.

## 4. Добавьте маршрут

На сервере создайте `traefik/dynamic/vpn-sites.yml`:

```yaml
http:
  routers:
    site1:
      rule: "Host(`site1.example.com`)"
      service: site1
  services:
    site1:
      loadBalancer:
        servers:
          - url: "http://192.168.0.21:8080"
```

Traefik применит файл без перезапуска. Проверьте результат:

```bash
sudo bash scripts/check-vpn.sh
```

Скрипт проверяет весь путь до каждого сайта из `vpn-sites.yml` и даёт
подсказку для каждой проблемы. Если строк `FAIL` нет, откройте
`https://site1.example.com`.

## Добавьте другие сайты

**На той же машине:** используйте другой порт. Добавьте для него правило
межсетевого экрана, а в `vpn-sites.yml` — роутер и сервис.

**На другой машине:** создайте отдельного VPN-пользователя со своим адресом:

```bash
sudo bash scripts/install-vpn.sh add-user site2 192.168.0.22
```

Нельзя использовать адреса `.1`, `.254` и диапазон `.100`–`.200`. Пароль тот
же: `VPN_USER_PASSWORD`.

> **Известная проблема:** проверка адреса в скрипте принимает только
> `10.77.77.x`, поэтому сейчас он отклоняет эту команду.

## Диагностика

```bash
sudo bash scripts/check-vpn.sh   # все проверки
sudo docker logs softether       # VPN-сервер и подключения клиентов
sudo docker logs traefik         # ошибки в vpn-sites.yml
```

Чтобы увидеть подключённых клиентов, возьмите `VPN_HUB_PASSWORD` из
`softether/.env`:

```bash
sudo docker exec softether vpncmd localhost:8443 /SERVER /HUB:REMOTE \
  /PASSWORD:'<пароль хаба>' /CMD:SessionList
```

Чтобы увидеть выданные адреса, замените `SessionList` на `DhcpTable`.

Если установка прервалась, удалите контейнер и запустите скрипт снова.
Настройки сохраняются в `softether/data`:

```bash
sudo docker compose -f softether/compose.yaml down
sudo bash scripts/install-vpn.sh
```

## Удалите VPN

```bash
sudo docker compose -f softether/compose.yaml down
sudo systemctl disable --now sitehub-vpn-net.service sitehub-vpn-tap.service
sudo rm /etc/systemd/system/sitehub-vpn-{tap,net}.service
sudo rm /usr/local/sbin/sitehub-vpn-{tap,net}
sudo systemctl daemon-reload
sudo ufw delete allow 8443/tcp
```

Затем удалите `traefik/dynamic/vpn-sites.yml`. Если VPN больше не понадобится,
удалите также `softether/.env`, `softether/data` и `softether/logs`. Остальные
сайты продолжат работать.
