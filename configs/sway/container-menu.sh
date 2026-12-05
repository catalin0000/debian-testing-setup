#!/usr/bin/env bash
set -euo pipefail

GOLDEN_CONTAINER="${GOLDEN_CONTAINER:-kali-golden}"
GOLDEN_VM="${GOLDEN_VM:-kali-golden-vm}"

json=""
if command -v incus >/dev/null 2>&1; then
    json="$(incus list --format json </dev/null 2>/dev/null || true)"
    if [[ -z "$json" ]] || ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$json"; then
        json="$(sudo -n incus list --format json </dev/null 2>/dev/null || true)"
    fi
fi

entries=""
if [[ -n "$json" ]] && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$json"; then
    entries="$(jq -r --arg g1 "$GOLDEN_CONTAINER" --arg g2 "$GOLDEN_VM" '
        [ .[] | select(.name != $g1 and .name != $g2) ]
        | sort_by((if .status == "Running" then 0 else 1 end), .name)
        | .[]
        | [
            .name,
            .status,
            ((.state.network // {} | to_entries | map(select(.key != "lo") | .value.addresses // []) | add // [] | map(select(.family == "inet") | .address) | .[0]) // "-")
          ]
        | @tsv
    ' <<<"$json")"
fi

if [[ -z "$entries" ]]; then
    if command -v notify-send >/dev/null 2>&1; then
        notify-send "Containers" "No containers found (create one with: container new <name>)"
    fi
    exit 0
fi

menu=""
while IFS=$'\t' read -r name status ip; do
    [[ -n "$name" ]] || continue
    if [[ "$status" == "Running" ]]; then
        meta="Running · ${ip}"
    else
        meta="$status"
    fi
    menu+="[${name}] Shell    (${meta})"$'\n'
    menu+="[${name}] Firefox  (${meta})"$'\n'
done <<<"$entries"

choice="$(printf '%s' "$menu" | wofi --dmenu --prompt "Container" || true)"
[[ -n "$choice" ]] || exit 0

if [[ "$choice" =~ ^\[([^]]+)\][[:space:]]+(Shell|Firefox) ]]; then
    target="${BASH_REMATCH[1]}"
    action="${BASH_REMATCH[2]}"
else
    exit 0
fi

case "$action" in
    Shell)
        exec alacritty -e container shell "$target"
        ;;
    Firefox)
        if incus info </dev/null >/dev/null 2>&1; then
            notify-send "Container GUI" "Launching Firefox in '${target}'..." 2>/dev/null || true
            nohup container gui "$target" firefox-esr >/tmp/container-gui-"$target".log 2>&1 </dev/null &
        else
            exec alacritty -e container gui "$target" firefox-esr
        fi
        ;;
esac
