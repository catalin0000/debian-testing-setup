#!/usr/bin/env bash
set -euo pipefail

read -r -d '' tooltip <<'EOF' || true
<tt><b>Sway Keybindings (Win = Super)</b>

<b>Launch &amp; Session</b>
Win + Enter             Terminal (Alacritty)
Win + d / Shift + d     App launcher / run (Wofi)
Win + p                 Container menu (Shell / Firefox)
Win + Shift + p         VPN proxy shell menu (vpn-proxy)
Win + Shift + q         Kill focused window
Win + l                 Lock screen (swaylock)
Win + Shift + c         Reload Sway config
Win + Shift + e         Exit Sway prompt

<b>Focus &amp; Move</b>
Win + Arrows            Focus window
Win + Alt + h/j/k/l     Focus window (Vim)
Win + Shift + Arrows    Move window
Win + Alt+Shift + hjkl  Move window (Vim)

<b>Workspaces &amp; Layouts</b>
Win + 1..0              Switch to ws 1–10
Win + Shift + 1..0      Move window to ws 1–10
Win + Tab, 1..0         Switch to ws 11–20
Win + Tab, Shift+1..0   Move window to ws 11–20
Win + Ctrl + (Shift+)1..0 Direct ws 11–20
Win + b / Win + v       Split horiz / vert
Win + s / w / e         Stacking / tabbed / split
Win + f                 Toggle fullscreen
Win + Shift + Space     Toggle floating
Win + Space             Focus tiling / floating
Win + a                 Focus parent container
Win + Shift + - / Win+- Move to / toggle scratchpad
Win + r                 Resize mode (hjkl / Arrows)

<b>Screenshots &amp; Media</b>
Print                   Region crop &amp; edit (swappy)
Shift + Print           Full screen save &amp; copy
Ctrl + Print            Full screen edit (swappy)</tt>
EOF

jq -nc --arg text "" --arg tooltip "$tooltip" \
    '{text: $text, tooltip: $tooltip}'
