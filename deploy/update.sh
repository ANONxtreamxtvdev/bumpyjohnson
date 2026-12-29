#!/bin/bash
# Updates the panel to a new release, or goes back to the previous one.
#
#   sudo panel-update panel-<version>.tar.gz    install a new release
#   sudo panel-update --rollback                switch back to the previous release
#   sudo panel-update --status                  show installed releases
#
# Before switching, the database is backed up to /var/backups/panel. If the
# new release does not start, the previous one is put back automatically.
set -euo pipefail

die() { echo "panel-update: $*" >&2; exit 1; }
say() { echo "==> $*"; }
[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"

current() { basename "$(readlink -f /opt/panel/current)"; }
previous() {
    ls -1t /opt/panel/releases | grep -vx "$(current)" | grep -v '\.tmp$' | head -1
}
healthy() {
    for _ in $(seq 1 30); do
        [ "$(curl -fsS http://127.0.0.1:8080/healthz 2>/dev/null)" = "ok" ] && return 0
        sleep 1
    done
    return 1
}
switch_to() {
    ln -sfn "/opt/panel/releases/$1" /opt/panel/current
    install -m 644 "/opt/panel/releases/$1/deploy/panel.service" /etc/systemd/system/panel.service
    systemctl daemon-reload
    systemctl restart panel
}
backup_db() {
    local f="/var/backups/panel/panel-$(date -u +%Y%m%d-%H%M%S)-before-$1.sql.gz"
    say "backing up the database to $f"
    runuser -u postgres -- pg_dump --format=plain panel | gzip > "$f"
    chmod 600 "$f"
    # Keep the 10 newest backups.
    ls -1t /var/backups/panel/panel-*.sql.gz 2>/dev/null | tail -n +11 | xargs -r rm -f
}

case "${1:-}" in
    --status)
        echo "running:  $(current)"
        echo "releases: $(ls -1t /opt/panel/releases | tr '\n' ' ')"
        echo "backups:  $(ls -1t /var/backups/panel 2>/dev/null | head -3 | tr '\n' ' ')"
        exit 0
        ;;
    --rollback)
        PREV="$(previous)"
        [ -n "$PREV" ] || die "no previous release to go back to"
        say "switching from $(current) back to $PREV"
        echo "    note: database changes made by the newer release stay; if needed,"
        echo "    restore the backup taken before the update from /var/backups/panel."
        switch_to "$PREV"
        healthy || die "$PREV did not start either; see: journalctl -u panel -n 50"
        say "running $PREV"
        exit 0
        ;;
    ""|-*) die "usage: panel-update panel-<version>.tar.gz | --rollback | --status" ;;
esac

PKG="$1"
[ -f "$PKG" ] || die "no such file: $PKG"
[ -f "$PKG.sha256" ] || die "missing $PKG.sha256"
say "checking the package checksum"
( cd "$(dirname "$PKG")" && sha256sum --quiet -c "$(basename "$PKG").sha256" ) || die "checksum does not match: package damaged or altered"

VERSION="$(basename "$PKG" .tar.gz)"
VERSION="${VERSION#panel-}"
OLD="$(current)"
[ "$VERSION" != "$OLD" ] || die "$VERSION is already running"
RELEASE="/opt/panel/releases/$VERSION"

say "unpacking $VERSION"
rm -rf "$RELEASE.tmp" "$RELEASE"
mkdir -p "$RELEASE.tmp"
tar -xzf "$PKG" -C "$RELEASE.tmp" --strip-components=1 --no-same-owner
mv "$RELEASE.tmp" "$RELEASE"
chown -R root:root "$RELEASE"

backup_db "$VERSION"

say "switching $OLD -> $VERSION"
install -m 755 "$RELEASE/deploy/panelctl-wrapper.sh" /usr/local/bin/panelctl
install -m 755 "$RELEASE/deploy/update.sh" /usr/local/sbin/panel-update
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
switch_to "$VERSION"
if healthy; then
    say "running $VERSION (previous: $OLD; undo with: panel-update --rollback)"
    # Keep the 3 newest releases.
    ls -1t /opt/panel/releases | tail -n +4 | while read -r r; do rm -rf "/opt/panel/releases/$r"; done
else
    journalctl -u panel -n 30 --no-pager || true
    say "$VERSION did not start: going back to $OLD"
    switch_to "$OLD"
    healthy && die "update failed; $OLD is running again" || die "update failed and $OLD did not restart; see journalctl -u panel"
fi
