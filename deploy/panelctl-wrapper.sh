#!/bin/sh
# /usr/local/bin/panelctl: runs the panel's admin tool as the `panel` system
# user (which owns the database), recording who really ran it in the audit log.
set -eu
if [ "$(id -u)" -ne 0 ]; then
    echo "panelctl must be run as root (or with sudo)" >&2
    exit 1
fi
WHO="${SUDO_USER:-$(logname 2>/dev/null || echo root)}"
exec runuser -u panel -- env SUDO_USER="$WHO" PANEL_CONFIG=/etc/panel/panel.toml /opt/panel/current/panelctl "$@"
