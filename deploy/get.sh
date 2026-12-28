#!/bin/bash
# One-line install or update from the newest GitHub release (betas included).
#
#   Main server:    curl -fsSL <raw link to this file> | sudo bash
#   Load balancer:  curl -fsSL <raw link to this file> | sudo bash -s -- lb '<code>' http://<this LB's address>
#   Update an LB:   curl -fsSL <raw link to this file> | sudo bash -s -- lb
#   A set version:  add  --version v0.1.0-beta.1  after "bash -s --"
#
# It downloads the package and its .sha256 into /root/panel-packages, then runs
# the package's own installer, which checks the checksum before anything else.
# On a server that already has the panel it runs the updater instead.
set -euo pipefail

REPO="ANONxtreamxtvdev/bumpyjohnson"
die() { echo "get: $*" >&2; exit 1; }
say() { echo "==> $*"; }

TAG=""
if [ "${1:-}" = "--version" ]; then TAG="${2:?--version needs a tag}"; shift 2; fi
ROLE="${1:-panel}"; shift || true
case "$ROLE" in panel|lb) ;; *) die "first argument: panel (default) or lb" ;; esac

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
command -v curl >/dev/null || die "curl is needed: apt install -y curl"

if [ -n "$TAG" ]; then
    API="https://api.github.com/repos/$REPO/releases/tags/$TAG"
else
    API="https://api.github.com/repos/$REPO/releases?per_page=1"
fi
say "finding the ${TAG:-newest} release"
URLS="$(curl -fsSL "$API" | grep -oE '"browser_download_url": *"[^"]+"' | sed -E 's/.*"(https[^"]+)"/\1/')" \
    || die "could not reach GitHub"
PKG_URL="$(printf '%s\n' "$URLS" | grep -E "/$ROLE-[^/]+\.tar\.gz$" | head -1)"
SUM_URL="$(printf '%s\n' "$URLS" | grep -E "/$ROLE-[^/]+\.tar\.gz\.sha256$" | head -1)"
[ -n "$PKG_URL" ] && [ -n "$SUM_URL" ] || die "no $ROLE package in that release"

DIR=/root/panel-packages
mkdir -p "$DIR" && cd "$DIR"
PKG="$(basename "$PKG_URL" | sed 's/%2B/+/g')"
say "downloading $PKG"
curl -fsSL -o "$PKG" "$PKG_URL"
curl -fsSL -o "$PKG.sha256" "$SUM_URL"
sha256sum --quiet -c "$PKG.sha256" || die "checksum does not match: download damaged, try again"
NAME="${PKG%.tar.gz}"

if [ "$ROLE" = panel ]; then
    if command -v panel-update >/dev/null && [ -d /opt/panel/current ]; then
        say "the panel is already installed: updating"
        exec panel-update "$DIR/$PKG"
    fi
    tar -xzf "$PKG" --strip-components=2 "$NAME/deploy/install.sh"
    exec bash install.sh "$DIR/$PKG"
else
    rm -rf "$NAME" && tar -xzf "$PKG"
    exec bash "$NAME/deploy/lb-install.sh" "$DIR/$PKG" "$@"
fi
