# Maintenance

**English** | [Русский](maintenance.ru.md) | [← README](../README.md)

Run all commands on the server in the `sitehub` directory.

## Find a problem

```bash
sudo bash scripts/check.sh    # Traefik, ports, certificate, DNS, redirect
sudo docker logs traefik      # Traefik log
sudo docker logs <container>  # log of the site
```

`check.sh` changes nothing and gives a hint for each problem.

| Symptom | What to do |
| --- | --- |
| Certificate was not issued | Check the token in `.env`, then run `sudo docker compose up -d` |
| Domain does not open | Check the `*` record in Cloudflare and ports 80 and 443 in the firewall of the hosting provider |
| Site returns 404 | Check the domain in `Host(...)`, the `traefik.enable` label, and that the container runs |
| Site returns 502 or 504 | Check the site port and that the site is available from the Traefik container |
| `install.sh` reports that port 80 or 443 is in use | If Traefik uses it, run `sudo docker compose down` before the script. If not, stop the other program |

## Change the settings

After you change `.env`:

```bash
sudo docker compose up -d
```

After you change `traefik/traefik.yml`:

```bash
sudo docker compose restart traefik
```

Files in `traefik/dynamic/` do not need a restart.

## Update

```bash
git pull
sudo docker compose pull
sudo docker compose up -d --force-recreate
```

Certificates stay. Sites are not available for a few seconds.

## Enable the Traefik dashboard

The dashboard shows all routes. It is off by default.

> **Warning:** do not enable `api.insecure`. It opens the dashboard without a
> password.

1. Create a password hash:

   ```bash
   sudo docker run --rm httpd:2.4 htpasswd -nbB admin '<password>'
   ```

2. Create `traefik/dynamic/dashboard.yml`. Paste the full output of the command
   into `users`:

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

3. In `traefik/traefik.yml`, replace `dashboard: false` with
   `dashboard: true`.
4. Run `sudo docker compose restart traefik` and open
   `https://traefik.example.com/dashboard/`.

## Stop or remove SiteHub

Stop and keep the certificates:

```bash
sudo docker compose down
```

> **Warning:** the next commands delete the certificates and the Let's Encrypt
> account key.

First stop all sites in the `proxy` network, then remove SiteHub:

```bash
sudo docker compose down -v
sudo docker network rm proxy
sudo ufw delete allow 80/tcp
sudo ufw delete allow 443/tcp
```
