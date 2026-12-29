#!/bin/bash
# Installs the panel main server on a fresh Ubuntu 24.04 / Debian 12 machine.
#
#   sudo ./install.sh panel-<version>.tar.gz
#
# The .sha256 file must sit next to the package; the install stops if the
# package does not match it. Safe to run again: existing settings, the key
# file and the database are kept.
set -euo pipefail

PKG="${1:-}"
die() { echo "install: $*" >&2; exit 1; }
say() { echo "==> $*"; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
[ -n "$PKG" ] && [ -f "$PKG" ] || die "usage: install.sh panel-<version>.tar.gz"
. /etc/os-release
case "$ID:$VERSION_ID" in
    ubuntu:24.04|debian:12) ;;
    *) die "supported: Ubuntu 24.04 or Debian 12 (this is $PRETTY_NAME)" ;;
esac

say "checking the package checksum"
SUM="$PKG.sha256"
[ -f "$SUM" ] || die "missing $SUM"
( cd "$(dirname "$PKG")" && sha256sum --quiet -c "$(basename "$SUM")" ) || die "checksum does not match: package damaged or altered"

VERSION="$(basename "$PKG" .tar.gz)"
VERSION="${VERSION#panel-}"
RELEASE="/opt/panel/releases/$VERSION"

say "installing PostgreSQL (from the distribution's own repository)"
export DEBIAN_FRONTEND=noninteractive
# Ubuntu's needrestart would print a long "restarting services" list here; skip it.
export NEEDRESTART_SUSPEND=1
apt-get update -qq
apt-get install -y -qq postgresql >/dev/null
systemctl enable --now postgresql >/dev/null

say "creating the 'panel' system user"
if ! id panel >/dev/null 2>&1; then
    useradd --system --home-dir /var/lib/panel --create-home --shell /usr/sbin/nologin panel
fi

say "unpacking $VERSION to $RELEASE"
mkdir -p /opt/panel/releases
rm -rf "$RELEASE.tmp"
mkdir -p "$RELEASE.tmp"
tar -xzf "$PKG" -C "$RELEASE.tmp" --strip-components=1 --no-same-owner
rm -rf "$RELEASE"
mv "$RELEASE.tmp" "$RELEASE"
chown -R root:root "$RELEASE"
chmod 755 "$RELEASE" "$RELEASE/panel" "$RELEASE/panelctl"
ln -sfn "$RELEASE" /opt/panel/current

say "settings in /etc/panel"
install -d -m 750 -o root -g panel /etc/panel
if [ ! -f /etc/panel/panel.toml ]; then
    cat > /etc/panel/panel.toml <<'TOML'
# Panel main-server settings. Secrets are not in this file.
# Local socket; the "panel" system user signs in without a password (peer).
database_url = "postgres:///panel"
key_file = "/etc/panel/key"

[http]
# Only reachable from this machine until HTTPS is set up.
listen = "127.0.0.1:8080"
secure_cookies = true

[client]
# Customer apps (player_api.php, get.php, xmltv.php, stream links).
# Only reachable from this machine until opened, e.g. "0.0.0.0:8081".
listen = "127.0.0.1:8081"
# The address apps are given in playlists, e.g. "http://tv.example.com:8081".
# public_url = ""

# Load balancers (see docs/load-balancers.md):
# [lb_api]
# listen = "0.0.0.0:8443"
# public_url = "https://<this server's address>:8443"
TOML
    chown root:panel /etc/panel/panel.toml
    chmod 640 /etc/panel/panel.toml
else
    echo "    keeping existing /etc/panel/panel.toml"
fi
if [ ! -f /etc/panel/key ]; then
    "$RELEASE/panelctl" gen-key /etc/panel/key >/dev/null
    echo "    new encryption key created. BACK UP /etc/panel/key: without it, stored line passwords and stream sources cannot be read."
else
    echo "    keeping existing /etc/panel/key"
fi
chown root:panel /etc/panel/key
chmod 640 /etc/panel/key

say "database"
if ! runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = 'panel'" | grep -q 1; then
    runuser -u postgres -- createuser panel
fi
if ! runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname = 'panel'" | grep -q 1; then
    runuser -u postgres -- createdb -O panel panel
fi

say "service and tools"
install -m 644 "$RELEASE/deploy/panel.service" /etc/systemd/system/panel.service
install -m 755 "$RELEASE/deploy/panelctl-wrapper.sh" /usr/local/bin/panelctl
# Firewall requests from the panel (opening the LB port to a new load
# balancer): a root helper watched by a systemd path unit.
if [ -f "$RELEASE/deploy/panel-firewall.sh" ]; then
    install -m 755 "$RELEASE/deploy/panel-firewall.sh" /usr/local/sbin/panel-firewall
    install -m 644 "$RELEASE/deploy/panel-firewall.service" /etc/systemd/system/panel-firewall.service
    install -m 644 "$RELEASE/deploy/panel-firewall.path" /etc/systemd/system/panel-firewall.path
    install -d -m 750 -o panel -g panel /var/lib/panel/firewall
    systemctl daemon-reload
    systemctl enable --now panel-firewall.path >/dev/null 2>&1 || true
fi
install -m 755 "$RELEASE/deploy/update.sh" /usr/local/sbin/panel-update
install -d -m 700 /var/backups/panel
systemctl daemon-reload
systemctl enable panel >/dev/null
systemctl restart panel

say "waiting for the panel to answer"
for _ in $(seq 1 30); do
    if [ "$(curl -fsS http://127.0.0.1:8080/healthz 2>/dev/null)" = "ok" ]; then
        echo
        echo "Panel $VERSION is running (only reachable from this machine)."
        if [ "$(runuser -u panel -- /opt/panel/current/panelctl --config /etc/panel/panel.toml admin list 2>/dev/null | grep -c .)" -le 1 ]; then
            echo "Create the first admin now:   panelctl admin create <name>"
        fi
        exit 0
    fi
    sleep 1
done
journalctl -u panel -n 30 --no-pager || true
die "the panel did not start; see the log above"
