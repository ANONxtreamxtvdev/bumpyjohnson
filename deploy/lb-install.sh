#!/bin/bash
# Installs (or updates) a load balancer on a fresh Ubuntu 24.04 / Debian 12 machine.
#
#   First time:  sudo ./lb-install.sh lb-<version>.tar.gz '<enrolment code>' http://<this LB's address>
#   Update:      sudo ./lb-install.sh lb-<version>.tar.gz
#
# The enrolment code comes from `panelctl server add <name>` on the main
# server. The .sha256 file must sit next to the package. The LB keeps no
# database login: only its own key in /etc/lb/key.
set -euo pipefail

PKG="${1:-}"; CODE="${2:-}"; PUBLIC_URL="${3:-}"
die() { echo "lb-install: $*" >&2; exit 1; }
say() { echo "==> $*"; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
[ -n "$PKG" ] && [ -f "$PKG" ] || die "usage: lb-install.sh lb-<version>.tar.gz ['<code>' http://<address>]"
. /etc/os-release
case "$ID:$VERSION_ID" in
    ubuntu:24.04|debian:12) ;;
    *) die "supported: Ubuntu 24.04 or Debian 12 (this is $PRETTY_NAME)" ;;
esac

say "checking the package checksum"
SUM="$PKG.sha256"
[ -f "$SUM" ] || die "missing $SUM"
( cd "$(dirname "$PKG")" && sha256sum --quiet -c "$(basename "$SUM")" ) || die "checksum does not match: package damaged or altered"

VERSION="$(basename "$PKG" .tar.gz)"; VERSION="${VERSION#lb-}"
RELEASE="/opt/lb/releases/$VERSION"

if ! id lb >/dev/null 2>&1; then
    say "creating the 'lb' system user"
    useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin lb
fi

say "unpacking $VERSION"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
tar -C "$TMP" -xzf "$PKG"
install -d -m 755 "$RELEASE"
install -m 755 "$TMP/lb-$VERSION/lb" "$RELEASE/lb"
install -m 644 "$TMP/lb-$VERSION/deploy/lb.service" /etc/systemd/system/lb.service
# Updates from the panel: a root helper that checks main's signature first.
if [ -f "$TMP/lb-$VERSION/deploy/lb-self-update.sh" ]; then
    install -m 755 "$TMP/lb-$VERSION/deploy/lb-self-update.sh" /usr/local/sbin/lb-self-update
    install -m 644 "$TMP/lb-$VERSION/deploy/lb-update.path" /etc/systemd/system/lb-update.path
    install -m 644 "$TMP/lb-$VERSION/deploy/lb-update.service" /etc/systemd/system/lb-update.service
    UPDATE_HELPER=1
fi
PREV="$(readlink /opt/lb/current 2>/dev/null || true)"
ln -sfn "$RELEASE" /opt/lb/current.new && mv -T /opt/lb/current.new /opt/lb/current
ln -sf /opt/lb/current/lb /usr/local/sbin/lb

install -d -m 750 -o root -g lb /etc/lb
if [ ! -f /etc/lb/lb.toml ]; then
    [ -n "$CODE" ] && [ -n "$PUBLIC_URL" ] || die "first install needs the enrolment code and this LB's public address"
    say "enrolling with the main server"
    /opt/lb/current/lb --config /etc/lb/lb.toml enrol "$CODE" --public-url "$PUBLIC_URL" --key-file /etc/lb/key --listen 0.0.0.0:80
    chgrp lb /etc/lb/lb.toml && chmod 640 /etc/lb/lb.toml
    chown lb:lb /etc/lb/key && chmod 600 /etc/lb/key
fi

systemctl daemon-reload
systemctl enable lb >/dev/null 2>&1
[ -n "${UPDATE_HELPER:-}" ] && systemctl enable --now lb-update.path >/dev/null 2>&1
# Keep the version that was running, for "Roll back" in the panel.
[ -n "$PREV" ] && [ "$PREV" != "$RELEASE" ] && ln -sfn "$PREV" /opt/lb/previous
systemctl restart lb
sleep 2
if systemctl is-active --quiet lb; then
    say "load balancer running ($VERSION)"
    if [ -n "$PREV" ]; then echo "    previous version kept: $PREV"; fi
else
    journalctl -u lb -n 20 --no-pager
    die "the service did not start"
fi
exit 0
