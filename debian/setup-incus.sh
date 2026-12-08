#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_USER="${SUDO_USER:-$USER}"
if [[ "$TARGET_USER" == "root" ]]; then
    echo "Run this script as your normal user (or via sudo from your normal user), not directly as root." >&2
    exit 1
fi
TARGET_UID="$(id -u "$TARGET_USER")"
TARGET_GID="$(id -g "$TARGET_USER")"

GOLDEN_NAME="${GOLDEN_NAME:-kali-golden}"
REPOS_DIR="${REPOS_DIR:-/repos}"
TOOLS_FILE="${TOOLS_FILE:-$SCRIPT_DIR/tools.txt}"
REBUILD_GOLDEN=0
SKIP_GOLDEN=0
MINIMAL_MODE=0
UPDATE_HOOKS=0

for arg in "$@"; do
    case "$arg" in
        --rebuild-golden) REBUILD_GOLDEN=1 ;;
        --skip-golden)    SKIP_GOLDEN=1 ;;
        --minimal)        MINIMAL_MODE=1 ;;
        --update-hooks)   UPDATE_HOOKS=1 ;;
        -h|--help)
            echo "Usage: $0 [--rebuild-golden] [--skip-golden] [--minimal] [--update-hooks]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

log() { printf '\033[1;32m[setup-incus]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[setup-incus]\033[0m %s\n' "$*"; }

# 1. Dedicated @incus and @work Btrfs subvolumes
log "Checking Btrfs root, @incus, and @work subvolumes..."
ROOT_FS_TYPE="$(findmnt -n -o FSTYPE /)"
if [[ "$ROOT_FS_TYPE" != "btrfs" ]]; then
    echo "Expected Btrfs root filesystem, found: $ROOT_FS_TYPE" >&2
    exit 1
fi

ROOT_DEV="$(findmnt -n -o SOURCE / | sed 's/\[.*\]//')"

ensure_btrfs_subvol() {
    local subvol="$1" mnt="$2"
    if ! grep -qE "[[:space:]]${mnt}[[:space:]]" /etc/fstab; then
        local tmp_mnt
        tmp_mnt="$(mktemp -d)"
        trap 'as_root umount "$tmp_mnt" 2>/dev/null || true; rmdir "$tmp_mnt" 2>/dev/null || true' RETURN
        as_root mount -o subvolid=5 "$ROOT_DEV" "$tmp_mnt"
        if [[ ! -d "$tmp_mnt/$subvol" ]]; then
            log "Creating top-level Btrfs subvolume $subvol on $ROOT_DEV..."
            as_root btrfs subvolume create "$tmp_mnt/$subvol"
        fi
        as_root umount "$tmp_mnt"
        rmdir "$tmp_mnt"
        trap - RETURN

        log "Adding $mnt mount to /etc/fstab..."
        printf '%s\t%s\tbtrfs\trelatime,compress=zstd:1,ssd,discard,subvol=%s\t0\t0\n' "$ROOT_DEV" "$mnt" "$subvol" \
            | as_root tee -a /etc/fstab >/dev/null
        as_root systemctl daemon-reload
    fi

    as_root mkdir -p "$mnt"
    if ! mountpoint -q "$mnt"; then
        as_root mount "$mnt"
    fi
}

ensure_btrfs_subvol "@incus" "/var/lib/incus"
ensure_btrfs_subvol "@work" "/work"
ensure_btrfs_subvol "@repos" "$REPOS_DIR"
as_root chown "$TARGET_UID:$TARGET_GID" /work "$REPOS_DIR"
as_root chmod 0755 /work "$REPOS_DIR"

# Ensure qgroups are disabled to avoid Btrfs CoW overhead
as_root btrfs quota disable /var/lib/incus 2>/dev/null || true
as_root btrfs quota disable /work 2>/dev/null || true
as_root btrfs quota disable "$REPOS_DIR" 2>/dev/null || true
as_root btrfs quota disable / 2>/dev/null || true

# 2. Install Incus + QEMU + Btrfs maintenance
log "Installing Incus, QEMU/SPICE, btrfsmaintenance, and CLI dependencies..."
as_root apt-get update -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3 \
    incus incus-base qemu-system-x86 ovmf swtpm virt-viewer \
    btrfsmaintenance dnsmasq-base nftables uidmap bridge-utils iproute2 jq curl wget acl

# Enable periodic Btrfs maintenance timers (trim/balance/scrub)
for unit in fstrim.timer btrfs-scrub.timer btrfs-balance.timer btrfs-trim.timer; do
    if systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep -q "^$unit"; then
        as_root systemctl enable --now "$unit" || true
    fi
done

# Configure subuid/subgid for Incus root namespace + target UID/GID mapping (gui-wayland)
SUBID_CHANGED=0
for pair in "/etc/subuid:$TARGET_UID" "/etc/subgid:$TARGET_GID"; do
    subfile="${pair%%:*}"
    tid="${pair##*:}"
    as_root touch "$subfile"
    if ! grep -q '^root:' "$subfile"; then
        echo "root:1000000:65536000" | as_root tee -a "$subfile" >/dev/null
        SUBID_CHANGED=1
    fi
    if ! grep -qE "^root:${tid}:1$" "$subfile"; then
        echo "root:${tid}:1" | as_root tee -a "$subfile" >/dev/null
        SUBID_CHANGED=1
    fi
done

if ! id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx incus-admin; then
    log "Adding $TARGET_USER to incus-admin group..."
    as_root usermod -aG incus-admin "$TARGET_USER"
fi

as_root systemctl enable --now incus.socket incus.service
if [[ "$SUBID_CHANGED" -eq 1 ]]; then
    as_root systemctl restart incus.service
fi

# 3. Initialize Incus storage pool & NAT network (idempotent per resource)
if ! as_root incus storage show default >/dev/null 2>&1; then
    log "Creating Incus Btrfs storage pool 'default'..."
    as_root rmdir /var/lib/incus/storage-pools/default 2>/dev/null || true
    as_root incus storage create default btrfs
fi

if ! as_root incus network show incusbr0 >/dev/null 2>&1; then
    log "Creating Incus NAT bridge 'incusbr0'..."
    as_root incus network create incusbr0 \
        ipv4.address=10.100.0.1/24 ipv4.nat=true ipv6.address=none
fi

if ! as_root incus profile device show default | grep -q '^root:'; then
    as_root incus profile device add default root disk path=/ pool=default
fi
if ! as_root incus profile device show default | grep -q '^eth0:'; then
    as_root incus profile device add default eth0 nic name=eth0 network=incusbr0
fi

# 4. Shared read-only /repos mount (and remove legacy wordlists device if present)
log "Configuring shared read-only /repos mount at $REPOS_DIR..."
if as_root incus profile device show default | grep -q '^wordlists:'; then
    as_root incus profile device remove default wordlists
fi
if as_root incus profile device show default | grep -q '^repos:'; then
    as_root incus profile device set default repos readonly=true
    as_root incus profile device unset default repos shift 2>/dev/null || true
else
    as_root incus profile device add default repos disk \
        source="$REPOS_DIR" path=/repos readonly=true
fi
as_root incus profile delete vm-default >/dev/null 2>&1 || true

# 5. lan-bridge profile (host br0 is created on-demand by 'container' CLI)
log "Configuring 'lan-bridge' Incus profile (on-demand br0)..."
if ! as_root incus profile show lan-bridge >/dev/null 2>&1; then
    as_root incus profile create lan-bridge
fi
cat <<'EOF' | as_root incus profile edit lan-bridge
config: {}
description: "Bridge eth0 onto host physical LAN (br0 managed on-demand by container CLI)"
devices:
  eth0:
    name: eth0
    nictype: bridged
    parent: br0
    type: nic
EOF

# 6. GUI Wayland profile (ID mapping + GPU passthrough)
log "Configuring 'gui-wayland' Incus profile..."
if ! as_root incus profile show gui-wayland >/dev/null 2>&1; then
    as_root incus profile create gui-wayland
fi

GPU_YAML=""
if [[ -d /dev/dri ]]; then
    RENDER_GID="$(getent group render | cut -d: -f3 || echo 44)"
    GPU_YAML="  gpu:
    gid: \"${RENDER_GID}\"
    mode: \"0660\"
    type: gpu"
fi

cat <<EOF | as_root incus profile edit gui-wayland
config:
  raw.idmap: "both ${TARGET_UID} 1000"
description: "UID mapping and GPU passthrough for Wayland/waypipe GUI apps"
devices:
${GPU_YAML}
EOF

# 7. Install 'container' wrapper CLI
log "Installing 'container' CLI to /usr/local/bin/container..."
as_root install -m 0755 "$SCRIPT_DIR/container" /usr/local/bin/container

install_instance_hooks() {
    local inst="$1"
    as_root incus exec "$inst" -- tee /etc/profile.d/wayland-java.sh >/dev/null <<'ENVEOF'
export _JAVA_AWT_WM_NONREPARENTING=1
export MOZ_ENABLE_WAYLAND=1
ENVEOF

    as_root incus exec "$inst" -- tee /etc/profile.d/work-history.sh >/dev/null <<'HISTEOF'
# Human-readable timestamped bash history stored in /work/<container>
[ -n "${BASH_VERSION:-}" ] || return 0
case "$-" in
    *i*) ;;
    *) return 0 ;;
esac
[ -z "${_WORK_HIST_HOOKED:-}" ] || { export HISTSIZE=50000 HISTFILESIZE=100000; return 0; }
_WORK_HIST_HOOKED=1

export HISTTIMEFORMAT="%F %T "
export HISTSIZE=50000
export HISTFILESIZE=100000
export HISTCONTROL=ignoredups
shopt -s histappend

_work_hist_dir=""
_work_host="$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || true)"
if [ -n "$_work_host" ]; then
    if [ "$(id -u)" -eq 0 ] && [ -d "/root/${_work_host}" ]; then
        _work_hist_dir="/root/${_work_host}"
    elif [ -d "${HOME}/${_work_host}" ]; then
        _work_hist_dir="${HOME}/${_work_host}"
    fi
fi

if [ -n "$_work_hist_dir" ]; then
    _work_user="${USER:-$(id -un)}"
    export HISTFILE="${_work_hist_dir}/.bash_history_${_work_user}"
    _WORK_HIST_LOG="${_work_hist_dir}/history_${_work_user}.log"
    _WORK_HIST_INIT=0
    _WORK_LAST_NUM=""

    _log_work_history() {
        local line trimmed num rest
        line="$(HISTTIMEFORMAT='%F %T ' history 1 2>/dev/null || true)"
        trimmed="${line#"${line%%[![:space:]]*}"}"
        num="${trimmed%%[[:space:]]*}"
        if [ "$_WORK_HIST_INIT" -eq 0 ]; then
            _WORK_HIST_INIT=1
            _WORK_LAST_NUM="$num"
            return 0
        fi
        if [ -n "$num" ] && [ "$num" != "$_WORK_LAST_NUM" ]; then
            _WORK_LAST_NUM="$num"
            history -a
            rest="${trimmed#"$num"}"
            rest="${rest#"${rest%%[![:space:]]*}"}"
            printf '%s\n' "$rest" >> "$_WORK_HIST_LOG" 2>/dev/null || true
        fi
    }
    PROMPT_COMMAND="_log_work_history${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
fi
HISTEOF

    as_root incus exec "$inst" -- tee /etc/profile.d/gui-env.sh >/dev/null <<'GUIEOF'
if [ -r /tmp/gui-env ] && [ -S /tmp/waypipe-perm.sock ]; then
    . /tmp/gui-env
fi
GUIEOF

    as_root incus exec "$inst" -- bash -ceu '
        chmod 0644 /etc/profile.d/wayland-java.sh /etc/profile.d/work-history.sh /etc/profile.d/gui-env.sh
        if [ -x /usr/bin/firefox-esr ] && [ ! -e /usr/bin/firefox ] && [ ! -e /usr/local/bin/firefox ]; then
            ln -s /usr/bin/firefox-esr /usr/local/bin/firefox
        fi
        if [ -x /usr/bin/ping ]; then
            setcap cap_net_raw+ep /usr/bin/ping 2>/dev/null || chmod u+s /usr/bin/ping 2>/dev/null || true
        fi
        for rc in /etc/bash.bashrc /etc/skel/.bashrc /home/kali/.bashrc /root/.bashrc; do
            touch "$rc"
            grep -q "work-history.sh" "$rc" || echo "[ -r /etc/profile.d/work-history.sh ] && . /etc/profile.d/work-history.sh" >> "$rc"
            grep -q "gui-env.sh" "$rc" || echo "[ -r /etc/profile.d/gui-env.sh ] && . /etc/profile.d/gui-env.sh" >> "$rc"
        done
        id kali >/dev/null 2>&1 && chown kali:kali /home/kali/.bashrc || true
    ' </dev/null

    if [[ -f "$SCRIPT_DIR/configs/bin/xclipc" ]]; then
        as_root incus file push --uid 0 --gid 0 --mode 0755 \
            "$SCRIPT_DIR/configs/bin/xclipc" "${inst}/usr/local/bin/xclipc" </dev/null
    fi
    if [[ -f "$SCRIPT_DIR/configs/bin/micro-clip" ]]; then
        as_root incus file push --uid 0 --gid 0 --mode 0755 \
            "$SCRIPT_DIR/configs/bin/micro-clip" "${inst}/usr/local/bin/micro-clip" </dev/null
    fi
    if [[ -f "$SCRIPT_DIR/configs/micro/settings.json" ]]; then
        as_root incus exec "$inst" -- mkdir -p /etc/skel/.config/micro /root/.config/micro /home/kali/.config/micro </dev/null
        for target_dir in /etc/skel/.config/micro /root/.config/micro; do
            as_root incus file push --uid 0 --gid 0 --mode 0644 \
                "$SCRIPT_DIR/configs/micro/settings.json" "${inst}${target_dir}/settings.json" </dev/null
        done
        if as_root incus exec "$inst" -- id kali </dev/null >/dev/null 2>&1; then
            as_root incus file push --uid 1000 --gid 1000 --mode 0644 \
                "$SCRIPT_DIR/configs/micro/settings.json" "${inst}/home/kali/.config/micro/settings.json" </dev/null
            as_root incus exec "$inst" -- chown -R kali:kali /home/kali/.config </dev/null
        fi
    fi
}

FF_XPI_CACHE=""
cleanup_ff_cache() {
    [[ -n "$FF_XPI_CACHE" && -d "$FF_XPI_CACHE" ]] && rm -rf "$FF_XPI_CACHE" || true
}
trap cleanup_ff_cache EXIT

install_firefox_addons() {
    local inst="$1"
    local policy_src="$SCRIPT_DIR/configs/firefox/policies.json"
    [[ -f "$policy_src" ]] || return 0

    if [[ -z "$FF_XPI_CACHE" ]]; then
        FF_XPI_CACHE="$(mktemp -d)"
        log "Downloading Firefox extensions (FoxyProxy, Wappalyzer, Cookie-Editor, HackTools, Multi-Account Containers)..."
        for slug in foxyproxy-standard wappalyzer cookie-editor hacktools multi-account-containers; do
            curl -fsSL --retry 3 -o "$FF_XPI_CACHE/${slug}.xpi" \
                "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi"
        done
    fi

    as_root incus exec "$inst" -- bash -ceu '
        mkdir -p /usr/local/share/firefox-extensions /usr/share/firefox-esr/distribution
        chmod 0755 /usr/local/share/firefox-extensions /usr/share/firefox-esr/distribution
    ' </dev/null
    for xpi in "$FF_XPI_CACHE"/*.xpi; do
        as_root incus file push --uid 0 --gid 0 --mode 0644 \
            "$xpi" "${inst}/usr/local/share/firefox-extensions/$(basename "$xpi")" </dev/null
    done
    as_root incus file push --uid 0 --gid 0 --mode 0644 \
        "$policy_src" "${inst}/usr/share/firefox-esr/distribution/policies.json" </dev/null
}

# 8. Build Golden Image (Kali Linux)
if [[ "$UPDATE_HOOKS" -eq 1 ]]; then
    log "Updating shell/history/GUI hooks in existing containers..."
    for inst in $(as_root incus list -f csv -c n); do
        was_stopped=0
        if [[ "$(as_root incus list "^${inst}$" -f csv -c s)" != "RUNNING" ]]; then
            was_stopped=1
            as_root incus start "$inst" </dev/null
        fi
        install_instance_hooks "$inst"
        if [[ "$MINIMAL_MODE" -eq 0 ]]; then
            install_firefox_addons "$inst"
        fi
        if [[ "$inst" == "$GOLDEN_NAME" ]]; then
            as_root incus stop "$inst" </dev/null
            if as_root incus snapshot list "$inst" -f csv -c n 2>/dev/null | grep -qx "clean"; then
                as_root incus snapshot delete "$inst" clean </dev/null
            fi
            as_root incus snapshot create "$inst" clean </dev/null
        elif [[ "$was_stopped" -eq 1 ]]; then
            as_root incus stop "$inst" </dev/null
        fi
    done
    log "Hooks updated."
    exit 0
fi

if [[ "$SKIP_GOLDEN" -eq 1 ]]; then
    log "Skipping Golden Image build (--skip-golden)."
    exit 0
fi

if [[ "$REBUILD_GOLDEN" -eq 1 ]] && as_root incus info "$GOLDEN_NAME" >/dev/null 2>&1; then
    log "Removing existing $GOLDEN_NAME (--rebuild-golden)..."
    as_root incus delete -f "$GOLDEN_NAME"
fi

if ! as_root incus info "$GOLDEN_NAME" >/dev/null 2>&1; then
    log "Launching $GOLDEN_NAME from images:kali/current..."
    as_root incus launch images:kali/current "$GOLDEN_NAME" </dev/null

    log "Waiting for network connectivity in $GOLDEN_NAME..."
    for _ in $(seq 1 30); do
        if as_root incus exec "$GOLDEN_NAME" -- getent hosts http.kali.org </dev/null >/dev/null 2>&1; then
            break
        fi
        sleep 2
    done

    if [[ "$MINIMAL_MODE" -eq 1 ]]; then
        PKGS=(sudo curl ca-certificates waypipe wl-clipboard xauth xwayland mesa-utils dbus-user-session firefox-esr iputils-ping)
        log "Minimal mode: updating Kali and installing ${#PKGS[@]} base/GUI packages..."
    else
        mapfile -t PKGS < <(grep -vE '^\s*(#|$)' "$TOOLS_FILE")
        log "Updating Kali and installing ${#PKGS[@]} packages from tools.txt..."
    fi
    as_root incus exec "$GOLDEN_NAME" -- bash -ceu "
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3
        apt-get full-upgrade -y -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3
        apt-get install -y --no-install-recommends -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3 ${PKGS[*]}
    " </dev/null

    log "Configuring pentest user (kali UID 1000), Wayland/Java env, and history logging in $GOLDEN_NAME..."
    as_root incus exec "$GOLDEN_NAME" -- bash -ceu '
        if ! id kali >/dev/null 2>&1; then
            useradd -m -u 1000 -s /bin/bash kali
        fi
        usermod -aG sudo,video,render kali 2>/dev/null || usermod -aG sudo,video kali
        echo "kali ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-kali-nopasswd
        chmod 0440 /etc/sudoers.d/90-kali-nopasswd
        apt-get clean
        rm -rf /var/lib/apt/lists/*
    ' </dev/null

    install_instance_hooks "$GOLDEN_NAME"
    if [[ "$MINIMAL_MODE" -eq 0 ]]; then
        install_firefox_addons "$GOLDEN_NAME"
    fi

    log "Stopping $GOLDEN_NAME and creating 'clean' baseline snapshot..."
    as_root incus stop "$GOLDEN_NAME"
    as_root incus snapshot create "$GOLDEN_NAME" clean
else
    log "$GOLDEN_NAME already exists (use --rebuild-golden to recreate)."
fi

log "Incus setup complete!"
if [[ ! -e /dev/kvm ]]; then
    warn "/dev/kvm not present on this host (nested virtualization disabled). Containers work; --vm instances require KVM."
fi
