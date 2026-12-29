#!/bin/bash
# Installs this machine as load balancer "@NAME@" for the panel at @BASE@.
# This link works once and expires at @EXPIRES@ UTC.
#
# It installs curl, ffmpeg and ufw, downloads the load-balancer program from
# the panel (checking its checksum), joins the panel, and turns the firewall
# on with only SSH and port 80 (viewers) open.
#
# Everything is inside main() so nothing runs before the whole script has
# arrived (it is usually piped from curl).
set -euo pipefail

BASE='@BASE@'
TOKEN='@TOKEN@'
VERSION='@VERSION@'
SHA='@SHA@'
CODE='@CODE@'
PUBLIC_URL='@PUBLIC_URL@'
NAME='@NAME@'

say() { echo "==> $*"; }
report() {
    curl -fsS -m 10 -X POST -H 'content-type: text/plain' --data-binary "$2" \
        "$BASE/install-lb/$TOKEN/$1" >/dev/null 2>&1 || true
}
fail() {
    echo "lb-setup: $*" >&2
    report failed "$*"
    exit 1
}

main() {
    [ "$(id -u)" -eq 0 ] || fail "run as root (sudo)"
    # Read the OS in a subshell: /etc/os-release also sets VERSION and NAME,
    # which would overwrite this script's own.
    OS="$(. /etc/os-release && echo "$ID:$VERSION_ID")"
    case "$OS" in
        ubuntu:24.04|debian:12) ;;
        *) fail "supported: Ubuntu 24.04 or Debian 12 (this is $(. /etc/os-release && echo "$PRETTY_NAME"))" ;;
    esac
    report progress "started"

    export DEBIAN_FRONTEND=noninteractive
    say "updating the package lists"
    apt-get update -qq </dev/null || fail "apt-get update failed"
    say "installing curl, ffmpeg and the firewall (a few minutes on a new server)"
    apt-get install -y -qq curl ca-certificates openssl ffmpeg ufw </dev/null >/dev/null || fail "installing packages failed"

    W="$(mktemp -d)"
    trap 'rm -rf "$W"' EXIT
    PKG="$W/lb-$VERSION.tar.gz"
    say "downloading the load balancer $VERSION from the panel"
    curl -fsS --retry 3 -o "$PKG" "$BASE/install-lb/$TOKEN/package" || fail "download failed"
    echo "$SHA  lb-$VERSION.tar.gz" > "$PKG.sha256"
    tar -C "$W" -xzf "$PKG" || fail "the package could not be unpacked"
    report progress "installing"
    set +e
    bash "$W/lb-$VERSION/deploy/lb-install.sh" "$PKG" "$CODE" "$PUBLIC_URL" </dev/null 2>&1 | tee "$W/install.log"
    rc=${PIPESTATUS[0]}
    set -e
    if [ "$rc" -ne 0 ]; then
        fail "the load-balancer installer failed: $(grep -v '^==>' "$W/install.log" | tail -n 3 | tr '\n' ' ' | cut -c1-250)"
    fi

    say "turning on the firewall: SSH and port 80 (viewers) only"
    # Keep every port sshd listens on (and the one this session uses) open,
    # so the server cannot be locked out.
    PORTS="$(ss -Htlnp 2>/dev/null | awk '/"sshd"/ {n=split($4,a,":"); print a[n]}' | sort -u)"
    if [ -n "${SSH_CONNECTION:-}" ]; then PORTS="$PORTS $(echo "$SSH_CONNECTION" | awk '{print $4}')"; fi
    [ -n "$(echo $PORTS)" ] || PORTS=22
    for p in $PORTS; do ufw allow "$p/tcp" >/dev/null; done
    ufw allow 80/tcp >/dev/null
    ufw --force enable >/dev/null
    echo "    open: $(echo $PORTS | tr ' ' '\n' | sort -un | tr '\n' ' ')80"

    report done "ok"
    say "finished: $NAME is installed and has joined the panel"
}

main "$@"
