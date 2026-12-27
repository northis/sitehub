# SiteHub

**English** | [Русский](README.ru.md)

SiteHub publishes your sites on one domain over HTTPS from an Ubuntu server.
It runs [Traefik](https://traefik.io/) v3, which gets a Let's Encrypt
certificate for all subdomains and renews it automatically. You add a site
without a restart of SiteHub.

```mermaid
flowchart LR
    user([Visitor]) -->|"HTTPS :443"| traefik
    subgraph server["Ubuntu server"]
        traefik["SiteHub (Traefik)<br/>certificate *.example.com"]
        local["Site in a container"]
        vpn["SoftEther VPN server"]
        traefik -->|"1. Docker network"| local
        traefik -->|"3. built-in VPN"| vpn
    end
    traefik -->|"2. LAN or your own VPN"| lan["Site on another machine"]
    vpn --> remote["Site on a machine behind NAT"]
```

## Quick start

The result is a test site at `https://stub.example.com`. In all commands,
replace `example.com` with your domain.

**You need:**

- a server with Ubuntu 24.04, a public IP address, and free ports 80 and 443
- a domain that uses Cloudflare DNS

### 1. Create the DNS record

In Cloudflare, open your domain, then **DNS → Records → Add record**:

| Type | Name | Content | Proxy status |
| --- | --- | --- | --- |
| A | `*` | public IP address of the server | DNS only (grey cloud) |

This one record is sufficient for all future sites.

### 2. Create the API token

SiteHub uses the token to get the certificate.

1. Open https://dash.cloudflare.com/profile/api-tokens and click
   **Create Token**.
2. Select the **Edit zone DNS** template.
3. In **Zone Resources**, select only your domain.
4. Create the token and copy it.

### 3. Install SiteHub

> **Warning:** the script enables the `ufw` firewall and opens only ports 22,
> 80, and 443. If your SSH uses a different port, first run
> `sudo ufw allow <port>/tcp`, or you will lose access to the server.

Run on the server:

```bash
sudo apt update && sudo apt install -y git jq dnsutils
git clone https://github.com/northis/sitehub
cd sitehub
sudo bash scripts/install.sh
```

The script asks for the domain, your email for Let's Encrypt, and the token.
Then it installs Docker if necessary, starts Traefik, and waits for the
certificate.

If your hosting provider has its own firewall, open TCP ports 80 and 443 there
too.

### 4. Start the test site

```bash
cd examples/stub-site
sudo DOMAIN=example.com docker compose up -d
```

Open `https://stub.example.com`. The page must open without a certificate
warning. If it does not, run `sudo bash scripts/check.sh` from the `sitehub`
directory: each problem has a hint.

To remove the test site, run `sudo DOMAIN=example.com docker compose down` in
the same directory.

### 5. Add your site

Choose where the site runs. You can use different methods for different sites
at the same time.

| Where the site runs | Method |
| --- | --- |
| In a container on the same server | [1. Docker network](docs/sites.md#1-container-on-the-same-server): add labels to the site container |
| On a machine that the server can reach by IP: in the LAN or through your own VPN | [2. IP address](docs/sites.md#2-site-at-an-ip-address): add a route file |
| On a machine behind NAT that the server cannot reach | [3. Built-in SoftEther VPN](docs/vpn.md): SiteHub installs the VPN server, you connect the machine to it |

If you are not sure, start with method 1.

## Documentation

- [Add a site](docs/sites.md): container or IP address
- [Sites through SoftEther VPN](docs/vpn.md): a machine behind NAT
- [Private sites](docs/access.md): sign-in through Cloudflare Access
- [Maintenance](docs/maintenance.md): diagnostics, update, dashboard, removal
- [Site backups](docs/backups.md): scripts for Windows

## License

See [LICENSE](LICENSE).
