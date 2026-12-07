#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
AUTO_YES=0
STOP_NOW=0
DOTFILES_MODE="ask"   # ask | delete | backup | skip

log()  { printf '\033[1;34m[cleanup-x11-wm]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[cleanup-x11-wm]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[cleanup-x11-wm] Error:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: cleanup-x11-wm.sh [options]

Detect and clean up existing X11 display managers, X11 window managers / DEs,
Xorg server packages, and X11/i3 dotfiles before running setup-sway.sh.
Supports Debian/Ubuntu (apt) and Arch Linux (pacman).
Preserves greetd, Sway, XWayland, and shared X11 client libraries needed by Wayland apps.

Options:
  --dry-run             Show detected services, packages, and dotfiles without modifying anything
  --stop-now            Stop active display manager services immediately (default skips if inside GUI)
  --delete-dotfiles     Delete detected X11/WM dotfiles without prompting
  --backup-dotfiles     Move detected X11/WM dotfiles into ~/x11-backup-<timestamp>
  --keep-dotfiles       Skip touching user dotfiles
  -y, --yes             Proceed with package & DM cleanup without prompting
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)         DRY_RUN=1 ;;
        --stop-now)        STOP_NOW=1 ;;
        --delete-dotfiles) DOTFILES_MODE="delete" ;;
        --backup-dotfiles) DOTFILES_MODE="backup" ;;
        --keep-dotfiles)   DOTFILES_MODE="skip" ;;
        -y|--yes)          AUTO_YES=1 ;;
        -h|--help)         usage; exit 0 ;;
        *)                 die "Unknown option: $1 (see --help)" ;;
    esac
    shift
done

TARGET_USER="${SUDO_USER:-$USER}"
if [[ "$TARGET_USER" == "root" ]]; then
    die "Run as your normal user (with sudo), not directly as root."
fi
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
TARGET_UID="$(id -u "$TARGET_USER")"
TARGET_GID="$(id -g "$TARGET_USER")"

as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

DISTRO=""
if command -v apt-get >/dev/null 2>&1 && command -v dpkg-query >/dev/null 2>&1; then
    DISTRO="debian"
elif command -v pacman >/dev/null 2>&1; then
    DISTRO="arch"
else
    die "Unsupported OS: expected Debian (apt-get) or Arch Linux (pacman)."
fi

# --- 1. Detect Display Managers ---
KNOWN_DMS=(lightdm gdm gdm3 sddm lxdm xdm ly slim nodm)
ACTIVE_DMS=()
ENABLED_DMS=()

add_unique() {
    local val="$1" arr_name="$2"
    local -n ref="$arr_name"
    local item
    for item in "${ref[@]:-}"; do
        [[ "$item" == "$val" ]] && return 0
    done
    ref+=("$val")
}

for dm in "${KNOWN_DMS[@]}"; do
    if systemctl is-enabled --quiet "${dm}.service" 2>/dev/null; then
        add_unique "$dm" ENABLED_DMS
    fi
    if systemctl is-active --quiet "${dm}.service" 2>/dev/null; then
        add_unique "$dm" ACTIVE_DMS
    fi
done

if [[ -L /etc/systemd/system/display-manager.service ]]; then
    dm_target="$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || readlink /etc/systemd/system/display-manager.service)" .service)"
    if [[ -n "$dm_target" && "$dm_target" != "greetd" ]]; then
        add_unique "$dm_target" ENABLED_DMS
        if systemctl is-active --quiet "${dm_target}.service" 2>/dev/null; then
            add_unique "$dm_target" ACTIVE_DMS
        fi
    fi
fi

# --- 2. Detect X11 / WM / DE / DM Packages ---
COMMON_WM_DM_PKGS=(
    lightdm lightdm-gtk-greeter lightdm-webkit2-greeter
    gdm gdm3 sddm sddm-kcm lxdm xdm ly slim nodm
    i3 i3-wm i3lock i3status i3blocks i3-gaps
    bspwm sxhkd openbox obconf fluxbox awesome dwm herbstluftwm xmonad qtile fvwm jwm icewm
    xfce4 xfce4-session xfce4-panel xfce4-settings xfwm4 xfdesktop4
    lxde lxde-core lxqt lxqt-session mate-desktop mate-session-manager
    cinnamon cinnamon-session gnome-session gnome-shell plasma-desktop plasma-meta
    picom compton polybar rofi dmenu dunst nitrogen feh scrot flameshot arandr
    xss-lock xautolock xclip xsel redshift xdotool
)

DEBIAN_X11_PKGS=(
    "${COMMON_WM_DM_PKGS[@]}"
    xserver-xorg xserver-xorg-core xorg xinit x11-xserver-utils x11-utils x11-session-utils
    suckless-tools
)

ARCH_X11_PKGS=(
    "${COMMON_WM_DM_PKGS[@]}"
    xorg-server xorg-xinit xorg-xrandr xorg-xset xorg-xsetroot xorg-xprop
    xorg-xdpyinfo xorg-xkill xorg-xrdb xorg-xauth xorg-xev xorg-apps
)

FOUND_PKGS=()
pkg_installed() {
    local p="$1"
    if [[ "$DISTRO" == "debian" ]]; then
        dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q "install ok installed"
    else
        pacman -Qq "$p" >/dev/null 2>&1
    fi
}

if [[ "$DISTRO" == "debian" ]]; then
    for p in "${DEBIAN_X11_PKGS[@]}"; do
        pkg_installed "$p" && add_unique "$p" FOUND_PKGS
    done
    while IFS= read -r xp; do
        [[ -n "$xp" ]] && add_unique "$xp" FOUND_PKGS
    done < <(dpkg-query -W -f='${Package}\t${Status}\n' 'xserver-xorg-video-*' 'xserver-xorg-input-*' 2>/dev/null | awk '$2=="install" && $4=="installed" {print $1}' || true)
else
    for p in "${ARCH_X11_PKGS[@]}"; do
        pkg_installed "$p" && add_unique "$p" FOUND_PKGS
    done
    while IFS= read -r xp; do
        [[ -n "$xp" ]] && add_unique "$xp" FOUND_PKGS
    done < <(pacman -Qsq '^(xf86-video-|xf86-input-)' 2>/dev/null || true)
fi

# --- 3. Detect User Dotfiles & System DM/Xorg Configs ---
DOTFILE_CANDIDATES=(
    "${TARGET_HOME}/.xinitrc"
    "${TARGET_HOME}/.xsession"
    "${TARGET_HOME}/.xsessionrc"
    "${TARGET_HOME}/.xprofile"
    "${TARGET_HOME}/.Xresources"
    "${TARGET_HOME}/.Xauthority"
    "${TARGET_HOME}/.fehbg"
    "${TARGET_HOME}/.config/i3"
    "${TARGET_HOME}/.config/i3status"
    "${TARGET_HOME}/.config/i3blocks"
    "${TARGET_HOME}/.config/polybar"
    "${TARGET_HOME}/.config/picom"
    "${TARGET_HOME}/.config/picom.conf"
    "${TARGET_HOME}/.config/rofi"
    "${TARGET_HOME}/.config/dunst"
    "${TARGET_HOME}/.config/bspwm"
    "${TARGET_HOME}/.config/sxhkd"
    "${TARGET_HOME}/.config/openbox"
    "${TARGET_HOME}/.config/xfce4"
)
FOUND_DOTFILES=()
for f in "${DOTFILE_CANDIDATES[@]}"; do
    [[ -e "$f" || -L "$f" ]] && FOUND_DOTFILES+=("$f")
done

SYS_X11_PATHS=()
for sp in /etc/X11/xorg.conf /etc/lightdm /etc/sddm.conf /etc/sddm.conf.d /etc/gdm /etc/gdm3 /etc/lxdm /etc/ly /etc/slim.conf; do
    [[ -e "$sp" || -L "$sp" ]] && SYS_X11_PATHS+=("$sp")
done

# --- Summary ---
echo ""
log "Detected environment ($DISTRO):"
if [[ ${#ENABLED_DMS[@]} -gt 0 || ${#ACTIVE_DMS[@]} -gt 0 ]]; then
    echo "  Display managers (enabled): ${ENABLED_DMS[*]:-none}"
    echo "  Display managers (active):  ${ACTIVE_DMS[*]:-none}"
else
    echo "  Display managers:           none detected"
fi
if [[ ${#FOUND_PKGS[@]} -gt 0 ]]; then
    echo "  X11/WM/DM packages (${#FOUND_PKGS[@]}): ${FOUND_PKGS[*]}"
else
    echo "  X11/WM/DM packages:         none detected"
fi
if [[ ${#FOUND_DOTFILES[@]} -gt 0 ]]; then
    echo "  User X11/WM dotfiles (${#FOUND_DOTFILES[@]}): ${FOUND_DOTFILES[*]}"
else
    echo "  User X11/WM dotfiles:       none detected"
fi
if [[ ${#SYS_X11_PATHS[@]} -gt 0 ]]; then
    echo "  System X11/DM paths (${#SYS_X11_PATHS[@]}):  ${SYS_X11_PATHS[*]}"
fi
echo ""

if [[ "$DRY_RUN" -eq 1 ]]; then
    log "Dry run complete — no changes made."
    exit 0
fi

# --- Execute DM & Package Cleanup ---
if [[ ${#ENABLED_DMS[@]} -gt 0 || ${#ACTIVE_DMS[@]} -gt 0 || ${#FOUND_PKGS[@]} -gt 0 || ${#SYS_X11_PATHS[@]} -gt 0 ]]; then
    if [[ "$AUTO_YES" -eq 0 ]]; then
        read -r -p "Disable detected display managers and remove listed X11/WM/DM packages? [y/N]: " ans
        [[ "$ans" =~ ^[Yy]$ ]] || { log "Skipped service/package removal."; ans="n"; }
    else
        ans="y"
    fi

    if [[ "${ans:-n}" =~ ^[Yy]$ ]]; then
        IN_GRAPHICAL_X11=0
        if [[ -n "${DISPLAY:-}" && -z "${SSH_CONNECTION:-}" && -z "${SSH_TTY:-}" ]]; then
            IN_GRAPHICAL_X11=1
        fi

        for dm in "${ENABLED_DMS[@]+"${ENABLED_DMS[@]}"}" "${ACTIVE_DMS[@]+"${ACTIVE_DMS[@]}"}"; do
            [[ -n "$dm" ]] && as_root systemctl disable "${dm}.service" 2>/dev/null || true
        done
        if [[ -L /etc/systemd/system/display-manager.service ]]; then
            dm_target="$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || readlink /etc/systemd/system/display-manager.service)" .service)"
            if [[ "$dm_target" != "greetd" ]]; then
                as_root rm -f /etc/systemd/system/display-manager.service
            fi
        fi
        as_root systemctl daemon-reload 2>/dev/null || true

        if [[ ${#ACTIVE_DMS[@]} -gt 0 ]]; then
            if [[ "$STOP_NOW" -eq 1 || "$IN_GRAPHICAL_X11" -eq 0 ]]; then
                for dm in "${ACTIVE_DMS[@]}"; do
                    log "Stopping ${dm}.service..."
                    as_root systemctl stop "${dm}.service" 2>/dev/null || true
                done
            else
                warn "Running inside an active X11 session; disabled old DM(s) (${ACTIVE_DMS[*]}) for next boot without killing your current terminal."
            fi
        fi

        if [[ ${#FOUND_PKGS[@]} -gt 0 ]]; then
            if [[ "$DISTRO" == "debian" ]]; then
                # Mark critical base packages manual so autoremove never touches them
                MANUAL_PROTECT=()
                for crit in network-manager openssh-server sudo btrfs-progs dbus-user-session curl git python3; do
                    pkg_installed "$crit" && MANUAL_PROTECT+=("$crit")
                done
                [[ ${#MANUAL_PROTECT[@]} -gt 0 ]] && as_root apt-mark manual "${MANUAL_PROTECT[@]}" >/dev/null 2>&1 || true

                log "Purging X11/WM/DM packages on Debian..."
                as_root env DEBIAN_FRONTEND=noninteractive apt-get purge -y "${FOUND_PKGS[@]}"
                as_root env DEBIAN_FRONTEND=noninteractive apt-get autoremove -y --purge
            else
                # Mark critical packages explicit so pacman -Rns never drops them
                EXPLICIT_PROTECT=()
                for crit in networkmanager openssh sudo btrfs-progs pipewire wireplumber curl git python base; do
                    pkg_installed "$crit" && EXPLICIT_PROTECT+=("$crit")
                done
                [[ ${#EXPLICIT_PROTECT[@]} -gt 0 ]] && as_root pacman -D --asexplicit "${EXPLICIT_PROTECT[@]}" >/dev/null 2>&1 || true

                log "Removing X11/WM/DM packages on Arch Linux..."
                # Refresh list of still-installed targets and remove cleanly (fall back per-pkg if a dependency blocks batch)
                if ! as_root pacman -Rns --noconfirm "${FOUND_PKGS[@]}" 2>/dev/null; then
                    warn "Batch pacman -Rns hit dependency constraints; removing eligible packages individually..."
                    for pkg in "${FOUND_PKGS[@]}"; do
                        if pkg_installed "$pkg"; then
                            as_root pacman -Rns --noconfirm "$pkg" 2>/dev/null \
                                || as_root pacman -R --noconfirm "$pkg" 2>/dev/null \
                                || warn "Kept '$pkg' (still required by another installed package)."
                        fi
                    done
                fi
            fi
        fi

        for sp in "${SYS_X11_PATHS[@]}"; do
            if [[ -e "$sp" || -L "$sp" ]]; then
                as_root rm -rf "$sp"
            fi
        done
    fi
fi

# --- Dotfiles Handling ---
if [[ ${#FOUND_DOTFILES[@]} -gt 0 ]]; then
    mode="$DOTFILES_MODE"
    if [[ "$mode" == "ask" ]]; then
        if [[ "$AUTO_YES" -eq 1 ]]; then
            mode="backup"
        else
            echo ""
            read -r -p "Handle user X11/WM dotfiles? [b=backup (default), d=delete, s=skip]: " d_ans
            case "${d_ans:-b}" in
                d|D) mode="delete" ;;
                s|S) mode="skip" ;;
                *)   mode="backup" ;;
            esac
        fi
    fi

    case "$mode" in
        backup)
            backup_dir="${TARGET_HOME}/x11-backup-$(date +%Y%m%d_%H%M%S)"
            mkdir -p "$backup_dir"
            for f in "${FOUND_DOTFILES[@]}"; do
                rel="${f#"${TARGET_HOME}/"}"
                mkdir -p "${backup_dir}/$(dirname "$rel")"
                mv "$f" "${backup_dir}/${rel}"
            done
            chown -R "${TARGET_UID}:${TARGET_GID}" "$backup_dir"
            log "Backed up user X11/WM dotfiles to: $backup_dir"
            ;;
        delete)
            for f in "${FOUND_DOTFILES[@]}"; do
                rm -rf "$f"
            done
            log "Deleted user X11/WM dotfiles."
            ;;
        skip)
            log "Kept existing user dotfiles."
            ;;
    esac
fi

echo ""
log "Cleanup complete!"
log "Next: run ./debian/setup-sway.sh (Debian) or ./arch/setup-sway.sh (Arch) and reboot into greetd + Sway."
