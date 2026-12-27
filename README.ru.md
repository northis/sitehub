# SiteHub

[English](README.md) | **Русский**

SiteHub публикует ваши сайты на одном домене по HTTPS с сервера Ubuntu.
Внутри работает [Traefik](https://traefik.io/) v3. Он получает сертификат
Let's Encrypt для всех поддоменов и сам его продлевает. Новые сайты
добавляются без перезапуска SiteHub.

```mermaid
flowchart LR
    user([Посетитель]) -->|"HTTPS :443"| traefik
    subgraph server["Сервер Ubuntu"]
        traefik["SiteHub (Traefik)<br/>сертификат *.example.com"]
        local["Сайт в контейнере"]
        vpn["VPN-сервер SoftEther"]
        traefik -->|"1. сеть Docker"| local
        traefik -->|"3. встроенный VPN"| vpn
    end
    traefik -->|"2. локальная сеть или свой VPN"| lan["Сайт на другой машине"]
    vpn --> remote["Сайт на машине за NAT"]
```

## Быстрый старт

Результат — тестовый сайт на `https://stub.example.com`. Во всех командах
замените `example.com` на свой домен.

**Что нужно:**

- сервер с Ubuntu 24.04, публичным IP и свободными портами 80 и 443;
- домен, который использует DNS Cloudflare.

### 1. Создайте DNS-запись

В Cloudflare откройте свой домен, затем **DNS → Records → Add record**:

| Type | Name | Content | Proxy status |
| --- | --- | --- | --- |
| A | `*` | публичный IP сервера | DNS only (серое облако) |

Этой записи достаточно для всех будущих сайтов.

### 2. Создайте API-токен

С помощью токена SiteHub получает сертификат.

1. Откройте https://dash.cloudflare.com/profile/api-tokens и нажмите
   **Create Token**.
2. Выберите шаблон **Edit zone DNS**.
3. В **Zone Resources** выберите только свой домен.
4. Создайте токен и скопируйте его.

### 3. Установите SiteHub

> **Внимание:** скрипт включает межсетевой экран `ufw` и открывает только
> порты 22, 80 и 443. Если SSH работает на другом порту, сначала выполните
> `sudo ufw allow <порт>/tcp`. Иначе вы потеряете доступ к серверу.

Выполните на сервере:

```bash
sudo apt update && sudo apt install -y git jq dnsutils
git clone https://github.com/northis/sitehub
cd sitehub
sudo bash scripts/install.sh
```

Скрипт спросит домен, email для Let's Encrypt и токен. Затем он при
необходимости установит Docker, запустит Traefik и дождётся сертификата.

Если у хостинга есть свой межсетевой экран, откройте TCP-порты 80 и 443 и в
нём.

### 4. Запустите тестовый сайт

```bash
cd examples/stub-site
sudo DOMAIN=example.com docker compose up -d
```

Откройте `https://stub.example.com`. Страница должна открыться без
предупреждения о сертификате. Если этого не произошло, выполните
`sudo bash scripts/check.sh` в каталоге `sitehub`: для каждой проблемы есть
подсказка.

Чтобы удалить тестовый сайт, выполните в том же каталоге
`sudo DOMAIN=example.com docker compose down`.

### 5. Добавьте свой сайт

Выберите способ по тому, где работает сайт. Для разных сайтов можно
одновременно использовать разные способы.

| Где работает сайт | Способ |
| --- | --- |
| В контейнере на этом же сервере | [1. Сеть Docker](docs/sites.ru.md#1-контейнер-на-этом-же-сервере): добавьте метки контейнеру сайта |
| На машине, доступной серверу по IP: в локальной сети или через ваш VPN | [2. IP-адрес](docs/sites.ru.md#2-сайт-по-ip-адресу): добавьте файл маршрута |
| На машине за NAT, до которой сервер не достаёт | [3. Встроенный VPN SoftEther](docs/vpn.ru.md): SiteHub установит VPN-сервер, вы подключите к нему машину |

Если не уверены, начните со способа 1.

## Документация

- [Добавление сайта](docs/sites.ru.md): контейнер или IP-адрес
- [Сайты через VPN SoftEther](docs/vpn.ru.md): машина за NAT
- [Закрытые сайты](docs/access.ru.md): вход через Cloudflare Access
- [Обслуживание](docs/maintenance.ru.md): диагностика, обновление, панель,
  удаление
- [Бэкапы сайтов](docs/backups.ru.md): скрипты для Windows

## Лицензия

См. [LICENSE](LICENSE).
