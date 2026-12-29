# Getting started: a new panel from scratch

This guide takes you from two empty servers to customers watching. Follow it in
order. Every command runs **as root** on the server named in that step (PuTTY,
or `ssh root@<server>`).

More detail on each part:
[install-and-update.md](install-and-update.md) ·
[load-balancers.md](load-balancers.md) ·
[epg.md](epg.md) ·
[xui-import.md](xui-import.md)

---

## 1. What you need

| | Main server | Load balancer (one or more) |
|---|---|---|
| System | Ubuntu 24.04 or Debian 12, freshly installed | same |
| Size | 2+ CPU cores, 4 GB RAM, 40 GB disk | 1–2 cores, 2 GB RAM; **bandwidth** matters most |
| Extra disk | – | 50 GB for film copies, up to 200 GB if you use catch-up |
| Access | root over SSH | root over SSH |

Also useful, not required:

- **A domain** (for example in Cloudflare). Make two `A` records pointing at the
  main server, both set to **DNS only (grey cloud)**:
  - `panel.<your-domain>`: the web panel
  - `tv.<your-domain>`: the address apps use

  Load balancers can have their own grey-cloud names (`lb1.<your-domain>`).
  Never turn on the orange cloud for `tv` or load balancers: Cloudflare does not
  allow video through its proxy.
- **An authenticator app** on your phone (Google Authenticator, Aegis, 1Password
  and the like) for two-factor sign-in.

## 2. Connecting to your servers

When you rent a server (any VPS or dedicated provider), choose **Ubuntu 24.04**
as the system. The provider then gives you its **IP address** and a **root
password**.

**From Windows**, two free programs do everything in this guide:

- **PuTTY** (putty.org) opens a command window on the server. Type the
  server's IP under *Host Name*, click **Open**, accept the key the first time,
  then log in as `root` with the password. To paste a command into PuTTY,
  **right-click** in the window (Ctrl+V does not work there).
- **WinSCP** (winscp.net) copies files to and from the server, like Explorer.
  Use the same IP, user `root` and password, protocol **SFTP**.

**From Mac or Linux**, use the Terminal: `ssh root@<server IP>` and
`scp <file> root@<server IP>:/root/`.

First thing on a new server, bring it up to date (it can take a few minutes):

```
apt update && apt -y upgrade
```

If a purple screen asks which services to restart, just press **Enter**. If it
says a restart is needed, run `reboot`, wait a minute and connect again.

> **Quickest way:** one command does sections 3 and 4 for you. It downloads the
> newest release, checks it and runs the installer:
>
> ```
> curl -fsSL https://raw.githubusercontent.com/ANONxtreamxtvdev/bumpyjohnson/main/deploy/get.sh | bash
> ```
>
> When it ends with **"Panel … is running"**, carry on at *"Now create your
> admin account"* in section 4. The manual steps below do the same thing.

## 3. The install packages

Each version has four files (the version looks like `0.1.0+57c7110`):

```
panel-<version>.tar.gz   panel-<version>.tar.gz.sha256   (main server)
lb-<version>.tar.gz      lb-<version>.tar.gz.sha256      (load balancers)
```

Always keep a package **together with its `.sha256` file** in the same folder.
The installer checks the package against it and stops if it was damaged or
changed on the way.

**Getting them onto the server, choose one:**

- **Download straight onto the server** (easiest). On the Release page, right-click
  each file → *Copy link*, then in PuTTY:
  ```
  mkdir -p /root/panel-packages && cd /root/panel-packages
  wget '<link to panel-….tar.gz>'
  wget '<link to panel-….tar.gz.sha256>'
  ls
  ```
  `ls` should show both files. Do the same on each load balancer with the two
  `lb-…` files, in `/root`.
- **Or with WinSCP:** download the files to your PC first, then drag them into
  `/root/panel-packages/` on the main server, and the `lb-…` files into `/root/`
  on each load balancer.

## 4. Install the main server

In PuTTY on the main server. Replace `<version>` with the real one; typing
`panel-` and pressing **Tab** fills in the rest for you.

```
cd /root/panel-packages
tar -xzf panel-<version>.tar.gz --strip-components=2 panel-<version>/deploy/install.sh
bash install.sh /root/panel-packages/panel-<version>.tar.gz
```

The first line goes to the folder, the second takes the installer out of the
package, the third runs it. It takes a minute or two and prints each step:

1. checks the package against its `.sha256`
2. installs PostgreSQL (the database) from the system's own repository
3. creates a `panel` system user that cannot log in, so the panel never runs as root
4. writes the settings to `/etc/panel/panel.toml` and makes a new encryption key in `/etc/panel/key`
5. creates the database, installs the `panel` service (starts on boot) and the `panelctl` tool
6. waits for the panel to answer

It ends with **"Panel … is running (only reachable from this machine)"**. If it
stops with an error instead, see section 13.

Now create your admin account:

```
panelctl admin create <your-name>
```

Use a name that isn't easy to guess (not `admin`). You type the password twice;
it needs 12 or more characters, and nothing shows on screen while you type,
which is normal. Two-factor sign-in is set up the first time you sign in.

Check everything is fine:

```
systemctl status panel --no-pager
panelctl admin list
```

The first should say **active (running)**; the second lists your admin.

**Back up the encryption key now.** Download `/etc/panel/key` with WinSCP and
keep it somewhere safe and offline (a USB stick or a password manager). Without
it, saved line passwords and stream sources cannot be read, even from a
database backup.

## 5. Firewall

On the main server:

```
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw enable
```

SSH (22) is allowed first, so your session is not cut off. Skip 80 and 443 if
you have no domain yet.

## 6. Open the panel

### With a domain (recommended)

```
apt install -y caddy
cp /opt/panel/current/deploy/Caddyfile.example /etc/caddy/Caddyfile
nano /etc/caddy/Caddyfile
```

In the file, replace `panel.example.com` and `tv.example.com` with your names.
It has two choices for the panel:

- **Option A** (used as it is): admins and resellers both on
  `https://panel.<your-domain>`.
- **Option B**: resellers only; admins use the SSH tunnel below.

Then tell the panel it sits behind Caddy. Open `/etc/panel/panel.toml` and add
`behind_local_proxy = true` under **both** `[http]` and `[client]`:

```
[http]
listen = "127.0.0.1:8080"
secure_cookies = true
behind_local_proxy = true

[client]
listen = "127.0.0.1:8081"
behind_local_proxy = true
public_url = "http://tv.<your-domain>"
```

Apply it:

```
systemctl restart panel
systemctl reload caddy
```

Caddy gets the HTTPS certificates by itself within a minute.

| Who | Address |
|---|---|
| You (admin) | `https://panel.<your-domain>` |
| Resellers | `https://panel.<your-domain>/r/login` |
| Apps (TiviMate, Smarters…) | `http://tv.<your-domain>` |

### Without a domain: SSH tunnel

In PuTTY: load your session → *Connection → SSH → Tunnels* → Source port
`18080`, Destination `127.0.0.1:8080` → **Add** → back to *Session* → **Save**
→ **Open**. While that window is open, browse to `http://localhost:18080`.

## 7. First sign-in

1. Sign in with the admin you created. The panel asks you to scan a QR code
   with your authenticator app, then shows **10 backup codes**. Save them
   somewhere other than your phone: they are your way in if the phone is lost.
   At later sign-ins, tick **Trust this browser** under the code: that browser
   then skips the code for 30 days (still with the password, and only from an
   allowed IP). **My account → Trusted browsers** lists them and forgets them;
   changing the password or two-factor forgets them all.
2. **System → Settings → Admin IP allowlist**: add your own IP (the page shows it). The
   admin sign-in then works only from there. If your home IP changes,
   `panelctl allowlist off` on the server turns it off.
3. **System → Settings → App address**: check it says `http://tv.<your-domain>`. It is
   the address put into every playlist and app login.

## 8. Content

In this order, all in the admin panel:

1. **Content → Channels → Categories**: the groups apps show (Sports, News,
   Films…). Each has a type: Channels, Radio, Films or Series.
2. **Content → Channels → Bouquets**: the sets of channels you sell.
3. **Channels**: add them one by one, or **Import** a playlist: paste a link
   (GitHub page links work), upload an `.m3u`/`.m3u8` file or paste the text.
   **Check** shows what would be added before anything changes.
4. **Content → EPG** (programme guide): add an XMLTV address, then **Find
   matches** to link channels to it.
5. **Content → Films and series** (optional): a film is a title plus a direct
   video link. **Import…** adds many at once:
   - *From a provider*: reads an Xtream provider's film and series lists
     (Content → Providers); each series' episodes are read during the import.
     An M3U provider's playlist is read like a playlist.
   - *From a playlist*: a link, a file or pasted text. Films are found by
     `/movie/` links or video files (.mp4, .mkv…), episodes by `/series/`
     links or names like "Show S01E02"; live channels are skipped.
   - **Check** shows the groups found; untick the ones you don't want.
     Groups can become categories, and everything can go into a bouquet.
   - Titles already in the panel are skipped, so importing again later only
     adds what is new.
   - Optional: missing posters, plots, years and genres from TMDb, with your
     own free key (themoviedb.org → Settings → API). Only titles and years
     are sent there; the key is stored encrypted.
   - The import runs in the background; the window shows its progress and
     can be closed.
   - **Keep in sync** (provider imports): the same import re-runs every 3 to
     48 hours and adds what the provider uploaded since. Groups you unticked
     stay out; groups the provider adds later come in. The import window
     lists synced providers with **run now**, **pause** and **stop**.
6. **Customers → Packages**: what a line gets (bouquets, days, connections,
   price in credits). Trial packages are counted in hours.

**Watching in the panel.** 👁 on a channel row, or **Watch** on a film or
episode, plays it in the browser. It plays from a load balancer like any
viewer (so it also tests the source), with a 15-minute pass that only your
own sign-in can use; it never uses a customer line or its connections.
Browsers cannot play every format: H.265 channels and some film files
(for example .mkv or .avi) may play in apps but not here.

**Running channels.** Each channel row has buttons: ▶ start, ■ stop (closes
everyone watching and refuses viewers until started again), ↻ restart
(reconnect to the source), ⏏ disconnect viewers, ✎ edit and ✕ delete.
In the edit window:

- **Runs**: *On demand* starts a channel when someone watches and stops it
  30 seconds after the last viewer; *Always on* keeps it running on **one**
  load balancer (the least busy, or the first online of the ones you chose),
  which all its viewers are sent to; it moves only if that one goes offline.
- **App name sent to the source**: for sources that only answer certain apps.
- **Audio delay (lip-sync)**: when a source's sound and picture don't match,
  shift the sound by up to ±2000 ms (negative if lips move before the words).
  Load balancers adjust the sound's timestamps as they relay, without ffmpeg;
  saving restarts the channel on its load balancers.
- **Load balancers**: *any* sends each viewer to a load balancer already
  running the channel (one copy from the source), or else the least busy. Tick some
  to keep a channel on them only (for example UK channels on a UK server);
  with **In this order** the first online one gets every viewer and the
  others are backups.

The list shows each channel's logo, category, source (by provider name when
it comes from one in **Content → Providers**), viewers, **uptime** (green;
amber when on a backup source), a guide mark (green: programmes; grey: an
EPG id with no programmes) and what the load balancer measures: bitrate,
picture size, codecs, frames per second and **speed**. Speed is 1.00x when
the source keeps up; below that (shown in red) the source is struggling.
Filter by load balancer or by status (running, on backup, down, stopped,
turned off, idle, no source, no guide data).

**Channel order…** puts the channels of a category in the order apps show
them (drag, arrows, or A → Z). Tick channels and **Change selected…** to change
many at once, including the app name, load balancers, or start / stop, or
**Delete selected…** to remove them. Search by name or pick a category first;
the box at the top of the list selects the page shown (50, 100, 200 or 500 per
page), and **Select all N matching channels** selects every channel the search
found.
**Logs → Most watched** ranks channels by hours watched.

**Tools → Quick tools**: restart running or down channels, start or stop all,
refresh all guides, pause new free trials, remove expired trials, unblock all
addresses, clear the blocked apps list. Each asks first and is written to the
audit log.

## 9. Load balancers

Viewers watch through load balancers, never the main server. You need at
least one.

### Once, on the main server

```
panelctl gen-lb-cert /etc/panel/lb-api.crt /etc/panel/lb-api.key --name <main server IP>
chgrp panel /etc/panel/lb-api.key
```

Add this to the end of `/etc/panel/panel.toml`:

```
[lb_api]
listen = "0.0.0.0:8443"
public_url = "https://<main server IP>:8443"
```

Then `systemctl restart panel`. **Keep `/etc/panel/lb-api.crt` and `.key`**:
replacing them means setting up every load balancer again.

### For each load balancer

A new server with Ubuntu 24.04 or Debian 12. Open the panel **at its public
address** (your domain, not a tunnel), then Servers → Load balancers →
**Add a load balancer**. Give it a name and its IP, and pick one way:

- **Copy one command (recommended).** The panel shows one line to paste into
  the new server's terminal, as root or with `sudo`:
  ```
  curl -fsSL 'https://panel.<your-domain>/install-lb/<one-time link>' | sudo bash
  ```
  The link works once, for 60 minutes. It installs curl, ffmpeg and the
  firewall, downloads the load balancer from your panel (checking its
  checksum), joins, and turns on the firewall with only SSH and port 80 open.
  Your server password never leaves your hands.
- **Install over SSH.** Enter the SSH port, user and password (or a private
  key), click **Check the server** and compare the host key fingerprint with
  `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the server (or your
  host's console). Tick **This is my server**, then **Install**, and follow
  the progress live. The password or key is used once to sign in and is then
  forgotten: it is never saved, logged or shown again. A user other than
  root needs `sudo`.

Either way, with **Approve it automatically** ticked, the load balancer is
online as soon as it joins from that IP; otherwise click **Approve** next to
it. The main server's firewall opens port 8443 to that IP by itself (the
installer sets up a small helper for this); revoking a load balancer closes
it again.

**By hand**, if you prefer: *Advanced: only a joining code* on the same
screen (or `panelctl server add lb1`) gives a code valid for 15 minutes. On
the main server run `ufw allow from <LB IP> to any port 8443 proto tcp`; on
the load balancer, with the lb files in `/root/`: `tar -xzf lb-<version>.tar.gz`,
then `bash lb-<version>/deploy/lb-install.sh lb-<version>.tar.gz '<code>' http://<LB IP or name>`,
`apt install -y ffmpeg`, and `ufw allow 22/tcp && ufw allow 80/tcp && ufw enable`.
Then click **Approve**.

## 10. Lines and resellers

- **Customers → Lines → New line**: pick a package; username and password are
  made for you. **Playlist links** on a line gives the app login, the M3U link
  and the guide link, each with a Copy button.
- **Customers → Reseller groups**: which packages a group may sell, and whether
  its members can make sub-resellers.
- **Customers → Resellers**: create one, put them in a group, add credits
  (a note such as "paid 50 USD" is required). They sign in at
  `https://panel.<your-domain>/r/login`. On their own Lines screen, resellers
  can download all their lines (and their sub-resellers') as a CSV file with
  **Export my lines**; each download is logged.
- Click any column heading in Lines, Resellers or Channels to sort by it
  (for example *Online* or *Watching* to see the busiest first); click again
  to flip the order.
- **Bulk action → Allow only these apps** locks the matching lines to the app
  names (user agents) you list, one per line; an empty list allows any app.
- **Networks (System → Security → Blocked networks)**: click **Download the
  free database** once (DB-IP "IP to ASN Lite", kept up to date monthly; or copy
  a MaxMind GeoLite2-ASN file to `/var/lib/panel/geo/asn.mmdb`). Then you can
  block whole providers by AS number or by one of their IP addresses, or every
  common hosting company with one click. Trusted lines and never-block
  addresses are exempt. Lookups never leave the server.
- **ISP lock** on a line (or Bulk action → Turn on ISP lock): the line works
  only from the internet provider it first connects from; the line's window
  shows which one, with a **Reset** for when the customer changes provider.
  Without the database, neither network blocks nor ISP locks are checked.
- **Customers → Possible restreamers** lists lines whose last 7 days look like
  a server rather than a household, with the reasons: watched from a hosting
  network, played by a tool such as ffmpeg or a media server, one connection
  open 12 hours or more, watching around the clock, many providers or
  addresses. It changes nothing by itself; mark known restreamers as
  **Trusted** to leave them off the list, or open or disable a line from there.
  **Logs → Refused sign-ins** shows the names apps really send.

**Alerts:** the panel checks once a minute for a load balancer that stopped
reporting, a channel down for a while, a disk filling up, "under attack" left
on, many failed admin sign-ins, and a provider account about to expire or no
longer answering. The number of open alerts shows at the top
of every page; **Alerts** lists them, and lets you change when each one is
raised. An alert disappears by itself as soon as the problem is gone.

**Providers** (Content → Providers): add the IPTV accounts your channels come
from, as an Xtream login or an M3U link. The panel reads the account first (a
wrong login is refused straight away), then every few hours: expiry date,
connections in use, and the full channel list. Logins are stored encrypted and
only the host is shown. **Search all providers** finds a channel across every
account at once; **Test** checks a link answers with video right now, and with
one of your channels chosen, **Use as main** or **Add as backup** puts it on that
channel. The 🔍 button on each row of Channels opens this search for that
channel. Removing a provider leaves sources already copied to channels as they are.

**Dashboard:** connections and lines watching now, channels running and down, and total
network output and input; a card for the main server and each load balancer
(connections, traffic, uptime, CPU, memory and disk); network traffic over the
last 24 hours; and active subscriptions, trials and the lines expiring in the next 7 days.

**Test with an app:** in TiviMate or IPTV Smarters choose *Xtream Codes*, server
`http://tv.<your-domain>`, and a line's username and password. Channels should
load and play.

## 11. Moving from XUI.one (optional)

Two steps; see [xui-import.md](xui-import.md) for every detail.

1. **On the XUI server** (read-only, changes nothing there):
   ```
   bash xui-export.sh                  # without channel sources (good for a test)
   bash xui-export.sh --with-sources   # full move
   ```
   `xui-export.sh` is in the panel package under `deploy/`. The file it writes
   in `/root` holds customer logins: copy it only to your new main server.
2. **On the new main server:**
   ```
   panelctl import xui - < /root/xui-export-<…>.jsonl             # preview: changes nothing
   panelctl import xui - --apply < /root/xui-export-<…>.jsonl     # import
   ```
   You can pick parts, for example `--parts lines,resellers,groups,packages,bouquets`.
   Running it again skips what is already there.
3. **Delete the export file from both servers** afterwards.

XUI admin accounts, servers, settings and logs are never imported. Resellers
keep their XUI passwords.

## 12. Updating

The quickest way, on each server (it gets the newest release and updates):

```
curl -fsSL https://raw.githubusercontent.com/ANONxtreamxtvdev/bumpyjohnson/main/deploy/get.sh | bash              # main server
curl -fsSL https://raw.githubusercontent.com/ANONxtreamxtvdev/bumpyjohnson/main/deploy/get.sh | bash -s -- lb     # each load balancer
```

Or by hand: copy the new package and its `.sha256` to the same folders, then:

```
panel-update /root/panel-packages/panel-<new-version>.tar.gz     # main server
panel-update --rollback                                          # if needed
```

```
cd /root && tar -xzf lb-<new-version>.tar.gz
bash lb-<new-version>/deploy/lb-install.sh lb-<new-version>.tar.gz   # each load balancer
```

**Load balancers from the panel:** after updating the main server, open
Servers → Load balancers. Each one shows its version, and **update available**
when it is older than the one the panel hands out. Click **Update** on one, or
**Update all load balancers**: they update one at a time, each must come back
online with the new version before the next starts, and if one fails it goes
back to its previous version by itself and the rest are left alone. Viewers on
the one updating are cut off for a few seconds; their apps reconnect.
**Roll back** puts a load balancer back on the version it had before.
(Load balancers installed before this feature need one update by hand first.)

The main server's database is backed up before every update into
`/var/backups/panel` (the newest 10 are kept).

## 13. Backups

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

## 14. If something goes wrong

| Problem | Fix (on the main server) |
|---|---|
| Lost your phone | sign in with a backup code, or `panelctl admin recover <name> --reset-2fa` |
| Forgot the password | `panelctl admin recover <name> --reset-password` |
| Locked out by the IP allowlist | `panelctl allowlist off` |
| Need to go back to an earlier database | restore a backup: section 13 |
| Panel does not open | `systemctl status panel` and `journalctl -u panel -n 50` |
| Load balancer offline | on the LB: `systemctl status lb` and `journalctl -u lb -n 50` |
| An address was blocked by mistake | System → Security → Unblock, or `panelctl block remove <IP>` |
| Under attack | System → Security → "Under attack", or `panelctl attack on` |
| Installer: "checksum does not match" | the download was cut short or the `.sha256` belongs to another version: download both files again |
| Installer: "missing ….sha256" | the `.sha256` file is not in the same folder as the package |
| Installer: "supported: Ubuntu 24.04 or Debian 12" | reinstall the server with Ubuntu 24.04 from your provider's control panel |
| `panelctl: command not found` | the install did not finish; run the install command again (it is safe to repeat) |
| HTTPS page does not load | check the DNS records point at the server and are **grey cloud**; then `journalctl -u caddy -n 50` |
| An app says "wrong login" for a good line | the line is disabled or expired, or the app is blocked under System → Security → Blocked apps; Logs → Refused sign-ins shows "network blocked" or "ISP lock" when those refused it |
| Channels list but don't play | no load balancer online yet (Servers → Load balancers), or the channel's source is down |

Everything the installer and the panel do is in the logs: `journalctl -u panel -n 100`.

## Checklist

- [ ] Main server installed, admin created
- [ ] `/etc/panel/key` backed up offline
- [ ] Daily backups on (System → Backups), one downloaded to test
- [ ] Two-factor set up, backup codes saved
- [ ] Firewall on (22, 80, 443; 8443 only to load balancers)
- [ ] HTTPS working on `panel.` and `tv.`
- [ ] Admin IP allowlist set
- [ ] At least one load balancer approved and online
- [ ] A test line plays in a real app
