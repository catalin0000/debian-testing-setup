#!/usr/bin/env bash
set -euo pipefail

RUN_ROOT="/run/vpn-proxy"

ports=()
tooltip=""

shopt -s nullglob
for d in "${RUN_ROOT}"/*; do
    [[ -f "${d}/meta" && -f "${d}/socat.pid" ]] || continue
    pid="$(<"${d}/socat.pid")"
    [[ -n "$pid" && -d "/proc/$pid" ]] || continue

    PORT="" TYPE="" CONFIG="" TUN_IF="" TUN_IP="" TUN_V6=""
    # shellcheck disable=SC1090
    source "${d}/meta"
    [[ -n "$PORT" ]] || continue

    exit_ip=""
    [[ -f "${d}/exit_ip" ]] && exit_ip="$(<"${d}/exit_ip")"

    ports+=(":${PORT}")
    [[ -n "$tooltip" ]] && tooltip+=$'\n\n'
    tooltip+="VPN Proxy 127.0.0.1:${PORT} (${TYPE:-vpn}${TUN_IF:+ | ${TUN_IF}})"
    tooltip+=$'\n'"Tunnel IP: ${TUN_IP:-unknown}"
    [[ -n "$TUN_V6" ]] && tooltip+=$'\n'"Tunnel IPv6: ${TUN_V6}"
    [[ -n "$exit_ip" ]] && tooltip+=$'\n'"Exit IP: ${exit_ip}"
    [[ -n "$CONFIG" ]] && tooltip+=$'\n'"Config: $(basename "$CONFIG")"
done
shopt -u nullglob

if [[ ${#ports[@]} -eq 0 ]]; then
    jq -nc '{text: ""}'
    exit 0
fi

joined="$(IFS=', '; echo "${ports[*]}")"
tooltip+=$'\n\n'"Click (or Win+Shift+p): open shell via vpn-proxy"
jq -nc --arg text " vpn-proxy ${joined}" --arg tooltip "$tooltip" --arg class "connected" \
    '{text: $text, tooltip: $tooltip, class: $class}'
