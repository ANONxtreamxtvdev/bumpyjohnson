# Panel

A self-hosted IPTV panel: a main server (admin and reseller web panel, the
Xtream-compatible app API) and load balancers that relay channels to viewers.
Written in Rust, with PostgreSQL and a React web UI.

**How it works and why it's built this way: [docs/OVERVIEW.md](docs/OVERVIEW.md)** (native relay instead of ffmpeg, architecture, security layers).

**This is a test release.** Try it on spare servers and send feedback. Please
don't run it for real customers yet.

## Install

**Quickest:** on a fresh Ubuntu 24.04 or Debian 12 server, as root:

```
curl -fsSL https://raw.githubusercontent.com/ANONxtreamxtvdev/bumpyjohnson/main/deploy/get.sh | bash
```

Then `panelctl admin create <name>` and follow
[docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) from "Now create your admin account".

**Or by hand:** download the four files from the newest **Release** (right side of this page):

```
panel-<version>.tar.gz   panel-<version>.tar.gz.sha256   (main server)
lb-<version>.tar.gz      lb-<version>.tar.gz.sha256      (load balancers)
```

Then follow **[docs/GETTING-STARTED.md](docs/GETTING-STARTED.md)**: a fresh
Ubuntu 24.04 or Debian 12 server, one install command, `panelctl admin create`,
and you're in. From there you build packages, bouquets and channels yourself,
or import from XUI.one.

## More

- Installing and updating: [docs/install-and-update.md](docs/install-and-update.md)
- Load balancers, blocking, transcoding: [docs/load-balancers.md](docs/load-balancers.md)
- Programme guide (EPG): [docs/epg.md](docs/epg.md)
- Moving from XUI.one: [docs/xui-import.md](docs/xui-import.md)

## Licence

All rights reserved. Free to install and test from the released packages; the
source code is not published. Please don't redistribute the packages.
