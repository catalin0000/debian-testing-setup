#!/usr/bin/env bash
set -euo pipefail

if ! command -v incus >/dev/null 2>&1; then
    jq -nc '{text: ""}'
    exit 0
fi

json=""
if ! json="$(incus list --format json 2>/dev/null)" || ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$json"; then
    if ! json="$(sudo -n incus list --format json 2>/dev/null)" || ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$json"; then
        jq -nc '{text: " ?", tooltip: "Incus unavailable (re-login if recently added to incus-admin)", class: "idle"}'
        exit 0
    fi
fi

running_count="$(jq '[.[] | select(.status == "Running")] | length' <<<"$json")"

if [[ "$running_count" -eq 0 ]]; then
    jq -nc '{text: " 0", tooltip: "No running Incus instances\nClick to list all instances", class: "idle"}'
    exit 0
fi

details="$(jq -r '
    .[]
    | select(.status == "Running")
    | [
        .name,
        .type,
        ((.state.network // {} | to_entries | map(select(.key != "lo") | .value.addresses // []) | add // [] | map(select(.family == "inet") | .address) | .[0]) // "no IP")
      ]
    | "\(.[0]) (\(.[1])) — \(.[2])"
' <<<"$json")"

tooltip="Running Incus instances: ${running_count}"$'\n'"${details}"$'\n'"Click to list all instances"
jq -nc --arg text " ${running_count}" --arg tooltip "$tooltip" --arg class "active" \
    '{text: $text, tooltip: $tooltip, class: $class}'
