# Обслуживание

[English](maintenance.md) | **Русский** | [← README](../README.ru.md)

Выполняйте все команды на сервере в каталоге `sitehub`.

## Найдите проблему

```bash
sudo bash scripts/check.sh    # Traefik, порты, сертификат, DNS, редирект
sudo docker logs traefik      # журнал Traefik
sudo docker logs <контейнер>  # журнал сайта
```

`check.sh` ничего не меняет и даёт подсказку для каждой проблемы.

| Симптом | Что сделать |
| --- | --- |
| Сертификат не выпущен | Проверьте токен в `.env`, затем выполните `sudo docker compose up -d` |
| Домен не открывается | Проверьте запись `*` в Cloudflare и порты 80 и 443 в межсетевом экране хостинга |
| Сайт отвечает 404 | Проверьте домен в `Host(...)`, метку `traefik.enable` и то, что контейнер запущен |
| Сайт отвечает 502 или 504 | Проверьте порт сайта и доступность сайта из контейнера Traefik |
| `install.sh` сообщает, что порт 80 или 443 занят | Если порт занял Traefik, перед скриптом выполните `sudo docker compose down`. Если нет, остановите другую программу |

## Измените настройки

После изменения `.env`:

```bash
sudo docker compose up -d
```

После изменения `traefik/traefik.yml`:

```bash
sudo docker compose restart traefik
```

Файлы в `traefik/dynamic/` не требуют перезапуска.

## Обновите SiteHub

```bash
git pull
sudo docker compose pull
sudo docker compose up -d --force-recreate
```

Сертификаты сохраняются. Сайты недоступны несколько секунд.

## Включите панель Traefik

Панель показывает все маршруты. По умолчанию она выключена.

> **Внимание:** не включайте `api.insecure`. Этот параметр открывает панель без
> пароля.

1. Создайте хеш пароля:

   ```bash
   sudo docker run --rm httpd:2.4 htpasswd -nbB admin '<пароль>'
   ```

2. Создайте `traefik/dynamic/dashboard.yml`. Вставьте в `users` весь вывод
   команды:

   ```yaml
   http:
     routers:
       dashboard:
         rule: "Host(`traefik.example.com`)"
         service: api@internal
         middlewares: [dashboard-auth]
     middlewares:
       dashboard-auth:
         basicAuth:
           users:
             - 'admin:$2y$05$...'
   ```

3. В `traefik/traefik.yml` замените `dashboard: false` на `dashboard: true`.
4. Выполните `sudo docker compose restart traefik` и откройте
   `https://traefik.example.com/dashboard/`.

## Остановите или удалите SiteHub

Остановить и сохранить сертификаты:

```bash
sudo docker compose down
```

> **Внимание:** следующие команды удаляют сертификаты и ключ аккаунта
> Let's Encrypt.

Сначала остановите все сайты в сети `proxy`, затем удалите SiteHub:

```bash
sudo docker compose down -v
sudo docker network rm proxy
sudo ufw delete allow 80/tcp
sudo ufw delete allow 443/tcp
```
