#!/usr/bin/env bash
set -euo pipefail

DEFAULT_REPO="https://github.com/catalin0000/backgrounds"
DEFAULT_DIR="${HOME}/Pictures/backgrounds"
DEFAULT_INTERVAL="1h"

SWAY_DIR="${HOME}/.config/sway"
SWAY_CONFIG="${SWAY_CONFIG:-${SWAY_DIR}/config}"
CONF_FILE="${SWAY_DIR}/wallpapers.conf"
ROTATE_SCRIPT="${SWAY_DIR}/rotate-wallpaper.sh"
CURRENT_LINK="${SWAY_DIR}/wallpaper-current"
SYSTEMD_USER_DIR="${HOME}/.config/systemd/user"
SERVICE_FILE="${SYSTEMD_USER_DIR}/sway-wallpaper.service"
TIMER_FILE="${SYSTEMD_USER_DIR}/sway-wallpaper.timer"

log()  { printf '\033[1;34m[setup-wallpapers]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[setup-wallpapers]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[setup-wallpapers] Error:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: setup-wallpapers.sh [options]

Configure a Git repository of PNG/JPG wallpapers for Sway with automatic rotation.

Options:
  --repo <url>        Git repository URL (default prompt: ${DEFAULT_REPO})
  --dir <path>        Where to clone the repository (default prompt: ~/Pictures/backgrounds)
  --interval <time>   Rotation interval for systemd timer (default: ${DEFAULT_INTERVAL})
  -y, --yes           Non-interactive: use defaults or provided flags without prompting
  --next              Rotate immediately to the next wallpaper using current config
  --pull              Pull latest changes from the configured repo and rotate wallpaper
  --status            Show configured repo, clone path, image count, and timer status
  --restore           Disable rotation timer and restore ~/.config/sway/wallpaper.png
  -h, --help          Show this help message
EOF
}

expand_path() {
    local p="$1"
    case "$p" in
        "~")   printf '%s\n' "$HOME" ;;
        "~/"*) printf '%s/%s\n' "$HOME" "${p#~/}" ;;
        *)     printf '%s\n' "$p" ;;
    esac
}

resolve_sway_ipc() {
    local uid_num sway_pid sock
    uid_num="$(id -u)"
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${uid_num}}"
    if [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
        local w
        w="$(ls "${XDG_RUNTIME_DIR}"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -n1 || true)"
        [[ -n "$w" ]] && export WAYLAND_DISPLAY="$(basename "$w")"
    fi
    if [[ -z "${SWAYSOCK:-}" || ! -S "${SWAYSOCK:-}" ]]; then
        sway_pid="$(pgrep -u "$uid_num" -x sway | head -n1 || true)"
        sock="${XDG_RUNTIME_DIR}/sway-ipc.${uid_num}.${sway_pid}.sock"
        if [[ -n "$sway_pid" && -S "$sock" ]]; then
            export SWAYSOCK="$sock"
        fi
    fi
}

update_sway_config_bg() {
    local bg_target="$1"
    [[ -f "$SWAY_CONFIG" ]] || { warn "Sway config not found at $SWAY_CONFIG (skipping config edit)."; return 0; }
    python3 - "$SWAY_CONFIG" "$bg_target" <<'PYEOF'
import pathlib, re, sys

cfg_path = pathlib.Path(sys.argv[1])
bg_target = sys.argv[2]
txt = cfg_path.read_text()
replacement = f"output * bg {bg_target} fill"

new_txt, n = re.subn(r'(?m)^[ \t]*output[ \t]+\*[ \t]+bg[ \t]+.*$', replacement, txt, count=1)
if n == 0:
    new_txt = replacement + "\n" + txt
cfg_path.write_text(new_txt)
PYEOF
}

find_img_dir() {
    local repo_dir="$1"
    if [[ -d "${repo_dir}/Pictures" ]] && find "${repo_dir}/Pictures" -maxdepth 3 -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) -print -quit | grep -q .; then
        printf '%s\n' "${repo_dir}/Pictures"
    else
        printf '%s\n' "$repo_dir"
    fi
}

install_rotator_script() {
    mkdir -p "$SWAY_DIR"
    cat <<'EOF' > "$ROTATE_SCRIPT"
#!/usr/bin/env bash
set -euo pipefail

SWAY_DIR="${HOME}/.config/sway"
CONF_FILE="${SWAY_DIR}/wallpapers.conf"
CURRENT_LINK="${SWAY_DIR}/wallpaper-current"

[[ -f "$CONF_FILE" ]] || exit 0
# shellcheck disable=SC1090
source "$CONF_FILE"

IMG_DIR="${WALLPAPER_IMG_DIR:-}"
if [[ -z "$IMG_DIR" || ! -d "$IMG_DIR" ]]; then
    if [[ -n "${WALLPAPER_REPO_DIR:-}" && -d "${WALLPAPER_REPO_DIR}/Pictures" ]]; then
        IMG_DIR="${WALLPAPER_REPO_DIR}/Pictures"
    elif [[ -n "${WALLPAPER_REPO_DIR:-}" && -d "${WALLPAPER_REPO_DIR}" ]]; then
        IMG_DIR="${WALLPAPER_REPO_DIR}"
    else
        exit 0
    fi
fi

mapfile -d '' -t IMAGES < <(
    find "$IMG_DIR" -not -path '*/.git/*' -type f \
        \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) \
        -print0 | sort -z
)

COUNT=${#IMAGES[@]}
[[ "$COUNT" -gt 0 ]] || exit 0

CURRENT_REAL=""
if [[ -L "$CURRENT_LINK" || -e "$CURRENT_LINK" ]]; then
    CURRENT_REAL="$(readlink -f "$CURRENT_LINK" 2>/dev/null || true)"
fi

CANDIDATES=()
if [[ "$COUNT" -gt 1 && -n "$CURRENT_REAL" ]]; then
    for img in "${IMAGES[@]}"; do
        if [[ "$(readlink -f "$img" 2>/dev/null || printf '%s' "$img")" != "$CURRENT_REAL" ]]; then
            CANDIDATES+=("$img")
        fi
    done
fi
[[ ${#CANDIDATES[@]} -gt 0 ]] || CANDIDATES=("${IMAGES[@]}")

CHOSEN="${CANDIDATES[$((RANDOM % ${#CANDIDATES[@]}))]}"
ln -sfn "$CHOSEN" "$CURRENT_LINK"

UID_NUM="$(id -u)"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_NUM}}"
if [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
    w="$(ls "${XDG_RUNTIME_DIR}"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -n1 || true)"
    [[ -n "$w" ]] && export WAYLAND_DISPLAY="$(basename "$w")"
fi
if [[ -z "${SWAYSOCK:-}" || ! -S "${SWAYSOCK:-}" ]]; then
    sway_pid="$(pgrep -u "$UID_NUM" -x sway | head -n1 || true)"
    sock="${XDG_RUNTIME_DIR}/sway-ipc.${uid_num:-$UID_NUM}.${sway_pid}.sock"
    if [[ -n "$sway_pid" && -S "$sock" ]]; then
        export SWAYSOCK="$sock"
    fi
fi

if [[ -n "${SWAYSOCK:-}" && -S "${SWAYSOCK:-}" ]]; then
    escaped="${CHOSEN//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    swaymsg "output * bg \"${escaped}\" fill" >/dev/null 2>&1 || true
fi
EOF
    chmod 0755 "$ROTATE_SCRIPT"
}

install_systemd_timer() {
    local interval="$1"
    mkdir -p "$SYSTEMD_USER_DIR"

    cat <<EOF > "$SERVICE_FILE"
[Unit]
Description=Rotate Sway wallpaper from background repository
After=graphical-session.target

[Service]
Type=oneshot
ExecStart=%h/.config/sway/rotate-wallpaper.sh
EOF

    cat <<EOF > "$TIMER_FILE"
[Unit]
Description=Rotate Sway wallpaper every ${interval}

[Timer]
OnStartupSec=15s
OnUnitActiveSec=${interval}
AccuracySec=1m

[Install]
WantedBy=timers.target
EOF

    if systemctl --user status >/dev/null 2>&1; then
        systemctl --user daemon-reload
        systemctl --user enable --now sway-wallpaper.timer
    else
        warn "systemd user session not active right now; run 'systemctl --user enable --now sway-wallpaper.timer' inside your Sway session."
    fi
}

cmd_status() {
    if [[ -f "$CONF_FILE" ]]; then
        # shellcheck disable=SC1090
        source "$CONF_FILE"
        local count=0
        if [[ -n "${WALLPAPER_IMG_DIR:-}" && -d "$WALLPAPER_IMG_DIR" ]]; then
            count="$(find "$WALLPAPER_IMG_DIR" -not -path '*/.git/*' -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) | wc -l)"
        fi
        printf 'Repo:      %s\n' "${WALLPAPER_REPO:-unknown}"
        printf 'Clone dir: %s\n' "${WALLPAPER_REPO_DIR:-unknown}"
        printf 'Image dir: %s (%s images)\n' "${WALLPAPER_IMG_DIR:-unknown}" "$count"
        printf 'Interval:  %s\n' "${WALLPAPER_INTERVAL:-unknown}"
    else
        echo "Wallpapers repo not configured yet ($CONF_FILE missing)."
    fi
    if [[ -L "$CURRENT_LINK" ]]; then
        printf 'Current:   %s\n' "$(readlink -f "$CURRENT_LINK" 2>/dev/null || readlink "$CURRENT_LINK")"
    fi
    if systemctl --user status >/dev/null 2>&1; then
        systemctl --user list-timers sway-wallpaper.timer --no-pager 2>/dev/null || true
    fi
}

cmd_restore() {
    if systemctl --user status >/dev/null 2>&1; then
        systemctl --user disable --now sway-wallpaper.timer 2>/dev/null || true
    fi
    rm -f "$TIMER_FILE" "$SERVICE_FILE" "$CURRENT_LINK" "$CONF_FILE"
    systemctl --user daemon-reload 2>/dev/null || true

    local fallback="~/.config/sway/wallpaper.png"
    update_sway_config_bg "$fallback"
    resolve_sway_ipc
    if [[ -n "${SWAYSOCK:-}" && -S "${SWAYSOCK:-}" && -f "${SWAY_DIR}/wallpaper.png" ]]; then
        swaymsg "output * bg \"${SWAY_DIR}/wallpaper.png\" fill" >/dev/null 2>&1 || true
    fi
    log "Restored default Sway wallpaper (${fallback}) and disabled rotation timer."
}

ACTION="setup"
REPO_URL=""
CLONE_DIR=""
INTERVAL="$DEFAULT_INTERVAL"
YES=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo)     REPO_URL="${2:-}"; shift ;;
        --dir)      CLONE_DIR="${2:-}"; shift ;;
        --interval) INTERVAL="${2:-}"; shift ;;
        -y|--yes)   YES=1 ;;
        --next)     ACTION="next" ;;
        --pull)     ACTION="pull" ;;
        --status)   ACTION="status" ;;
        --restore)  ACTION="restore" ;;
        -h|--help)  usage; exit 0 ;;
        *)          die "Unknown option: $1 (see --help)" ;;
    esac
    shift
done

case "$ACTION" in
    status)
        cmd_status
        exit 0
        ;;
    restore)
        cmd_restore
        exit 0
        ;;
    next)
        [[ -x "$ROTATE_SCRIPT" ]] || die "Rotator script not found ($ROTATE_SCRIPT). Run setup-wallpapers.sh first."
        "$ROTATE_SCRIPT"
        [[ -L "$CURRENT_LINK" ]] && log "Wallpaper changed to: $(readlink -f "$CURRENT_LINK")"
        exit 0
        ;;
    pull)
        [[ -f "$CONF_FILE" ]] || die "Config not found ($CONF_FILE). Run setup-wallpapers.sh first."
        # shellcheck disable=SC1090
        source "$CONF_FILE"
        [[ -d "${WALLPAPER_REPO_DIR:-}/.git" ]] || die "Not a git repository: ${WALLPAPER_REPO_DIR:-unset}"
        log "Pulling latest wallpapers in $WALLPAPER_REPO_DIR..."
        git -C "$WALLPAPER_REPO_DIR" pull --ff-only
        WALLPAPER_IMG_DIR="$(find_img_dir "$WALLPAPER_REPO_DIR")"
        cat <<EOF > "$CONF_FILE"
WALLPAPER_REPO=$(printf '%q' "${WALLPAPER_REPO:-}")
WALLPAPER_REPO_DIR=$(printf '%q' "$WALLPAPER_REPO_DIR")
WALLPAPER_IMG_DIR=$(printf '%q' "$WALLPAPER_IMG_DIR")
WALLPAPER_INTERVAL=$(printf '%q' "${WALLPAPER_INTERVAL:-1h}")
EOF
        "$ROTATE_SCRIPT"
        [[ -L "$CURRENT_LINK" ]] && log "Updated & applied: $(readlink -f "$CURRENT_LINK")"
        exit 0
        ;;
esac

command -v git >/dev/null 2>&1 || die "git is not installed."

if [[ -z "$REPO_URL" ]]; then
    if [[ "$YES" -eq 1 ]]; then
        REPO_URL="$DEFAULT_REPO"
    else
        read -r -p "Wallpaper Git repo URL [${DEFAULT_REPO}]: " input_repo
        REPO_URL="${input_repo:-$DEFAULT_REPO}"
    fi
fi

if [[ -z "$CLONE_DIR" ]]; then
    if [[ "$YES" -eq 1 ]]; then
        CLONE_DIR="$DEFAULT_DIR"
    else
        read -r -p "Clone destination [~/Pictures/backgrounds]: " input_dir
        CLONE_DIR="${input_dir:-$DEFAULT_DIR}"
    fi
fi

CLONE_DIR="$(expand_path "$CLONE_DIR")"

if [[ -d "${CLONE_DIR}/.git" ]]; then
    cur_origin="$(git -C "$CLONE_DIR" remote get-url origin 2>/dev/null || true)"
    if [[ -n "$cur_origin" && "$cur_origin" != "$REPO_URL" ]]; then
        warn "Existing repo at $CLONE_DIR has origin: $cur_origin"
        if [[ "$YES" -eq 0 ]]; then
            read -r -p "Switch remote origin to '$REPO_URL' and pull? [y/N]: " switch_ans
            if [[ "$switch_ans" =~ ^[Yy]$ ]]; then
                git -C "$CLONE_DIR" remote set-url origin "$REPO_URL"
            fi
        fi
    fi
    do_pull=1
    if [[ "$YES" -eq 0 ]]; then
        read -r -p "Directory '$CLONE_DIR' already exists. Pull latest changes? [Y/n]: " pull_ans
        [[ "$pull_ans" =~ ^[Nn]$ ]] && do_pull=0
    fi
    if [[ "$do_pull" -eq 1 ]]; then
        log "Pulling latest wallpapers in $CLONE_DIR..."
        git -C "$CLONE_DIR" pull --ff-only
    fi
elif [[ -e "$CLONE_DIR" ]] && [[ -n "$(ls -A "$CLONE_DIR" 2>/dev/null || true)" ]]; then
    die "Destination exists and is not an empty directory or git repo: $CLONE_DIR"
else
    mkdir -p "$(dirname "$CLONE_DIR")"
    log "Cloning $REPO_URL -> $CLONE_DIR..."
    git clone "$REPO_URL" "$CLONE_DIR"
fi

IMG_DIR="$(find_img_dir "$CLONE_DIR")"
IMG_COUNT="$(find "$IMG_DIR" -not -path '*/.git/*' -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) | wc -l)"
[[ "$IMG_COUNT" -gt 0 ]] || die "No .png/.jpg/.jpeg/.webp files found under $IMG_DIR"
log "Found ${IMG_COUNT} wallpaper(s) in $IMG_DIR"

mkdir -p "$SWAY_DIR"
cat <<EOF > "$CONF_FILE"
WALLPAPER_REPO=$(printf '%q' "$REPO_URL")
WALLPAPER_REPO_DIR=$(printf '%q' "$CLONE_DIR")
WALLPAPER_IMG_DIR=$(printf '%q' "$IMG_DIR")
WALLPAPER_INTERVAL=$(printf '%q' "$INTERVAL")
EOF

install_rotator_script
"$ROTATE_SCRIPT"
update_sway_config_bg "~/.config/sway/wallpaper-current"
install_systemd_timer "$INTERVAL"

resolve_sway_ipc
if [[ -n "${SWAYSOCK:-}" && -S "${SWAYSOCK:-}" ]]; then
    swaymsg reload >/dev/null 2>&1 || true
fi

if [[ -L "$CURRENT_LINK" ]]; then
    log "Active wallpaper: $(readlink -f "$CURRENT_LINK")"
fi
log "Rotation enabled every ${INTERVAL}. Sync updates anytime with: ./helpers/setup-wallpapers.sh --pull"
