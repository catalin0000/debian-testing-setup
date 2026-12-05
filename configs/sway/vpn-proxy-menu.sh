#!/usr/bin/env bash
set -euo pipefail

RUN_ROOT="/run/vpn-proxy"

menu=""
shopt -s nullglob
for d in "${RUN_ROOT}"/*; do
    [[ -f "${d}/meta" && -f "${d}/socat.pid" ]] || continue
    pid="$(<"${d}/socat.pid")"
    [[ -n "$pid" && -d "/proc/$pid" ]] || continue

    PORT="" TYPE="" CONFIG="" TUN_IF="" TUN_IP=""
    # shellcheck disable=SC1090
    source "${d}/meta"
    [[ -n "$PORT" ]] || continue

    exit_ip=""
    [[ -f "${d}/exit_ip" ]] && exit_ip="$(<"${d}/exit_ip")"

    details="${TYPE:-vpn}"
    [[ -n "$TUN_IF" ]] && details+=" · ${TUN_IF}"
    [[ -n "$CONFIG" ]] && details+=" · $(basename "$CONFIG")"
    [[ -n "$exit_ip" ]] && details+=" · Exit: ${exit_ip}"

    menu+="[:${PORT}] Shell  (${details})"$'\n'
done
shopt -u nullglob

if [[ -z "$menu" ]]; then
    if command -v notify-send >/dev/null 2>&1; then
        notify-send "VPN Proxy" "No active VPN proxies (start one with: sudo vpn-proxy up <config>)"
    fi
    exit 0
fi

choice="$(printf '%s' "$menu" | wofi --dmenu --prompt "VPN Proxy Shell" || true)"
[[ -n "$choice" ]] || exit 0

if [[ "$choice" =~ ^\[:([0-9]+)\] ]]; then
    port="${BASH_REMATCH[1]}"
else
    exit 0
fi

exec alacritty --class "vpn-proxy-${port}" -e vpn-proxy shell "$port"
