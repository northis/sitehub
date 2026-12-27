# Private sites (Cloudflare Access)

**English** | [Русский](access.ru.md) | [← README](../README.md)

Cloudflare Access shows a sign-in page before your sites. A visitor enters an
email address and gets a one-time code. Only addresses from your list can
enter. You do not change the sites.

```mermaid
flowchart LR
    user([Visitor]) --> access{"Cloudflare Access:<br/>address in the list?"}
    access -->|yes| traefik["SiteHub"] --> site["Site"]
    access -->|no| stop["Sign-in page"]
```

Protection has three levels:

1. [Sign-in](#1-enable-sign-in) is the base level.
2. [IP address filter](#2-block-direct-access-to-the-server) blocks requests
   that go around Cloudflare. We recommend it.
3. [Token check](#3-check-the-access-token) blocks requests from the Cloudflare
   network without sign-in. It is optional.

## 1. Enable sign-in

1. **Turn on the proxy.** In Cloudflare DNS, change the `*` record to
   **Proxied** (orange cloud). Access does not work without it.
2. **Set the encryption mode.** In **SSL/TLS → Overview**, select
   **Full (strict)**.
3. **Open Zero Trust** in the Cloudflare dashboard. Set a team name and select
   a plan. The Free plan permits up to 50 users.
4. **Add the sign-in method.** In **Integrations → Identity providers**, add
   **One-time PIN**.
5. **Create the application.** In **Access controls → Applications**, create an
   application of the **Self-hosted and private** type:

   | Field | Value |
   | --- | --- |
   | Public hostname | subdomain `*` for all sites, or `site1` for one site |
   | Policy | Action **Allow**, Include → **Emails** → permitted addresses |
   | Login methods | **One-time PIN** |
   | Session duration | for example, `24 hours` |

> **Warning:** do not use **Everyone** or only **Login Methods** in the Allow
> policy. Then anyone with an email address can enter.

Open the site in a private window. You must see the Cloudflare sign-in page.
After you enter the code, the site opens. If the email does not come, look for
`noreply@notify.cloudflare.com` in spam.

From now on, `check.sh` shows `WARN` for DNS. This is normal: the record points
to Cloudflare.

### Manage people

- **Add a person:** add the address to the Allow policy.
- **Remove a person:** delete the address from the policy. To end the open
  session immediately, use **Team & Resources → Users → Revoke**.

### Leave one site public

Create a separate application for its subdomain with the policy **Bypass →
Everyone**. Then check it in a private window. An alternative is to create
applications only for private subdomains, without `*`.

### Block new sites by default

If applications do not cover all subdomains, enable **Access controls → Access
settings → Block traffic to all domains in this account**. This setting applies
to **all domains** in the Cloudflare account.

## 2. Block direct access to the server

A person who knows the IP address of the server can go around Cloudflare. This
script permits ports 80 and 443 only from Cloudflare addresses. Run it after
you turn on the proxy for the `*` record:

```bash
sudo bash scripts/install-access-guard.sh
```

The script updates the address list weekly. SSH, the VPN, and other ports do
not change. `ufw` cannot replace this filter, because it does not filter ports
of Docker containers.

Check from **another computer**, not from the server:

```bash
bash access/check-direct-access.sh site1.example.com <server IP>
```

Step 1 must show `OK`. Step 2 must show code 200, or 302 with the sign-in page.

To remove the filter, use only this command. The filter starts again if you
only stop the service:

```bash
sudo bash scripts/install-access-guard.sh remove
```

## 3. Check the Access token

The filter from level 2 permits all requests from the Cloudflare network, for
example from a Worker in your zone. The token check permits only requests that
passed Access.

1. In Zero Trust, open **Access controls → Applications → Configure →
   Additional settings** and copy the **Application Audience (AUD) Tag**.
2. Run the script and enter the team address
   (`https://<team>.cloudflareaccess.com`) and the AUD:

   ```bash
   sudo bash scripts/install-access-verify.sh
   ```

3. Enable the check for each private site.

   For a container, add a label:

   ```yaml
   traefik.http.routers.site1.middlewares: "cf-access-verify@file"
   ```

   For a site at an IP address or through the VPN, add a line to the router in
   `traefik/dynamic/`:

   ```yaml
   middlewares: [cf-access-verify@file]
   ```

To enable the check for all sites at once, run the script with `--global`.
Public sites with **Bypass** then return 401.

The site can trust the `Cf-Access-Authenticated-User-Email` header: SiteHub
writes the email from the checked token to it. For refusals and their reasons,
see `sudo docker logs cf-access-verify`.

To remove the check, first delete the labels and `middlewares` lines from the
sites, or they return an error. Then run:

```bash
sudo bash scripts/install-access-verify.sh remove
```

## Applications and scripts

A program without a browser cannot use the sign-in page. Give it a service
token:

1. In **Access controls → Service auth**, create a service token.
2. In the application, add a policy with the action **Service Auth** and select
   this token.
3. Send two headers with each request:

   ```bash
   curl https://site1.example.com/ \
     -H "CF-Access-Client-Id: <id>" \
     -H "CF-Access-Client-Secret: <secret>"
   ```

Keep the token secret. It gives access without an email code.

### Return from the browser to an application

The `app-callback` template redirects from `/__app/callback` to the URI scheme
of a native application after sign-in. It needs the token check from level 3.

> **Limit:** the template opens the application, but does not pass the
> `CF_Authorization` token to it. For requests to the site, the application
> needs a service token.

1. Copy the templates. You need the first file once, and the second file for
   each site:

   ```bash
   cp traefik/dynamic-templates/app-callback-auth.yml traefik/dynamic/
   cp traefik/dynamic-templates/app-callback.yml traefik/dynamic/app-callback-site1.yml
   ```

2. In `app-callback-site1.yml`, set your domain in `Host(...)` and your scheme
   instead of `app1://callback`. For each site, use different names instead of
   `site1-app-callback` and `sitehub-app-callback-redirect-site1`.
3. Open
   `https://site1.example.com/__app/callback?redirect=app1://callback` with
   your scheme.
