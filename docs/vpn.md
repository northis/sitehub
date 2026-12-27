# Sites through SoftEther VPN

**English** | [Русский](vpn.ru.md) | [← README](../README.md)

Use this method if the site runs on a Windows machine behind NAT and the server
cannot connect to it. The machine connects to the server itself and gets a
fixed VPN address. If the server can already reach the machine by IP, you do
not need this VPN: see
[Site at an IP address](sites.md#2-site-at-an-ip-address).

```mermaid
flowchart LR
    user([Visitor]) -->|HTTPS| traefik
    subgraph server["Ubuntu server, 192.168.0.1 in the VPN"]
        traefik["Traefik"] --> vpn["SoftEther server<br/>hub REMOTE"]
    end
    subgraph windows["Windows behind NAT, 192.168.0.21 in the VPN"]
        client["SoftEther client"] --> site["Site :8080"]
    end
    client -.->|"connects to TCP 8443"| vpn
    vpn -->|"requests to the site"| client
```

> **Warning:** the VPN uses the `192.168.0.0/24` network. If the server or the
> Windows machine is already in a LAN with these addresses, the networks
> conflict. Change the addresses of the LAN first.

## 1. Install the VPN server

On the server with SiteHub, in the `sitehub` directory:

```bash
sudo bash scripts/install-vpn.sh
```

The script starts SoftEther, opens port 8443/tcp, and creates the user `site1`
with the address `192.168.0.21`. At the end it shows the connection settings.
Save the password. It is also in `softether/.env` as `VPN_USER_PASSWORD`.

If your hosting provider has its own firewall, open TCP port 8443 there too.

## 2. Connect Windows

1. Copy `softether/data/server.cer` from the server to Windows.
2. Install **SoftEther VPN Client** and create a connection:

   | Field | Value |
   | --- | --- |
   | Host Name | public IP address of the server |
   | Port Number | `8443` |
   | Virtual Hub Name | `REMOTE` |
   | User Name | `site1` |
   | Password | password from step 1 |

3. Enable **Always Verify Server Certificate**. Click **Specify Individual
   Cert** and select `server.cer`. This protects you from a false server.
4. In **Advanced Settings**, enable **Disable UDP Acceleration**.
5. Connect. The VPN adapter must get the address `192.168.0.21`.
6. In the menu of the connection, select **Set as Startup Connection**.

## 3. Start the site on Windows

For a test, use the example from this repository. It needs Docker Desktop:

```powershell
cd examples\vpn-site-windows
docker compose up -d
```

Your own site must listen on all interfaces, not only on `127.0.0.1`. In
Docker, use `"8080:80"`, not `"127.0.0.1:8080:80"`.

Allow connections to the site from the server only. Run in PowerShell as
administrator:

```powershell
New-NetFirewallRule -Name "SiteHub-VPN-Site1" `
  -DisplayName "SiteHub: site1 from VPN" `
  -Direction Inbound -Action Allow -Protocol TCP `
  -LocalPort 8080 -RemoteAddress 192.168.0.1 -Profile Any
```

Docker Desktop starts only after a user signs in. For sites to work after a
restart, enable automatic sign-in or use Docker Engine in WSL2.

## 4. Add the route

On the server, create `traefik/dynamic/vpn-sites.yml`:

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

Traefik applies the file without a restart. Check the result:

```bash
sudo bash scripts/check-vpn.sh
```

The script checks the full path to each site in `vpn-sites.yml` and gives a
hint for each problem. If there is no `FAIL`, open
`https://site1.example.com`.

## Add more sites

**On the same machine:** use a different port. Add a firewall rule for this
port, and a router and a service to `vpn-sites.yml`.

**On another machine:** create a separate VPN user with its own address:

```bash
sudo bash scripts/install-vpn.sh add-user site2 192.168.0.22
```

The address must not be `.1`, `.254`, or in the range `.100`–`.200`. The
password is the same `VPN_USER_PASSWORD`.

> **Known issue:** the address check in the script accepts only `10.77.77.x`,
> so it currently rejects this command.

## Diagnostics

```bash
sudo bash scripts/check-vpn.sh   # all checks
sudo docker logs softether       # VPN server and client connections
sudo docker logs traefik         # errors in vpn-sites.yml
```

To see connected clients, use `VPN_HUB_PASSWORD` from `softether/.env`:

```bash
sudo docker exec softether vpncmd localhost:8443 /SERVER /HUB:REMOTE \
  /PASSWORD:'<hub password>' /CMD:SessionList
```

For issued addresses, replace `SessionList` with `DhcpTable`.

If the installation stopped halfway, remove the container and run the script
again. The settings stay in `softether/data`:

```bash
sudo docker compose -f softether/compose.yaml down
sudo bash scripts/install-vpn.sh
```

## Remove the VPN

```bash
sudo docker compose -f softether/compose.yaml down
sudo systemctl disable --now sitehub-vpn-net.service sitehub-vpn-tap.service
sudo rm /etc/systemd/system/sitehub-vpn-{tap,net}.service
sudo rm /usr/local/sbin/sitehub-vpn-{tap,net}
sudo systemctl daemon-reload
sudo ufw delete allow 8443/tcp
```

Then delete `traefik/dynamic/vpn-sites.yml`. If you will not use the VPN again,
also delete `softether/.env`, `softether/data`, and `softether/logs`. Other
sites continue to work.
