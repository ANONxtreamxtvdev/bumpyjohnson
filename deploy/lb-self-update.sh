#!/bin/bash
# Runs as root when the load balancer leaves an update request
# (lb-update.path watches /var/lib/lb/update/request).
#
#   install: checks main's signature on the order with the certificate pinned
#            in /etc/lb/lb.toml (the lb user cannot change either), checks the
#            package checksum, installs it with its own lb-install.sh, and
#            waits for the new version to report healthy. If it does not, it
#            goes back to the version that was running.
#   rollback: switches to the version kept before the last update.
#
# Results go to /var/lib/lb/update/result for the load balancer to report.
set -uo pipefail
umask 077
# (The LB_TEST_* variables exist only for the project's own tests.)
DIR="${LB_TEST_DIR:-/var/lib/lb/update}"
REQ="$DIR/request"
CONF="${LB_TEST_CONF:-/etc/lb/lb.toml}"
OPT="${LB_TEST_OPT:-/opt/lb}"
SYSTEMCTL="${LB_TEST_SYSTEMCTL:-systemctl}"
HEALTH_SECS="${LB_TEST_HEALTH_SECS:-90}"

[ -f "$REQ" ] && [ ! -L "$REQ" ] || exit 0
REQUEST="$(head -c 4096 "$REQ")"
rm -f "$REQ"

result() {
    printf 'target=%s\nstate=%s\ndetail=%s\n' "$1" "$2" "$3" > "$DIR/.result.tmp"
    chown lb:lb "$DIR/.result.tmp" 2>/dev/null || true
    mv -f "$DIR/.result.tmp" "$DIR/result"
    logger -t lb-self-update "$1: $2 ${3:-}"
}
field() { printf '%s\n' "$REQUEST" | sed -n "s/^$1=//p" | head -1; }

switch_to() {  # switch_to <release dir>: make it current and restart
    ln -sfn "$1" "$OPT/current.new" && mv -T "$OPT/current.new" "$OPT/current"
    $SYSTEMCTL restart lb
}

case "$(printf '%s\n' "$REQUEST" | head -1)" in
rollback)
    PREV="$(readlink "$OPT/previous" 2>/dev/null || true)"
    CUR="$(readlink "$OPT/current" 2>/dev/null || true)"
    if [ -z "$PREV" ] || [ ! -x "$PREV/lb" ]; then
        result rollback failed "no previous version is kept on this load balancer"
        exit 0
    fi
    ln -sfn "$CUR" "$OPT/previous"
    # Write the result before restarting, so the restarted LB reports it.
    result rollback done "now on $(basename "$PREV")"
    switch_to "$PREV"
    exit 0
    ;;
install) ;;
*) logger -t lb-self-update "ignored an unknown request"; exit 0 ;;
esac

V="$(field version)"; SHA="$(field sha256)"; EXP="$(field expires)"; SIG="$(field signature)"
[[ "$V" =~ ^[0-9A-Za-z.+_-]{1,40}$ ]] || { result "?" failed "bad version in the request"; exit 0; }
[[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || { result "$V" failed "bad checksum in the request"; exit 0; }
[[ "$EXP" =~ ^[0-9]{1,12}$ ]] || { result "$V" failed "bad expiry in the request"; exit 0; }
[[ "$SIG" =~ ^[A-Za-z0-9+/=]{20,400}$ ]] || { result "$V" failed "the request is not signed"; exit 0; }
[ "$EXP" -gt "$(date +%s)" ] || { result "$V" failed "the update order expired"; exit 0; }
command -v openssl >/dev/null || { result "$V" failed "openssl is not installed"; exit 0; }

W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
PKG="lb-$V.tar.gz"
for f in "$PKG" main-cert.pem; do
    if [ ! -f "$DIR/$f" ] || [ -L "$DIR/$f" ]; then result "$V" failed "missing $f"; exit 0; fi
    cp "$DIR/$f" "$W/$f"
done

# 1. The certificate must be the one this LB pinned when it joined.
PIN="$(sed -n 's/^main_cert_sha256 *= *"\([0-9a-fA-F]*\)".*/\1/p' "$CONF" | head -1 | tr 'A-F' 'a-f')"
GOT="$(openssl x509 -in "$W/main-cert.pem" -outform der 2>/dev/null | sha256sum | cut -d' ' -f1)"
if [ -z "$PIN" ] || [ "$GOT" != "$PIN" ]; then
    result "$V" failed "the order's certificate is not this panel's"; exit 0
fi
# 2. Main's signature over exactly this version, checksum and expiry.
openssl x509 -in "$W/main-cert.pem" -pubkey -noout > "$W/pub.pem" 2>/dev/null
printf 'panel-lb-update\n%s\n%s\n%s\n' "$V" "$SHA" "$EXP" > "$W/payload"
printf '%s' "$SIG" | base64 -d > "$W/sig" 2>/dev/null
if ! openssl dgst -sha384 -verify "$W/pub.pem" -signature "$W/sig" "$W/payload" >/dev/null 2>&1 \
   && ! openssl dgst -sha256 -verify "$W/pub.pem" -signature "$W/sig" "$W/payload" >/dev/null 2>&1; then
    result "$V" failed "main's signature on the order does not check out"; exit 0
fi
# 3. The package is the one main signed.
echo "$SHA  $PKG" > "$W/$PKG.sha256"
( cd "$W" && sha256sum --quiet -c "$PKG.sha256" ) || { result "$V" failed "the package does not match the signed checksum"; exit 0; }
tar -C "$W" -xzf "$W/$PKG" "lb-$V/deploy/lb-install.sh" 2>/dev/null || { result "$V" failed "the package could not be unpacked"; exit 0; }

result "$V" installing ""
PREV="$(readlink "$OPT/current" 2>/dev/null || true)"
rm -f "$DIR/healthy"
if ! bash "$W/lb-$V/deploy/lb-install.sh" "$W/$PKG" > "$W/install.log" 2>&1; then
    WHY="$(grep -v '^==>' "$W/install.log" | tail -1 | tr -d '\r' | cut -c1-200)"
    if [ -n "$PREV" ] && [ "$(readlink "$OPT/current")" != "$PREV" ]; then switch_to "$PREV"; fi
    result "$V" rolled_back "the installer failed${WHY:+: $WHY}; back on $(basename "${PREV:-?}")"
    exit 0
fi
# 4. The new version must reach main (it writes the health mark after a heartbeat).
for _ in $(seq 1 "$HEALTH_SECS"); do
    if [ "$(cat "$DIR/healthy" 2>/dev/null)" = "$V" ]; then
        [ -n "$PREV" ] && [ "$PREV" != "$(readlink "$OPT/current")" ] && ln -sfn "$PREV" "$OPT/previous"
        rm -f "$DIR/$PKG" "$DIR/main-cert.pem"
        result "$V" done ""
        exit 0
    fi
    sleep 1
done
if [ -n "$PREV" ]; then
    result "$V" rolled_back "the new version did not reach the panel within $HEALTH_SECS seconds; back on $(basename "$PREV")"
    switch_to "$PREV"
else
    result "$V" failed "the new version did not reach the panel within $HEALTH_SECS seconds"
fi
rm -f "$DIR/$PKG"
exit 0
