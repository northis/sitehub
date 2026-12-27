# Add a site

**English** | [Русский](sites.ru.md) | [← README](../README.md)

First install SiteHub: [Quick start](../README.md#quick-start). In the
examples, replace `example.com` with your domain and `site1` with the name of
your site.

| Where the site runs | Method |
| --- | --- |
| In a container on the same server | [1. Container](#1-container-on-the-same-server) |
| On a machine that the server can reach by IP | [2. IP address](#2-site-at-an-ip-address) |
| On a machine behind NAT that the server cannot reach | [3. SoftEther VPN](vpn.md) |

These rules apply to all methods:

- Each site has its own subdomain, and no two sites use the same one.
- The certificate covers one level: `site1.example.com` works,
  `a.b.example.com` does not.
- The site itself uses plain HTTP. SiteHub adds HTTPS and redirects HTTP to
  HTTPS.

## 1. Container on the same server

Connect the container to the `proxy` network and add three labels:

```yaml
services:
  site1:
    image: nginx:alpine        # your image
    restart: unless-stopped
    networks:
      - proxy
    labels:
      traefik.enable: "true"
      traefik.http.routers.site1.rule: "Host(`site1.example.com`)"
      traefik.http.services.site1.loadbalancer.server.port: "80"

networks:
  proxy:
    external: true
```

- In `server.port`, set the port that the application uses **inside** the
  container.
- Do not add `ports`: visitors must come only through SiteHub.
- If the container is also in other networks, add the label
  `traefik.docker.network: "proxy"`.

Start the site, then open `https://site1.example.com`:

```bash
sudo docker compose up -d
```

## 2. Site at an IP address

Use this method if the server can open the site by IP address. The site can be
in the same LAN or behind a VPN that you configured yourself, for example
WireGuard. The VPN must be connected on the server.

1. On the site machine, allow connections from the server to the site port. The
   site must listen on the network address, not only on `127.0.0.1`.
2. On the server, create `traefik/dynamic/site1.yml` in the `sitehub`
   directory. Set the address and port of the site:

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
             - url: "http://192.168.1.50:8080"
   ```

   Traefik applies the file without a restart. Git ignores it.
3. Check that the site is available **from the Traefik container**, because
   visitors use this path:

   ```bash
   sudo docker compose exec traefik wget -qO- --timeout=5 http://192.168.1.50:8080/
   ```

4. Open `https://site1.example.com`.

If step 3 fails, run `curl http://192.168.1.50:8080/` on the server:

- `curl` also fails: check the network, the VPN, and the firewall of the site
  machine.
- `curl` works: the VPN or firewall blocks traffic from Docker networks.

## Next step

By default, everyone can open the site. To let in only selected people, see
[Private sites](access.md).
