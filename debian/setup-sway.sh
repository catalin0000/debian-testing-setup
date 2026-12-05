#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_USER="${SUDO_USER:-$USER}"
if [[ "$TARGET_USER" == "root" ]]; then
    echo "Run this script as your normal user (or via sudo from your normal user), not directly as root." >&2
    exit 1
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

as_user() {
    if [[ $EUID -eq 0 ]]; then
        su -s /bin/bash "$TARGET_USER" -c "$*"
    else
        bash -c "$*"
    fi
}

log() { printf '\033[1;34m[setup-sway]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[setup-sway]\033[0m %s\n' "$*"; }

log "Installing Sway + Wayland + theming + NetworkManager packages..."
as_root apt-get update -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3 \
    sway swaybg swaylock swayidle \
    greetd gtkgreet \
    waybar wofi alacritty mako-notifier libnotify-bin \
    xwayland waypipe wl-clipboard \
    xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
    pipewire pipewire-pulse wireplumber rtkit \
    grim slurp swappy brightnessctl brightness-udev playerctl pavucontrol \
    network-manager network-manager-gnome openresolv \
    lxpolkit dbus-user-session \
    fonts-jetbrains-mono fonts-font-awesome fonts-noto-color-emoji \
    papirus-icon-theme arc-theme \
    mesa-vulkan-drivers btop jq curl wget tmux micro firefox-esr

log "Granting $TARGET_USER backlight control (video group + udev rules)..."
as_root usermod -aG video "$TARGET_USER"
as_root udevadm control --reload-rules 2>/dev/null || true
as_root udevadm trigger --subsystem-match=backlight --subsystem-match=leds 2>/dev/null || true

log "Configuring NetworkManager (migrating DHCP interfaces from /etc/network/interfaces if needed)..."
as_root mkdir -p /etc/NetworkManager/conf.d
cat <<'EOF' | as_root tee /etc/NetworkManager/conf.d/10-managed.conf >/dev/null
[ifupdown]
managed=true
EOF

cat <<'EOF' | as_root tee /etc/NetworkManager/conf.d/20-unmanaged-incus.conf >/dev/null
[keyfile]
unmanaged-devices=interface-name:veth*;interface-name:incusbr*
EOF

cat <<'EOF' | as_root tee /etc/NetworkManager/conf.d/30-resolvconf.conf >/dev/null
[main]
rc-manager=resolvconf
EOF

# Migrate primary DHCP interface from ifupdown to NetworkManager safely
ACTIVE_IFACE="$(ip -o -4 route show to default | awk '{print $5; exit}')"
if [[ -z "$ACTIVE_IFACE" && -f /etc/network/interfaces.pre-nm.bak ]]; then
    ACTIVE_IFACE="$(awk '/^[[:space:]]*(allow-hotplug|auto)[[:space:]]+(eth|en|wl)/{print $2; exit}' /etc/network/interfaces.pre-nm.bak)"
fi
ACTIVE_MAC=""
if [[ -n "$ACTIVE_IFACE" && -f "/sys/class/net/$ACTIVE_IFACE/address" ]]; then
    ACTIVE_MAC="$(cat "/sys/class/net/$ACTIVE_IFACE/address")"
fi

if [[ -f /etc/network/interfaces ]] && grep -qE '^\s*(allow-hotplug|auto)\s+(eth|en|wl)' /etc/network/interfaces; then
    if [[ ! -f /etc/network/interfaces.pre-nm.bak ]]; then
        as_root cp /etc/network/interfaces /etc/network/interfaces.pre-nm.bak
    fi
    cat <<'EOF' | as_root tee /etc/network/interfaces >/dev/null
# Managed by NetworkManager (backup saved at /etc/network/interfaces.pre-nm.bak)
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback
EOF
fi

as_root systemctl enable NetworkManager
as_root systemctl restart NetworkManager

# Clean up any invalid Ethernet profile previously created for a wireless NIC
for c in $(nmcli -t -f NAME con show 2>/dev/null | grep -E '^wired-wl' || true); do
    as_root nmcli con delete "$c" >/dev/null 2>&1 || true
done

if [[ -n "$ACTIVE_IFACE" ]]; then
    as_root nmcli dev set "$ACTIVE_IFACE" managed yes 2>/dev/null || true
    if [[ -d "/sys/class/net/$ACTIVE_IFACE/wireless" ]]; then
        as_root nmcli radio wifi on 2>/dev/null || true
        if ! nmcli -t -f DEVICE,STATE dev status 2>/dev/null | grep -qx "${ACTIVE_IFACE}:connected"; then
            WPA_SSID=""
            WPA_PSK=""
            if [[ -f /etc/network/interfaces.pre-nm.bak ]]; then
                WPA_SSID="$(awk '/^[[:space:]]*wpa-ssid[[:space:]]+/{sub(/^[[:space:]]*wpa-ssid[[:space:]]+/, ""); gsub(/^"|"$|\r/, ""); print; exit}' /etc/network/interfaces.pre-nm.bak)"
                WPA_PSK="$(awk '/^[[:space:]]*wpa-psk[[:space:]]+/{sub(/^[[:space:]]*wpa-psk[[:space:]]+/, ""); gsub(/^"|"$|\r/, ""); print; exit}' /etc/network/interfaces.pre-nm.bak)"
            fi
            as_root bash -c "trap '' HUP; ifdown '$ACTIVE_IFACE' 2>/dev/null || true"
            if [[ -f "/run/wpa_supplicant.${ACTIVE_IFACE}.pid" ]]; then
                as_root kill "$(cat "/run/wpa_supplicant.${ACTIVE_IFACE}.pid")" 2>/dev/null || true
            fi
            as_root pkill -f "[w]pa_supplicant.*${ACTIVE_IFACE}" 2>/dev/null || true
            sleep 1
            if [[ -n "$WPA_SSID" ]]; then
                as_root nmcli dev wifi rescan ifname "$ACTIVE_IFACE" >/dev/null 2>&1 || true
                sleep 2
                WIFI_OK=0
                if [[ -n "$WPA_PSK" ]]; then
                    as_root nmcli dev wifi connect "$WPA_SSID" password "$WPA_PSK" ifname "$ACTIVE_IFACE" >/dev/null 2>&1 && WIFI_OK=1 || true
                else
                    as_root nmcli dev wifi connect "$WPA_SSID" ifname "$ACTIVE_IFACE" >/dev/null 2>&1 && WIFI_OK=1 || true
                fi
                if [[ "$WIFI_OK" -eq 0 ]]; then
                    warn "Could not auto-connect Wi-Fi '$WPA_SSID' on $ACTIVE_IFACE; connect via 'nmtui' or nm-applet."
                fi
            else
                warn "Wireless interface $ACTIVE_IFACE handed to NetworkManager; connect via 'nmtui' or nm-applet."
            fi
        fi
    elif ! nmcli -t -f DEVICE con show --active 2>/dev/null | grep -qx "$ACTIVE_IFACE"; then
        if ! nmcli -t -f NAME con show 2>/dev/null | grep -qx "wired-$ACTIVE_IFACE"; then
            as_root nmcli con add type ethernet ifname "$ACTIVE_IFACE" con-name "wired-$ACTIVE_IFACE" \
                ${ACTIVE_MAC:+ethernet.cloned-mac-address "$ACTIVE_MAC"} ipv4.method auto >/dev/null
        fi
        as_root bash -c "trap '' HUP; ifdown '$ACTIVE_IFACE' 2>/dev/null || true; nmcli con up 'wired-$ACTIVE_IFACE'" >/dev/null
    fi
fi

log "Deploying Sway, Waybar, Wofi, Alacritty, Mako, and Swaylock configs..."
for dir in sway waybar wofi alacritty mako swaylock swappy environment.d gtk-3.0; do
    as_user "mkdir -p '$TARGET_HOME/.config/$dir'"
done

for pair in \
    "sway/config:sway/config" \
    "waybar/top.jsonc:waybar/top.jsonc" \
    "waybar/bottom.jsonc:waybar/bottom.jsonc" \
    "waybar/style.css:waybar/style.css" \
    "wofi/config:wofi/config" \
    "wofi/style.css:wofi/style.css" \
    "alacritty/alacritty.toml:alacritty/alacritty.toml" \
    "mako/config:mako/config" \
    "swaylock/config:swaylock/config" \
    "swappy/config:swappy/config"; do
    src="$SCRIPT_DIR/configs/${pair%%:*}"
    dst="$TARGET_HOME/.config/${pair##*:}"
    as_root install -m 0644 -o "$TARGET_UID" -g "$TARGET_GID" "$src" "$dst"
done
as_root install -m 0755 -o "$TARGET_UID" -g "$TARGET_GID" \
    "$SCRIPT_DIR/configs/sway/container-menu.sh" \
    "$TARGET_HOME/.config/sway/container-menu.sh"
as_root install -m 0755 -o "$TARGET_UID" -g "$TARGET_GID" \
    "$SCRIPT_DIR/configs/waybar/net-status.sh" \
    "$TARGET_HOME/.config/waybar/net-status.sh"
as_root install -m 0755 -o "$TARGET_UID" -g "$TARGET_GID" \
    "$SCRIPT_DIR/configs/waybar/vpn-proxy-status.sh" \
    "$TARGET_HOME/.config/waybar/vpn-proxy-status.sh"
as_root install -m 0755 -o "$TARGET_UID" -g "$TARGET_GID" \
    "$SCRIPT_DIR/configs/waybar/containers-status.sh" \
    "$TARGET_HOME/.config/waybar/containers-status.sh"
as_root install -m 0755 -o "$TARGET_UID" -g "$TARGET_GID" \
    "$SCRIPT_DIR/configs/waybar/keybindings-info.sh" \
    "$TARGET_HOME/.config/waybar/keybindings-info.sh"
as_root install -m 0755 -o "$TARGET_UID" -g "$TARGET_GID" \
    "$SCRIPT_DIR/configs/waybar/window-title.sh" \
    "$TARGET_HOME/.config/waybar/window-title.sh"

log "Generating Catppuccin Mocha gradient wallpaper..."
if [[ ! -f "$TARGET_HOME/.config/sway/wallpaper.png" ]]; then
    python3 - "$TARGET_HOME/.config/sway/wallpaper.png" <<'PYEOF'
import struct, sys, zlib

w, h = 1920, 1080
rows = []
for y in range(h):
    ty = y / (h - 1)
    row = bytearray([0])
    # Smooth deep slate (#11111b) to twilight (#1e1e2e) with subtle indigo glow
    for x in range(0, w, 4):
        tx = x / (w - 1)
        glow = max(0.0, 1.0 - ((tx - 0.72) ** 2 * 2.2 + (ty - 0.28) ** 2 * 3.0))
        r = int(17 + 16 * ty + 28 * glow)
        g = int(17 + 14 * ty + 24 * glow)
        b = int(27 + 22 * ty + 52 * glow)
        px = bytes((min(255, r), min(255, g), min(255, b)))
        row.extend(px * min(4, w - x))
    rows.append(bytes(row))

raw = b"".join(rows)

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
with open(sys.argv[1], "wb") as f:
    f.write(png)
PYEOF
    as_root chown "$TARGET_UID:$TARGET_GID" "$TARGET_HOME/.config/sway/wallpaper.png"
fi

log "Configuring GTK dark theme and Wayland/Java environment..."
cat <<'EOF' | as_root tee "$TARGET_HOME/.config/gtk-3.0/settings.ini" >/dev/null
[Settings]
gtk-theme-name=Arc-Dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
gtk-font-name=JetBrains Mono 10
EOF
as_root chown "$TARGET_UID:$TARGET_GID" "$TARGET_HOME/.config/gtk-3.0/settings.ini"

cat <<'EOF' | as_root tee "$TARGET_HOME/.config/environment.d/10-wayland.conf" >/dev/null
XDG_SESSION_TYPE=wayland
XDG_CURRENT_DESKTOP=sway
MOZ_ENABLE_WAYLAND=1
QT_QPA_PLATFORM=wayland;xcb
_JAVA_AWT_WM_NONREPARENTING=1
SDL_VIDEODRIVER=wayland
EOF
as_root chown "$TARGET_UID:$TARGET_GID" "$TARGET_HOME/.config/environment.d/10-wayland.conf"

cat <<'EOF' | as_root tee /etc/profile.d/wayland-sway.sh >/dev/null
export _JAVA_AWT_WM_NONREPARENTING=1
export MOZ_ENABLE_WAYLAND=1
EOF
as_root chmod 0644 /etc/profile.d/wayland-sway.sh
as_root install -m 0755 "$SCRIPT_DIR/configs/bin/xclipc" /usr/local/bin/xclipc
as_root mkdir -p /usr/share/firefox-esr/distribution
as_root install -m 0644 "$SCRIPT_DIR/configs/firefox/host-policies.json" /usr/share/firefox-esr/distribution/policies.json

log "Configuring greetd + gtkgreet graphical login manager..."
as_root mkdir -p /etc/greetd
for gfile in config.toml environments sway-config gtkgreet.css; do
    as_root install -m 0644 "$SCRIPT_DIR/configs/greetd/$gfile" "/etc/greetd/$gfile"
done
as_root install -m 0644 "$TARGET_HOME/.config/sway/wallpaper.png" /etc/greetd/wallpaper.png
if id _greetd >/dev/null 2>&1; then
    as_root usermod -aG video _greetd 2>/dev/null || true
    getent group render >/dev/null 2>&1 && as_root usermod -aG render _greetd 2>/dev/null || true
fi
as_root mkdir -p /etc/systemd/system/greetd.service.d
cat <<'EOF' | as_root tee /etc/systemd/system/greetd.service.d/tty1.conf >/dev/null
[Unit]
After=getty@tty1.service
Conflicts=getty@tty1.service
EOF
as_root systemctl daemon-reload
as_root systemctl disable getty@tty1.service >/dev/null 2>&1 || true
as_root systemctl enable greetd.service

# Remove any legacy tty1 sway-autostart block from ~/.profile now that greetd manages login
PROFILE_FILE="$TARGET_HOME/.profile"
if [[ -f "$PROFILE_FILE" ]] && grep -q "# >>> sway-autostart >>>" "$PROFILE_FILE"; then
    python3 - "$PROFILE_FILE" <<'PYEOF'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
txt = re.sub(r'\n?# >>> sway-autostart >>>.*?# <<< sway-autostart <<<\n?', '\n', txt, flags=re.S)
p.write_text(txt)
PYEOF
    as_root chown "$TARGET_UID:$TARGET_GID" "$PROFILE_FILE"
fi

log "Sway desktop & greetd login setup complete. Reboot (or 'sudo systemctl start greetd') to see the login screen."
