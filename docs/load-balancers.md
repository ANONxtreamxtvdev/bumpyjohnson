# Load balancers

A load balancer (LB) serves viewers. It pulls each channel from its source
**once** and copies it to every viewer from memory: no ffmpeg for plain
MPEG-TS or TS-segment HLS sources. It holds **no database login**, only its
own signing key; it can ask the main server a few narrow questions (may this
viewer watch? which channels do I carry?) and nothing else.

## How trust works

- Main's LB port (8443) uses its own certificate. The enrolment code carries
  that certificate's fingerprint, so the LB trusts exactly that certificate
  and nothing else (no certificate authority, no domain needed).
- Each LB makes its own Ed25519 key when it enrols; main stores the public
  half. Every request is signed, timestamped (±30 s) and carries a one-time
  number, so a captured request cannot be replayed.
- A new LB starts as **pending**: it gets no viewers and no channel sources
  until an admin approves it. Revoking an LB stops its key at once.
- Refused LB requests (bad signature, stale, replayed, revoked) are in the
  audit log.

## One-time setup on the main server

```
panelctl gen-lb-cert /etc/panel/lb-api.crt /etc/panel/lb-api.key --name <main server IP or name>
chgrp panel /etc/panel/lb-api.key
```

Then add to `/etc/panel/panel.toml` and restart the panel:

```
[lb_api]
listen = "0.0.0.0:8443"
public_url = "https://<main server IP or name>:8443"
```

Open port 8443 in the firewall **only to each LB's address**:
`ufw allow from <LB IP> to any port 8443 proto tcp`.

Keep the certificate: replacing it means enrolling every LB again.

## Adding a load balancer

**From the panel** (Servers → Load balancers → Add a load balancer), either:

- a **one-line command** to paste on the new server
  (`curl -fsSL 'https://<panel>/install-lb/<token>' | sudo bash`), or
- **over SSH**: the panel connects, shows the host key fingerprint for you to
  confirm, signs in with the password or key you give (kept in memory only,
  never stored or logged) and runs the same command, showing its output.

The one-time link (256-bit, stored hashed, 60 minutes, unusable once the LB
has joined) serves a script that holds the joining code and the package
checksum. The script checks the OS, installs curl, ffmpeg and ufw, downloads
the LB package from the panel (`/install-lb/<token>/package`, the copy
shipped inside the panel release under `lb/`), verifies it, runs
`lb-install.sh`, then enables ufw with every port sshd listens on plus 80.
It reports progress back to the link. If "approve automatically" was ticked,
the server is approved when it enrols **from the IP it was installed on**;
from anywhere else it waits for Approve as usual.

Opening port 8443 on main: the panel cannot run ufw (it has no root), so it
drops a request file in `/var/lib/panel/firewall/`; the root unit
`panel-firewall.path` runs `/usr/local/sbin/panel-firewall`, which accepts
only `allow <IP>` / `remove <IP>` with a plain IP and changes only the LB
port, and only while ufw is active. Revoking an LB closes the port again.

**By hand:**

1. On main: `panelctl server add lb1` prints a one-time code (valid 15 minutes),
   and `ufw allow from <LB IP> to any port 8443 proto tcp`.
2. Copy the LB package (`lb-<version>.tar.gz` and its `.sha256`) to the new
   machine and run, as root:
   ```
   ./lb-install.sh lb-<version>.tar.gz '<code>' http://<LB address>
   ```
3. On main: `panelctl server approve lb1`. Within about 10 seconds the LB
   fetches its channel list and the app port starts sending viewers to it.
4. On the LB, open port 80 to viewers (and keep SSH open):
   `ufw allow 22/tcp && ufw allow 80/tcp && ufw enable`.

`panelctl server list` shows each LB's state, connections and last
heartbeat. `panelctl server revoke lb1` removes one for good.

## What viewers get

- `http://<LB>/live/<user>/<pass>/<id>.ts` (and `/<user>/<pass>/<id>`).
  Apps are sent there by the main server's app port.
- The line's connection limit counts across **all** LBs.
- If main cannot be reached, a viewer main allowed in the last 5 minutes
  may reconnect; new logins wait until main is back.
- HLS output: `/live/u/p/123.m3u8` is checked with main once (one of the
  line's connections) and redirected to a private session address
  `/hls/<token>/index.m3u8`; the player fetches 2-second segments from it
  without the password. The session works only from the address that opened
  it, a reload of the channel reuses it, and it ends 30 s after the last
  request. Segments are cut only for streams someone watches as HLS.

## Updating an LB

**From the panel** (Update / Update all load balancers / Roll back on the
Load balancers screen): the panel queues the LBs and starts one online LB at
a time. In its heartbeat answer the LB gets an order: the version, the
package checksum and an expiry, **signed with main's LB-port key**. The LB
(which runs without root) downloads the package over the signed LB API,
checks the checksum and leaves a request in `/var/lib/lb/update/`. The root
helper `/usr/local/sbin/lb-self-update` (run by `lb-update.path`):

1. checks the order's certificate is the one pinned in `/etc/lb/lb.toml` and
   that main's signature covers exactly this version, checksum and expiry,
   so the `lb` user alone can never get a package installed as root;
2. checks the package against the signed checksum and runs its own
   `lb-install.sh`;
3. waits up to 90 seconds for the new version to reach main, and otherwise
   switches back to the version that was running.

The panel counts an LB as done when it heartbeats with the new version; a
failure (or no answer within 10 minutes) stops the rest of the rollout. The
version before the last update is kept as `/opt/lb/previous` for Roll back.

**By hand:** copy the new package and run `./lb-install.sh lb-<version>.tar.gz`
(no code needed). The previous version stays in `/opt/lb/releases`.

## Blocking and "under attack"

- Repeated wrong logins or flooding block an address for longer each time it
  repeats: 15 minutes, 1 hour, 6 hours, 1 day, 1 week (forgotten after 30
  quiet days). Every load balancer gets the list within about 15 seconds.
- Never blocked automatically: the never-block list, addresses a **trusted**
  line used in the last 7 days, addresses several lines use (for wrong
  logins), and any address a line uses (for flooding).
- A flood block shows what the address asked for most, for example
  `too many requests: /.env ×40, /*/setup-config.php ×21` (a scanner) or
  `/live/*/*/<n>.ts ×70` (an app). Logins, passwords and tokens in paths are
  replaced by `*` and numbers by `<n>` before anything is kept.
- Blocking only stops traffic; it never changes or disables a line.
- Admin panel: **Security** screen (load balancers themselves: **Servers** screen). From the server:
  `panelctl block list|add|remove`, `panelctl neverblock list|add|remove`,
  `panelctl attack on|off|status`.
- "Under attack" mode: 3 wrong logins instead of 5, blocks start one step
  longer, lower request limits on the app port and load balancers, new free
  trials paused. A red banner shows on every admin page while it is on.

## Transcoding (ffmpeg, only where needed)

Channels are relayed as they are, without ffmpeg. ffmpeg runs on the load
balancer only for:

- channels with a **transcoding profile** (admin panel → Transcoding; pick the
  profile on the channel under Channels), and
- sources that are not http(s): rtmp, rtsp, srt and udp are repackaged to
  MPEG-TS (no re-encode).

The output goes into the same relay as any other source, so `.ts`, HLS,
connection limits and blocking work the same way. Built-in profiles:
"Repackage only", 1080p 5 Mbit/s, 720p 2.5 Mbit/s and 480p 1.2 Mbit/s (H.264
and AAC, a keyframe every 2 seconds). Re-encoding uses roughly one CPU core per
720p channel, so use it only where needed.

ffmpeg must be installed on each load balancer that runs such channels
(`apt install ffmpeg`); without it, those channels show "ffmpeg is not
installed on this load balancer" on the Servers screen and all other channels
keep working. ffmpeg is started without a shell, may only use network
protocols (never local files), and errors shown in the panel have source
addresses removed.
