# Technical overview

**Self-hosted IPTV panel · Rust · PostgreSQL**

## Rebuilt from zero. One source pull, every viewer, no ffmpeg.

A main server and load balancers written in Rust. Channels are relayed natively
in memory, load balancers hold no database login, and every layer from sign-in
to the audit trail was designed for the attacks older panels fell to.

| | |
|---|---|
| **0** | ffmpeg processes for plain TS and HLS channels |
| **1×** | source pull per channel per load balancer, whatever the viewer count |
| **~0.02 s** | to first byte on a warm channel (lab test), starting on a keyframe |
| **175+** | automated tests, each on its own throwaway database |

---

## 01 · The relay: why there is no ffmpeg in the hot path

Most panels start an ffmpeg process per channel even when nothing is
re-encoded: it only copies packets from one socket to another. That is a whole
process, its memory and its restarts, doing work a few hundred lines of async
Rust can do inside one service.

```mermaid
flowchart LR
    S["Source<br/>upstream TS or HLS<br/>pulled once, backups take over on a stall"]
    R["Load balancer<br/>one tokio task per channel<br/>188-byte TS packets, shared from memory<br/>HLS segments cut on keyframes"]
    V["Viewers<br/>.ts · .m3u8 · catch-up · films<br/>limits count across every load balancer"]
    S --> R --> V
```

- Reference-counted chunks are shared, never copied per viewer.
- New viewers join on the last keyframe, so the picture comes up at once.
- HLS segments are cut in-process, only while someone watches HLS. Catch-up
  writes the same segments to disk.
- An always-on channel runs on one load balancer, not on all of them; viewers
  join the copy that is already running.
- Keyframes are found in the picture data itself (H.264, H.265, MPEG-2), not
  only from the stream's flags, so viewers start on a clean picture even from
  sources that never set them.
- **Pull through another load balancer:** a channel can name a parent; the
  others fetch it from that one, so the source sees a single connection. If
  the parent goes away, they fall back to the source directly.
- **Audio delay for lip-sync,** up to ±2 s per channel, applied to the
  timestamps as packets pass through. Still no ffmpeg.

| Concern | Process per channel (classic) | Native relay (this panel) |
|---|---|---|
| **Cost of a channel** | A full process, its own buffers and file handles | A lightweight async task and a shared ring of chunks |
| **Viewers per source pull** | Often one pull per output, or a second relay layer | One pull, any number of viewers, copied by reference |
| **Start-up for a viewer** | Wait for a new process, probe, then the next keyframe | Served from memory, starting on the last keyframe |
| **Idle channels** | Kept running or cold-started on demand | Start on first viewer, stop 30 s after the last |
| **Failure handling** | Watchdog scripts restart crashed processes | Stall detection and source failover inside the task |
| **Attack surface** | A media parser exposed to every source, often via a shell | A packet splitter; no shell, no codec parsing |

ffmpeg still exists where it earns its place: channels given a **transcoding
profile** (1080p, 720p, 480p or your own) and sources that are not HTTP (RTMP,
RTSP, SRT, UDP). It is started without a shell, may only open network
protocols, and its output feeds the same relay. On a test box, a 720p
re-encode used about one core; plain relays stayed near 0% CPU.

---

## 02 · Architecture: load balancers that can't touch the database

In older designs every streaming server holds the database password, so one
compromised edge box can write admins straight into the panel. Here a load
balancer holds only its own key and may ask main a few narrow questions.

- **Main server:** axum + sqlx on PostgreSQL 16, listening on localhost behind
  Caddy (automatic HTTPS). Serves the admin and reseller panels and the
  Xtream-compatible app API: `player_api.php`, `get.php`, `xmltv.php`.
- **Signed link:** a pinned certificate on its own port. Every request is
  Ed25519-signed with a timestamp (±30 s) and a one-time nonce, so captured
  traffic can't be replayed. New nodes stay pending until an admin approves
  them.
- **Load balancers:** relay, HLS, film relay with seeking or local copies,
  catch-up recording. Heartbeat every 10 s; if main is briefly unreachable,
  viewers it approved in the last 5 minutes can reconnect.

**Running it**

- **Install and update in one line:** `curl -fsSL …/get.sh | bash` finds the
  newest release, checks its SHA-256 and installs, or updates if the panel is
  already there.
- **Load balancers from the panel:** *Add a load balancer* gives a one-time
  install command, or installs it over SSH for you. Updates are pushed from the
  same screen.
- **Dashboard:** a card per server with CPU, memory and disk, a 24-hour
  network chart, lines watching now and lines expiring soon.
- **Backups:** daily database backups kept for the number of days you choose;
  back up now, download or delete from the panel.
- **Automatic load-balancer updates** once a day at an hour you choose, one at
  a time; one that fails waits for an admin.
- **Watch in the panel:** channels, films and episodes play in the browser
  through a short-lived preview pass, checked like a line's login.

---

## 03 · Security, layer by layer

| Layer | What it does |
|---|---|
| **Sign-in** | Argon2id password hashes, TOTP two-factor with single-use backup codes, per-admin and global IP allowlists, slowdowns then blocks on wrong passwords. Resellers have a separate sign-in that can never reach admin routes. "Trust this browser" skips the code for a set number of days, only from an allowed address, and is forgotten if the password or two-factor changes. |
| **Secrets at rest** | Line passwords, stream sources, guide URLs and 2FA secrets are AES-256-GCM encrypted. The key lives in a root-only file, so a database dump alone reveals nothing. Lists show only a source's host. |
| **Audit trail** | Every change and every refused attempt is logged. Rows are chained with SHA-256 and the database refuses UPDATE and DELETE, so `panelctl audit verify` detects edited, removed or inserted rows, even by someone with full database rights. |
| **SQL** | Every query is checked against the real schema at compile time (sqlx). Queries built from strings are refused by the build, which rules out the injection class older panels shipped with. |
| **Automatic blocking** | Password guessing and request floods block an address for longer each repeat: 15 min, 1 h, 6 h, 1 day, 1 week. Every load balancer gets the list within seconds. Trusted lines, shared mobile addresses and a never-block list are protected; blocking never alters a line. Flood blocks record what the address asked for most. |
| **Networks and ISP lock** | Block a whole provider by its network (AS number). Lines can be locked to the internet provider they first use; resellers can reset the lock on their own lines. Network lookups use a local database file and never leave the server. |
| **Possible restreamers** | Lines that look like servers (hosting networks, tools such as ffmpeg or curl, connections open 12+ hours, round-the-clock viewing, many addresses) are listed with their reasons. Nothing changes automatically; trusted lines are left out. |
| **Under attack** | One switch tightens every limit at once, pauses free trials and shows a banner until it's turned off. Also available from SSH. |
| **Outbound fetches** | Playlist and guide downloads refuse loopback and private networks, so the panel can't be used to probe its own server. Size caps on everything downloaded. |
| **Service sandbox** | Both services run as no-login users under systemd with `ProtectSystem=strict`, `NoNewPrivileges`, `MemoryDenyWriteExecute` and a system-call filter. |
| **Updates** | Packages are checked against their SHA-256 before install; the database is backed up first; a failed start rolls back by itself, and `panel-update --rollback` does it by hand. Load balancers updated from the panel go through the same check. |

---

## 04 · What's built

- **Foundations:** database, settings, tamper-evident audit log, `panelctl` tools.
- **Admin sign-in:** Argon2id passwords, two-factor, backup codes, IP allowlist, recovery commands.
- **Business:** resellers and sub-resellers, credits with a permanent history, packages, bouquets, categories, channels, lines, bulk actions, reseller panel.
- **App API:** `player_api.php`, `get.php`, playlist links per line, compressed playlists and guides.
- **Load balancers:** signed link to main, relay without ffmpeg, HLS, connection limits, automatic blocking, under-attack switch, Servers screen; added and updated from the panel.
- **Providers:** Xtream and M3U accounts with their expiry, connections and channel lists; search every provider at once, test a link, use it as a channel's main or backup source; alerts for expiring or failing providers.
- **Dashboard and backups:** live server cards and network chart; daily database backups with retention.
- **Channels at scale:** pages of up to 500, select all matching, bulk edit and delete, uptime, logos, guide marks, measured stream info and a quality filter (SD to 4K).
- **Guide and transcoding:** XMLTV import with matching; ffmpeg only for chosen channels.
- **XUI import:** choose the parts, preview first; resellers keep their passwords; channels keep their old servers' places until new load balancers fill them.
- **Films, series, catch-up:** relayed with seeking or copied to the load balancer; catch-up recording per channel; bulk import from a provider or playlist, kept in sync on a schedule; a watch folder on each load balancer turns video files into films and episodes.
- **Guide matching:** forgiving EPG id matching and a picker with search and upcoming programmes.

---

**The stack:** Rust · tokio · axum · sqlx · rustls · PostgreSQL 16 · React + TypeScript · Caddy · Ubuntu 24.04 / Debian 12
