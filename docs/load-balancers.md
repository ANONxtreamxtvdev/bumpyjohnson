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

1. On main: `panelctl server add lb1` prints a one-time code (valid 15 minutes).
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

Copy the new package and run `./lb-install.sh lb-<version>.tar.gz`
(no code needed). The previous version stays in `/opt/lb/releases`.

## Blocking and "under attack"

- Repeated wrong logins or flooding block an address for longer each time it
  repeats: 15 minutes, 1 hour, 6 hours, 1 day, 1 week (forgotten after 30
  quiet days). Every load balancer gets the list within about 15 seconds.
- Never blocked automatically: the never-block list, addresses a **trusted**
  line used in the last 7 days, addresses several lines use (for wrong
  logins), and any address a line uses (for flooding).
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
