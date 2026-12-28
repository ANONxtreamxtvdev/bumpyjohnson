# Installing, opening and updating the panel

New to this? Start with [GETTING-STARTED.md](GETTING-STARTED.md); this page has the details.


## First install (as root on a fresh Ubuntu 24.04 / Debian 12 server)

```
tar -xzf panel-<version>.tar.gz --strip-components=2 panel-<version>/deploy/install.sh
bash install.sh /root/panel-packages/panel-<version>.tar.gz
panelctl admin create <your-name>          # asks for the password twice
```

What it sets up:

| What | Where |
|---|---|
| Program (one folder per version) | `/opt/panel/releases/<version>`, `/opt/panel/current` points at the running one |
| Settings | `/etc/panel/panel.toml` |
| Encryption key (**back this up**) | `/etc/panel/key` |
| Database | PostgreSQL `panel`, local socket only |
| Service | `systemctl status panel`, logs: `journalctl -u panel -f` |
| Database backups before each update | `/var/backups/panel` (newest 10 kept) |

Without `/etc/panel/key`, stored line passwords and stream sources cannot be read. Keep a
copy somewhere safe and offline.

## Opening the panel before HTTPS is set up

The panel only listens inside the server (`127.0.0.1:8080`), so the internet cannot reach
it. Open it through an SSH tunnel:

**PuTTY:** load your saved session → *Connection → SSH → Tunnels* → Source port `18080`,
Destination `127.0.0.1:8080` → **Add** → back to *Session* → **Save** → **Open** and sign in
as usual. While that PuTTY window is open, browse to **http://localhost:18080** (admins) or
**http://localhost:18080/r/login** (resellers).

**Command line instead of PuTTY:** `ssh -L 18080:127.0.0.1:8080 root@<server>`

## The customer-app port (player_api.php, get.php)

Apps such as TiviMate or IPTV Smarters use a separate port, set in the `[client]` part of
`/etc/panel/panel.toml` (default `127.0.0.1:8081`, this machine only). To let apps in:

1. Set `listen = "0.0.0.0:8081"` and `public_url = "http://<domain-or-IP>:8081"`.
2. `systemctl restart panel`
3. Open the port: `ufw allow 8081/tcp`

In an app, choose "Xtream Codes" login with server `http://<domain-or-IP>:8081` and a
line's username and password. Channel lists work now; playing a channel needs a load
balancer and answers "no stream server is online yet" until then.

The admin and reseller panel is never on this port.

## HTTPS with a domain (Caddy)

DNS (Cloudflare): `panel` and `tv` A records to the server, **grey cloud (DNS only)**.

```
apt install caddy
cp deploy/Caddyfile.example /etc/caddy/Caddyfile     # then put in the real names
ufw allow 80/tcp; ufw allow 443/tcp
systemctl reload caddy                               # gets the certificates itself
```

In `/etc/panel/panel.toml` add `behind_local_proxy = true` to both `[http]` and `[client]`,
and set `public_url = "http://tv.<domain>"`, then `systemctl restart panel`.

Result: resellers use `https://panel.<domain>/r/login` (the admin side is not published; any
other address there goes to the reseller sign-in), apps use `http://tv.<domain>`, admins
keep the SSH tunnel.

## Updating

```
panel-update /root/panel-packages/panel-<new-version>.tar.gz
panel-update --status        # what runs, what is kept
panel-update --rollback      # back to the previous version
```

The updater checks the package, backs up the database, switches, and checks the panel
answers. If the new version does not start, it switches back on its own.
A rollback does not undo database changes; restore the backup taken before the update
(see Backups below) if ever needed.

## Backups

The panel backs up its database **every day** (03:00 UTC by default) and keeps the
backups for **7 days**; older ones are deleted on their own. In the panel, under
**System → Backups**, you can change the time and how long they are kept, make one
with **Back up now**, **download** a backup to your computer, or delete one.

- Backups are kept in `/var/lib/panel/backups` on the main server
  (`backup_dir` in `/etc/panel/panel.toml` to change it).
- Updates also back up the database first, into `/var/backups/panel` (plain SQL:
  restore one with `gunzip -c <file> | runuser -u postgres -- psql panel` into an empty `panel` database).
- A backup holds every account and line. Line passwords and channel sources are
  in it only in encrypted form, so **restoring needs the same `/etc/panel/key`**.
  Keep a copy of that key apart from the backups.
- Download a copy now and then, so a lost server does not take its backups with it.

### Restoring a backup

On the main server, as root (replace the file name):

```
systemctl stop panel
runuser -u postgres -- dropdb panel
runuser -u postgres -- createdb -O panel panel
runuser -u postgres -- pg_restore --no-owner --role=panel -d panel /var/lib/panel/backups/panel-<date>-daily.dump
systemctl start panel
```

On a new server: install the panel first, copy your saved `/etc/panel/key` over the
new one (`chmod 600`, owner `panel`), copy the backup file to the server, then run
the commands above.

## If you are locked out

As root on the server: `panelctl admin recover <name> --allow-ip <IP>` (or `--reset-2fa`,
`--reset-password`, `--enable`), or `panelctl allowlist off`.
