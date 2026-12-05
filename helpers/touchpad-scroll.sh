#!/usr/bin/env bash
set -euo pipefail

CONFIG="${SWAY_CONFIG:-$HOME/.config/sway/config}"

usage() {
    cat <<'EOF'
Usage: touchpad-scroll.sh [traditional|natural|toggle|status]

Switch Sway touchpad scrolling direction (Debian & Arch compatible):
  traditional | off | reverse  Fingers pull scrollbar down (natural_scroll disabled)
  natural     | on             Fingers pull content down (natural_scroll enabled)
  toggle                       Flip current setting (default if no arg given)
  status                       Show configured natural_scroll state
EOF
}

[[ -f "$CONFIG" ]] || { echo "Sway config not found: $CONFIG" >&2; exit 1; }

current_state() {
    awk '
        /^[[:space:]]*input[[:space:]]+"?type:touchpad"?[[:space:]]*\{/ { in_tp=1; next }
        in_tp && /\}/ { in_tp=0 }
        in_tp && /^[[:space:]]*natural_scroll[[:space:]]+/ { print $2; exit }
    ' "$CONFIG"
}

cur="$(current_state || true)"
[[ -n "$cur" ]] || cur="enabled"

cmd="${1:-toggle}"
case "$cmd" in
    status)
        echo "natural_scroll: $cur ($CONFIG)"
        exit 0
        ;;
    traditional|off|reverse|disabled) target="disabled" ;;
    natural|on|enabled)               target="enabled" ;;
    toggle)
        [[ "$cur" == "enabled" ]] && target="disabled" || target="enabled"
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        usage >&2
        exit 1
        ;;
esac

# Persist in ~/.config/sway/config
python3 - "$CONFIG" "$target" <<'PYEOF'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
target = sys.argv[2]
txt = p.read_text()

def repl(m):
    block = m.group(0)
    if re.search(r'(?m)^([ \t]*natural_scroll[ \t]+)(enabled|disabled)\b', block):
        return re.sub(r'(?m)^([ \t]*natural_scroll[ \t]+)(enabled|disabled)\b', rf'\g<1>{target}', block, count=1)
    return block.rstrip('}') + f"    natural_scroll {target}\n}}"

new_txt, n = re.subn(r'input\s+"?type:touchpad"?\s*\{[^}]*\}', repl, txt, count=1, flags=re.S)
if n == 0:
    new_txt = txt.rstrip() + f'\n\ninput "type:touchpad" {{\n    natural_scroll {target}\n}}\n'
p.write_text(new_txt)
PYEOF

# Apply immediately to running Sway session (if active)
if [[ -z "${SWAYSOCK:-}" ]]; then
    uid_num="$(id -u)"
    sway_pid="$(pgrep -x sway | head -n1 || true)"
    if [[ -n "$sway_pid" && -S "/run/user/${uid_num}/sway-ipc.${uid_num}.${sway_pid}.sock" ]]; then
        export SWAYSOCK="/run/user/${uid_num}/sway-ipc.${uid_num}.${sway_pid}.sock"
    fi
fi

if [[ -n "${SWAYSOCK:-}" && -S "${SWAYSOCK:-}" ]]; then
    swaymsg "input \"type:touchpad\" natural_scroll ${target}" >/dev/null 2>&1 || true
fi

if [[ "$target" == "disabled" ]]; then
    echo "Touchpad scrolling set to traditional (natural_scroll disabled: fingers move scrollbar)."
else
    echo "Touchpad scrolling set to natural (natural_scroll enabled: fingers move content)."
fi
