# Закрытые сайты (Cloudflare Access)

[English](access.md) | **Русский** | [← README](../README.ru.md)

Cloudflare Access показывает страницу входа перед вашими сайтами. Посетитель
вводит email и получает одноразовый код. Войти могут только адреса из вашего
списка. Сами сайты менять не нужно.

```mermaid
flowchart LR
    user([Посетитель]) --> access{"Cloudflare Access:<br/>адрес в списке?"}
    access -->|да| traefik["SiteHub"] --> site["Сайт"]
    access -->|нет| stop["Страница входа"]
```

Есть три уровня защиты:

1. [Вход](#1-включите-вход) — базовый уровень.
2. [Фильтр по IP](#2-закройте-прямой-доступ-к-серверу) блокирует запросы в
   обход Cloudflare. Рекомендуем включить.
3. [Проверка токена](#3-проверяйте-токен-access) блокирует запросы из сети
   Cloudflare без входа. Необязательный уровень.

## 1. Включите вход

1. **Включите проксирование.** В DNS Cloudflare переключите запись `*` в
   **Proxied** (оранжевое облако). Без этого Access не работает.
2. **Задайте режим шифрования.** В **SSL/TLS → Overview** выберите
   **Full (strict)**.
3. **Откройте Zero Trust** в панели Cloudflare. Задайте имя команды и выберите
   план. План Free допускает до 50 пользователей.
4. **Добавьте способ входа.** В **Integrations → Identity providers** добавьте
   **One-time PIN**.
5. **Создайте приложение.** В **Access controls → Applications** создайте
   приложение типа **Self-hosted and private**:

   | Поле | Значение |
   | --- | --- |
   | Public hostname | поддомен `*` для всех сайтов или `site1` для одного |
   | Policy | Action **Allow**, Include → **Emails** → разрешённые адреса |
   | Login methods | **One-time PIN** |
   | Session duration | например, `24 hours` |

> **Внимание:** не используйте в политике Allow правило **Everyone** или только
> **Login Methods**. Иначе войдёт любой человек с email.

Откройте сайт в приватном окне. Должна появиться страница входа Cloudflare.
После ввода кода откроется сайт. Если письмо не пришло, поищите
`noreply@notify.cloudflare.com` в спаме.

После этого `check.sh` показывает `WARN` по DNS. Это нормально: запись
указывает на Cloudflare.

### Управляйте доступом

- **Добавить человека:** добавьте адрес в политику Allow.
- **Убрать человека:** удалите адрес из политики. Чтобы сразу завершить
  открытую сессию, используйте **Team & Resources → Users → Revoke**.

### Оставьте один сайт открытым

Создайте для его поддомена отдельное приложение с политикой **Bypass →
Everyone**. Затем проверьте сайт в приватном окне. Другой вариант — создать
приложения только для закрытых поддоменов, без `*`.

### Закройте новые сайты по умолчанию

Если приложения покрывают не все поддомены, включите **Access controls →
Access settings → Block traffic to all domains in this account**. Настройка
действует на **все домены** аккаунта Cloudflare.

## 2. Закройте прямой доступ к серверу

Тот, кто знает IP сервера, может обойти Cloudflare. Этот скрипт разрешает
порты 80 и 443 только с адресов Cloudflare. Запустите его после включения
проксирования записи `*`:

```bash
sudo bash scripts/install-access-guard.sh
```

Скрипт обновляет список адресов раз в неделю. SSH, VPN и другие порты не
меняются. `ufw` не заменяет этот фильтр: он не фильтрует порты контейнеров
Docker.

Проверяйте **с другого компьютера**, а не с сервера:

```bash
bash access/check-direct-access.sh site1.example.com <IP сервера>
```

Шаг 1 должен показать `OK`. Шаг 2 должен показать код 200 или 302 со страницей
входа.

Чтобы снять фильтр, используйте только эту команду. Если просто остановить
службу, фильтр включится снова:

```bash
sudo bash scripts/install-access-guard.sh remove
```

## 3. Проверяйте токен Access

Фильтр уровня 2 пропускает все запросы из сети Cloudflare, например от Worker
в вашей зоне. Проверка токена пропускает только запросы, прошедшие Access.

1. В Zero Trust откройте **Access controls → Applications → Configure →
   Additional settings** и скопируйте **Application Audience (AUD) Tag**.
2. Запустите скрипт. Введите адрес команды
   (`https://<команда>.cloudflareaccess.com`) и AUD:

   ```bash
   sudo bash scripts/install-access-verify.sh
   ```

3. Включите проверку для каждого закрытого сайта.

   Для контейнера добавьте метку:

   ```yaml
   traefik.http.routers.site1.middlewares: "cf-access-verify@file"
   ```

   Для сайта по IP-адресу или через VPN добавьте строку в роутер в
   `traefik/dynamic/`:

   ```yaml
   middlewares: [cf-access-verify@file]
   ```

Чтобы включить проверку сразу для всех сайтов, запустите скрипт с флагом
`--global`. Открытые сайты с **Bypass** тогда отвечают 401.

Сайт может доверять заголовку `Cf-Access-Authenticated-User-Email`: SiteHub
записывает в него email из проверенного токена. Отказы и их причины показывает
`sudo docker logs cf-access-verify`.

Чтобы убрать проверку, сначала удалите у сайтов метки и строки `middlewares`.
Иначе сайты будут отвечать ошибкой. Затем выполните:

```bash
sudo bash scripts/install-access-verify.sh remove
```

## Приложения и скрипты

Программа без браузера не может использовать страницу входа. Выдайте ей
сервисный токен:

1. В **Access controls → Service auth** создайте service token.
2. В приложении добавьте политику с действием **Service Auth** и выберите этот
   токен.
3. Передавайте с каждым запросом два заголовка:

   ```bash
   curl https://site1.example.com/ \
     -H "CF-Access-Client-Id: <id>" \
     -H "CF-Access-Client-Secret: <secret>"
   ```

Храните токен в секрете. Он даёт доступ без кода из письма.

### Возврат из браузера в приложение

Шаблон `app-callback` после входа перенаправляет с `/__app/callback` на
URI-схему нативного приложения. Для него нужна проверка токена из уровня 3.

> **Ограничение:** шаблон открывает приложение, но не передаёт ему токен
> `CF_Authorization`. Для запросов к сайту приложению нужен сервисный токен.

1. Скопируйте шаблоны. Первый файл нужен один раз, второй — для каждого сайта:

   ```bash
   cp traefik/dynamic-templates/app-callback-auth.yml traefik/dynamic/
   cp traefik/dynamic-templates/app-callback.yml traefik/dynamic/app-callback-site1.yml
   ```

2. В `app-callback-site1.yml` укажите свой домен в `Host(...)` и свою схему
   вместо `app1://callback`. Для каждого сайта задайте свои имена вместо
   `site1-app-callback` и `sitehub-app-callback-redirect-site1`.
3. Откройте
   `https://site1.example.com/__app/callback?redirect=app1://callback` со своей
   схемой.
