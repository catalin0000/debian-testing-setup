#!/usr/bin/env bash
set -euo pipefail

STATE_FILE="${XDG_RUNTIME_DIR:-/tmp}/waybar-net-mode"

if [[ "${1:-}" == "--toggle" ]]; then
    cur="v4"
    [[ -f "$STATE_FILE" ]] && cur="$(<"$STATE_FILE")"
    if [[ "$cur" == "v4" ]]; then
        printf 'v6\n' > "$STATE_FILE"
    else
        printf 'v4\n' > "$STATE_FILE"
    fi
    pkill -RTMIN+8 waybar 2>/dev/null || true
    exit 0
fi

mode="v4"
if [[ -f "$STATE_FILE" ]]; then
    raw_mode="$(<"$STATE_FILE")"
    [[ "$raw_mode" == "v6" ]] && mode="v6"
fi

iface="$(ip -o -4 route show to default 2>/dev/null | awk '{print $5; exit}')"
if [[ -z "$iface" ]]; then
    iface="$(ip -o -6 route show to default 2>/dev/null | awk '{print $5; exit}')"
fi
if [[ -z "$iface" ]]; then
    iface="$(ip -o link show up 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | grep -Ev '^(lo|incusbr|veth|docker|virbr|br-|br[0-9]|tun|tap|wg|tailscale|mullvad|proton)' | head -n1 || true)"
fi

if [[ -z "$iface" ]]; then
    jq -nc '{text: "⚠ disconnected", tooltip: "No active network interface", class: "disconnected"}'
    exit 0
fi

ip4="$(ip -4 -o addr show dev "$iface" scope global 2>/dev/null | awk '{print $4; exit}')"
ip6="$(ip -6 -o addr show dev "$iface" scope global 2>/dev/null | awk '!/temporary|deprecated|tentative/ {print $4; exit}')"
[[ -z "$ip6" ]] && ip6="$(ip -6 -o addr show dev "$iface" scope global 2>/dev/null | awk '{print $4; exit}')"
[[ -z "$ip6" ]] && ip6="$(ip -6 -o addr show dev "$iface" scope link 2>/dev/null | awk '{print $4; exit}')"

ip6_addr="${ip6%%/*}"

if [[ -d "/sys/class/net/$iface/wireless" || -e "/sys/class/net/$iface/phy80211" ]]; then
    icon=""
    label="$(iwgetid -r "$iface" 2>/dev/null || true)"
    if [[ -z "$label" ]] && command -v nmcli >/dev/null 2>&1; then
        label="$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}')"
    fi
    [[ -z "$label" ]] && label="$iface"
else
    icon=""
    label="$iface"
fi

class="connected"
if [[ "$mode" == "v6" ]]; then
    if [[ -n "$ip6_addr" ]]; then
        shown="$ip6_addr"
    elif [[ -n "$ip4" ]]; then
        shown="$ip4 (v4)"
    else
        shown="(no IP)"
        class="disconnected"
    fi
else
    if [[ -n "$ip4" ]]; then
        shown="$ip4"
    elif [[ -n "$ip6_addr" ]]; then
        shown="$ip6_addr (v6)"
    else
        shown="(no IP)"
        class="disconnected"
    fi
fi

gw4="$(ip -4 route show default dev "$iface" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
gw6="$(ip -6 route show default dev "$iface" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"

tooltip="${iface} (${mode^^})"
tooltip+=$'\n'"IPv4: ${ip4:-none}"
[[ -n "$gw4" ]] && tooltip+=" (GW $gw4)"
tooltip+=$'\n'"IPv6: ${ip6:-none}"
[[ -n "$gw6" ]] && tooltip+=" (GW $gw6)"
tooltip+=$'\n'"Click to switch IPv4/IPv6"

jq -nc --arg text "$icon  $label $shown" --arg tooltip "$tooltip" --arg class "$class" \
    '{text: $text, tooltip: $tooltip, class: $class}'
