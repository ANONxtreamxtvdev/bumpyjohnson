#!/bin/bash
# Runs as root when the panel asks for a firewall change (panel-firewall.path
# watches /var/lib/panel/firewall). Each request file holds one line:
#   allow <IP>    open the load-balancer port to that address
#   remove <IP>   close it again
# Only those two actions and a plain IP address are accepted; anything else
# is ignored. Nothing changes when ufw is not active.
set -uo pipefail
DIR=/var/lib/panel/firewall
CONF=/etc/panel/panel.toml

# The LB port from [lb_api] listen = "…:PORT" (8443 if not found).
PORT="$(awk '/^\[lb_api\]/{s=1;next} /^\[/{s=0} s && /^[[:space:]]*listen[[:space:]]*=/{print}' "$CONF" 2>/dev/null \
        | sed -n 's/.*:\([0-9]\{1,5\}\)".*/\1/p' | head -1)"
[ -n "$PORT" ] || PORT=8443

valid_ip() {
    local ip="$1"
    if [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
        for o in "${BASH_REMATCH[@]:1}"; do [ "$o" -le 255 ] || return 1; done
        return 0
    fi
    [[ "$ip" =~ ^[0-9a-fA-F:]{2,39}$ ]] && [[ "$ip" == *:* ]]
}

active=0
ufw status 2>/dev/null | grep -q '^Status: active' && active=1

for f in "$DIR"/*.req; do
    [ -e "$f" ] || continue
    if [ -L "$f" ] || [ ! -f "$f" ]; then rm -f "$f"; continue; fi
    read -r action ip < <(head -c 100 "$f")
    rm -f "$f"
    if ! valid_ip "${ip:-}"; then
        logger -t panel-firewall "ignored a request with a bad address"
        continue
    fi
    if [ "$active" -ne 1 ]; then
        logger -t panel-firewall "ufw is not active; nothing to change for $ip"
        continue
    fi
    case "$action" in
        allow)  ufw allow from "$ip" to any port "$PORT" proto tcp comment 'panel load balancer' >/dev/null \
                    && logger -t panel-firewall "opened port $PORT to $ip" ;;
        remove) ufw delete allow from "$ip" to any port "$PORT" proto tcp >/dev/null 2>&1 \
                    && logger -t panel-firewall "closed port $PORT to $ip" ;;
        *)      logger -t panel-firewall "ignored an unknown request" ;;
    esac
done
exit 0
