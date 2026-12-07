#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/sbin:/sbin:${PATH}"

DRY_RUN=0
AUTO_YES=0
PURGE_DATA="ask"   # ask | yes | no

log()  { printf '\033[1;34m[cleanup-lxd]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[cleanup-lxd]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[cleanup-lxd] Error:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: cleanup-lxd.sh [options]

Detect and clean up an existing LXD installation (native apt/pacman packages
and/or Snap LXD) before running debian/setup-incus.sh or arch/setup-incus.sh.

Note: If you want to migrate LXD instances via 'lxd-to-incus' instead of
removing LXD, do NOT run this script or setup-incus.sh first.

Options:
  --dry-run       Show detected LXD instances, services, packages, snaps, and data paths only
  --purge-data    Delete LXD storage pools (including LXD LVM LVs/VGs) and state directories without prompting
  --keep-data     Keep /var/lib/lxd, LVM storage pools, and LXD configs (packages/services removed only)
  -y, --yes       Proceed with service/package removal without prompting (still asks on data unless --purge-data/--keep-data)
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)    DRY_RUN=1 ;;
        --purge-data) PURGE_DATA="yes" ;;
        --keep-data)  PURGE_DATA="no" ;;
        -y|--yes)     AUTO_YES=1 ;;
        -h|--help)    usage; exit 0 ;;
        *)            die "Unknown option: $1 (see --help)" ;;
    esac
    shift
done

TARGET_USER="${SUDO_USER:-$USER}"
if [[ "$TARGET_USER" == "root" ]]; then
    die "Run as your normal user (with sudo), not directly as root."
fi
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"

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

pkg_installed() {
    local p="$1"
    if [[ "$DISTRO" == "debian" ]]; then
        dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q "install ok installed"
    else
        pacman -Qq "$p" >/dev/null 2>&1
    fi
}

# --- 1. Detect LXD Services, Snaps, Packages, Instances, and Bridges ---
LXD_UNITS=(lxd.service lxd.socket lxd-containers.service snap.lxd.daemon.service snap.lxd.daemon.unix.socket snap.lxd.user-daemon.service snap.lxd.user-daemon.unix.socket)
ENABLED_UNITS=()
ACTIVE_UNITS=()

for u in "${LXD_UNITS[@]}"; do
    systemctl is-enabled --quiet "$u" 2>/dev/null && ENABLED_UNITS+=("$u") || true
    systemctl is-active --quiet "$u" 2>/dev/null && ACTIVE_UNITS+=("$u") || true
done

FOUND_PKGS=()
for p in lxd lxd-lts lxd-client lxd-agent lxd-tools; do
    pkg_installed "$p" && FOUND_PKGS+=("$p") || true
done

HAS_SNAP_LXD=0
if command -v snap >/dev/null 2>&1 && snap list lxd >/dev/null 2>&1; then
    HAS_SNAP_LXD=1
fi

LXD_INSTANCES=""
LXC_BIN=""
if [[ -x /snap/bin/lxc ]]; then
    LXC_BIN="/snap/bin/lxc"
elif command -v lxc >/dev/null 2>&1 && ! lxc --version 2>/dev/null | grep -qi '^incus'; then
    LXC_BIN="$(command -v lxc)"
fi

LXD_POOLS_DESC=()
LXD_LVM_VGS=()
LXD_THINPOOLS=(LXDThinPool)
LXD_LOOP_DEVS=()

add_unique() {
    local val="$1" arr_name="$2"
    local -n ref="$arr_name"
    local item
    for item in "${ref[@]:-}"; do
        [[ "$item" == "$val" ]] && return 0
    done
    ref+=("$val")
}

if [[ -n "$LXC_BIN" ]] && [[ ${#ACTIVE_UNITS[@]} -gt 0 ]]; then
    LXD_INSTANCES="$("$LXC_BIN" list --format csv -c ns </dev/null 2>/dev/null \
        || sudo -n "$LXC_BIN" list --format csv -c ns </dev/null 2>/dev/null \
        || true)"
    pools_json="$("$LXC_BIN" storage list --format json </dev/null 2>/dev/null \
        || sudo -n "$LXC_BIN" storage list --format json </dev/null 2>/dev/null \
        || true)"
    if [[ -n "$pools_json" ]] && command -v jq >/dev/null 2>&1 && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$pools_json"; then
        while IFS=$'\t' read -r pname pdrv pvg ptp psrc; do
            [[ -n "$pname" ]] || continue
            LXD_POOLS_DESC+=("${pname} (${pdrv}${pvg:+, vg=${pvg}}${psrc:+, source=${psrc}})")
            if [[ "$pdrv" == "lvm" && -n "$pvg" ]]; then
                add_unique "$pvg" LXD_LVM_VGS
                [[ -n "$ptp" ]] && add_unique "$ptp" LXD_THINPOOLS
            fi
        done < <(jq -r '.[] | [.name, .driver, (.config["lvm.vg_name"] // (if .driver=="lvm" then (.config.source // .name) else "" end) // ""), (.config["lvm.thinpool_name"] // ""), (.config.source // "")] | @tsv' <<<"$pools_json" || true)
    fi
fi

# Detect loop devices backing LXD disk images even if LXD is stopped
if command -v losetup >/dev/null 2>&1; then
    while IFS= read -r ldev; do
        [[ -n "$ldev" ]] && add_unique "$ldev" LXD_LOOP_DEVS
    done < <(losetup -ln -O NAME,BACK-FILE 2>/dev/null | awk '$2 ~ /^\/var\/(lib|snap)\/lxd\// {print $1}' || true)
fi

is_lxd_thinpool() {
    local name="$1" tp
    for tp in "${LXD_THINPOOLS[@]}"; do
        [[ "$name" == "$tp" ]] && return 0
    done
    return 1
}

is_lxd_lv() {
    local name="$1"
    is_lxd_thinpool "$name" && return 0
    [[ "$name" =~ ^(containers|images|custom|virtual-machines|deleted)_ ]] && return 0
    return 1
}

# Fallback LVM detection (LXDThinPool / containers_* / LVs on LXD loop devices)
LVM_NEEDS_SUDO=0
if command -v lvs >/dev/null 2>&1; then
    lvs_out=""
    if lvs_out="$(lvs --noheadings -o vg_name,lv_name --separator ':' 2>/dev/null)"; then
        :
    elif lvs_out="$(sudo -n lvs --noheadings -o vg_name,lv_name --separator ':' 2>/dev/null)"; then
        :
    else
        lvs_out=""
        [[ $EUID -ne 0 ]] && LVM_NEEDS_SUDO=1
    fi
    while IFS=: read -r vgn lvn; do
        vgn="${vgn//[[:space:]]/}"
        lvn="${lvn//[[:space:]]/}"
        [[ -n "$vgn" && -n "$lvn" ]] || continue
        if is_lxd_lv "$lvn"; then
            add_unique "$vgn" LXD_LVM_VGS
        fi
    done <<<"$lvs_out"
fi
if command -v pvs >/dev/null 2>&1 && [[ ${#LXD_LOOP_DEVS[@]} -gt 0 ]]; then
    pvs_out="$(pvs --noheadings -o pv_name,vg_name --separator ':' 2>/dev/null \
        || sudo -n pvs --noheadings -o pv_name,vg_name --separator ':' 2>/dev/null \
        || true)"
    while IFS=: read -r pv vg; do
        pv="${pv//[[:space:]]/}"
        vg="${vg//[[:space:]]/}"
        [[ -n "$vg" ]] || continue
        for ld in "${LXD_LOOP_DEVS[@]}"; do
            if [[ "$pv" == "$ld" ]]; then
                add_unique "$vg" LXD_LVM_VGS
            fi
        done
    done <<<"$pvs_out"
fi

HAS_LXDBR0=0
ip link show lxdbr0 >/dev/null 2>&1 && HAS_LXDBR0=1 || true

DATA_PATHS=()
for dp in /var/lib/lxd /var/log/lxd /etc/lxd /var/snap/lxd "${TARGET_HOME}/.config/lxc"; do
    [[ -e "$dp" || -L "$dp" ]] && DATA_PATHS+=("$dp")
done

# --- Summary ---
echo ""
log "Detected LXD state ($DISTRO):"
echo "  Systemd units (enabled): ${ENABLED_UNITS[*]:-none}"
echo "  Systemd units (active):  ${ACTIVE_UNITS[*]:-none}"
echo "  Native LXD packages:     ${FOUND_PKGS[*]:-none}"
echo "  Snap LXD installed:      $([[ "$HAS_SNAP_LXD" -eq 1 ]] && echo yes || echo no)"
echo "  Bridge 'lxdbr0' present: $([[ "$HAS_LXDBR0" -eq 1 ]] && echo yes || echo no)"
echo "  LXD storage pools:       ${LXD_POOLS_DESC[*]:-none}"
if [[ ${#LXD_LVM_VGS[@]} -gt 0 ]]; then
    echo "  LXD LVM volume groups:   ${LXD_LVM_VGS[*]}"
elif [[ "$LVM_NEEDS_SUDO" -eq 1 ]]; then
    echo "  LXD LVM volume groups:   (run with sudo to inspect host LVM)"
else
    echo "  LXD LVM volume groups:   none"
fi
echo "  LXD loop devices:        ${LXD_LOOP_DEVS[*]:-none}"
echo "  LXD state/data paths:    ${DATA_PATHS[*]:-none}"
if [[ -n "$LXD_INSTANCES" ]]; then
    echo ""
    warn "Existing LXD instances detected:"
    while IFS= read -r row; do
        [[ -n "$row" ]] && echo "    - $row"
    done <<<"$LXD_INSTANCES"
    warn "Export or back up any containers you want to keep before purging LXD data!"
fi
echo ""

if [[ "$DRY_RUN" -eq 1 ]]; then
    log "Dry run complete — no changes made."
    exit 0
fi

if [[ ${#ENABLED_UNITS[@]} -eq 0 && ${#ACTIVE_UNITS[@]} -eq 0 && ${#FOUND_PKGS[@]} -eq 0 && "$HAS_SNAP_LXD" -eq 0 && "$HAS_LXDBR0" -eq 0 && ${#LXD_LVM_VGS[@]} -eq 0 && ${#LXD_LOOP_DEVS[@]} -eq 0 && ${#DATA_PATHS[@]} -eq 0 ]]; then
    if [[ "$LVM_NEEDS_SUDO" -eq 1 ]]; then
        log "No LXD services/packages/data found unprivileged (run 'sudo $0' if an orphaned LVM pool remains)."
    else
        log "No LXD installation or remnants found. Ready for setup-incus.sh."
    fi
    exit 0
fi

# Refresh LVM/loop detection with sudo before cleanup if we didn't have privileges earlier
cleanup_lvm_and_data() {
    # 1. Re-scan loop devices and LXD LVM VGs as root so nothing is missed
    local ld vgn lvn pv vg
    if command -v losetup >/dev/null 2>&1; then
        while IFS= read -r ld; do
            [[ -n "$ld" ]] && add_unique "$ld" LXD_LOOP_DEVS
        done < <(as_root losetup -ln -O NAME,BACK-FILE 2>/dev/null | awk '$2 ~ /^\/var\/(lib|snap)\/lxd\// {print $1}' || true)
    fi
    if command -v lvs >/dev/null 2>&1; then
        while IFS=: read -r vgn lvn; do
            vgn="${vgn//[[:space:]]/}"
            lvn="${lvn//[[:space:]]/}"
            [[ -n "$vgn" && -n "$lvn" ]] || continue
            if is_lxd_lv "$lvn"; then
                add_unique "$vgn" LXD_LVM_VGS
            fi
        done < <(as_root lvs --noheadings -o vg_name,lv_name --separator ':' 2>/dev/null || true)
    fi
    if command -v pvs >/dev/null 2>&1 && [[ ${#LXD_LOOP_DEVS[@]} -gt 0 ]]; then
        while IFS=: read -r pv vg; do
            pv="${pv//[[:space:]]/}"
            vg="${vg//[[:space:]]/}"
            [[ -n "$vg" ]] || continue
            for ld in "${LXD_LOOP_DEVS[@]}"; do
                [[ "$pv" == "$ld" ]] && add_unique "$vg" LXD_LVM_VGS
            done
        done < <(as_root pvs --noheadings -o pv_name,vg_name --separator ':' 2>/dev/null || true)
    fi

    # 2. Unmount any mounts under /var/lib/lxd or /var/snap/lxd before LVM/dir removal
    while IFS= read -r mnt; do
        [[ -n "$mnt" ]] || continue
        log "Unmounting $mnt..."
        as_root umount -R "$mnt" 2>/dev/null || as_root umount -l "$mnt" 2>/dev/null || true
    done < <(findmnt -rn -o TARGET 2>/dev/null | awk '/^\/var\/(lib|snap)\/lxd(\/|$)/' | sort -r || true)

    # 3. Clean up LXD LVM LVs / dedicated VGs / backing loop devices
    for vg in "${LXD_LVM_VGS[@]+"${LXD_LVM_VGS[@]}"}"; do
        [[ -n "$vg" ]] || continue
        as_root vgs "$vg" >/dev/null 2>&1 || continue

        local lxd_lvs=() non_lxd_lvs=()
        while IFS= read -r lv; do
            lv="${lv//[[:space:]]/}"
            [[ -n "$lv" ]] || continue
            if is_lxd_lv "$lv"; then
                lxd_lvs+=("$lv")
            else
                non_lxd_lvs+=("$lv")
            fi
        done < <(as_root lvs --noheadings -o lv_name "$vg" 2>/dev/null || true)

        # Unmount any LVs belonging to this VG's LXD LVs just in case mounted elsewhere
        for lv in "${lxd_lvs[@]+"${lxd_lvs[@]}"}"; do
            [[ -n "$lv" ]] || continue
            while IFS= read -r mnt; do
                [[ -n "$mnt" ]] && as_root umount -R "$mnt" 2>/dev/null || true
            done < <(findmnt -rn -S "/dev/${vg}/${lv}" -o TARGET 2>/dev/null || true)
        done

        # Remove thin LVs first, then thinpool, then remaining LXD LVs
        for lv in "${lxd_lvs[@]+"${lxd_lvs[@]}"}"; do
            [[ -n "$lv" ]] || continue
            is_lxd_thinpool "$lv" && continue
            log "Removing LXD logical volume ${vg}/${lv}..."
            as_root lvremove -f "${vg}/${lv}" 2>/dev/null || true
        done
        for lv in "${lxd_lvs[@]+"${lxd_lvs[@]}"}"; do
            [[ -n "$lv" ]] || continue
            is_lxd_thinpool "$lv" || continue
            log "Removing LXD thin pool ${vg}/${lv}..."
            as_root lvremove -f "${vg}/${lv}" 2>/dev/null || true
        done

        # Only remove the VG itself if NO non-LXD logical volumes remain on it
        local remaining_lvs
        remaining_lvs="$(as_root lvs --noheadings -o lv_name "$vg" 2>/dev/null | tr -d '[:space:]' || true)"
        if [[ ${#non_lxd_lvs[@]} -eq 0 && -z "$remaining_lvs" ]]; then
            local vg_pvs=()
            while IFS= read -r pv; do
                pv="${pv//[[:space:]]/}"
                [[ -n "$pv" ]] && vg_pvs+=("$pv")
            done < <(as_root pvs --noheadings -o pv_name -S "vg_name=${vg}" 2>/dev/null || true)

            log "Removing dedicated LXD volume group '${vg}'..."
            as_root vgremove -f "$vg" 2>/dev/null || true
            for pv in "${vg_pvs[@]+"${vg_pvs[@]}"}"; do
                [[ -n "$pv" ]] && as_root pvremove -ff -y "$pv" 2>/dev/null || true
            done
        elif [[ ${#non_lxd_lvs[@]} -gt 0 ]]; then
            warn "Kept VG '${vg}' because non-LXD logical volumes exist (${non_lxd_lvs[*]})."
        fi
    done

    for ld in "${LXD_LOOP_DEVS[@]+"${LXD_LOOP_DEVS[@]}"}"; do
        [[ -n "$ld" ]] || continue
        log "Detaching LXD loop device ${ld}..."
        as_root losetup -d "$ld" 2>/dev/null || true
    done

    # 4. Delete state/data directories & nested Btrfs subvolumes
    for dp in "${REMAINING_DATA[@]+"${REMAINING_DATA[@]}"}"; do
        [[ -n "$dp" ]] || continue
        log "Removing $dp..."
        if command -v btrfs >/dev/null 2>&1 && [[ -d "$dp" ]] && [[ "$(stat -f -c %T "$dp" 2>/dev/null || true)" == "btrfs" ]]; then
            while IFS= read -r sub; do
                [[ -n "$sub" ]] && as_root btrfs subvolume delete "$sub" 2>/dev/null || true
            done < <(as_root find "$dp" -depth -type d -inum 256 2>/dev/null || true)
        fi
        as_root rm -rf "$dp"
    done
}

if [[ "$AUTO_YES" -eq 0 ]]; then
    read -r -p "Stop/disable LXD services and remove LXD packages/snap? [y/N]: " ans
    [[ "${ans:-n}" =~ ^[Yy]$ ]] || { log "Aborted — no changes made."; exit 0; }
fi

# --- 2. Stop & Disable LXD Services ---
for u in "${ACTIVE_UNITS[@]+"${ACTIVE_UNITS[@]}"}"; do
    [[ -n "$u" ]] || continue
    log "Stopping $u..."
    as_root systemctl stop "$u" 2>/dev/null || true
done
for u in "${ENABLED_UNITS[@]+"${ENABLED_UNITS[@]}"}"; do
    [[ -n "$u" ]] || continue
    log "Disabling $u..."
    as_root systemctl disable "$u" 2>/dev/null || true
done

# --- 3. Remove Packages & Snap ---
if [[ "$HAS_SNAP_LXD" -eq 1 ]]; then
    if [[ "$PURGE_DATA" == "yes" ]]; then
        log "Removing LXD snap (--purge)..."
        as_root snap remove --purge lxd
    else
        log "Removing LXD snap (keeping snapshot unless --purge-data)..."
        as_root snap remove lxd
    fi
fi

if [[ ${#FOUND_PKGS[@]} -gt 0 ]]; then
    if [[ "$DISTRO" == "debian" ]]; then
        MANUAL_PROTECT=()
        for crit in btrfs-progs dnsmasq-base nftables iproute2 uidmap bridge-utils network-manager openssh-server sudo curl jq; do
            pkg_installed "$crit" && MANUAL_PROTECT+=("$crit")
        done
        [[ ${#MANUAL_PROTECT[@]} -gt 0 ]] && as_root apt-mark manual "${MANUAL_PROTECT[@]}" >/dev/null 2>&1 || true

        log "Purging LXD packages (${FOUND_PKGS[*]})..."
        as_root env DEBIAN_FRONTEND=noninteractive apt-get purge -y "${FOUND_PKGS[@]}"
        as_root env DEBIAN_FRONTEND=noninteractive apt-get autoremove -y --purge
    else
        EXPLICIT_PROTECT=()
        for crit in btrfs-progs dnsmasq nftables iptables-nft iproute2 qemu-base edk2-ovmf swtpm squashfs-tools networkmanager openssh sudo curl jq; do
            pkg_installed "$crit" && EXPLICIT_PROTECT+=("$crit")
        done
        [[ ${#EXPLICIT_PROTECT[@]} -gt 0 ]] && as_root pacman -D --asexplicit "${EXPLICIT_PROTECT[@]}" >/dev/null 2>&1 || true

        log "Removing LXD packages (${FOUND_PKGS[*]})..."
        as_root pacman -Rns --noconfirm "${FOUND_PKGS[@]}"
    fi
fi

# --- 4. Remove Leftover Bridge & Optional State/Data ---
if ip link show lxdbr0 >/dev/null 2>&1; then
    log "Removing leftover bridge lxdbr0..."
    as_root ip link set lxdbr0 down 2>/dev/null || true
    as_root ip link del lxdbr0 2>/dev/null || true
fi

REMAINING_DATA=()
for dp in /var/lib/lxd /var/log/lxd /etc/lxd /var/snap/lxd "${TARGET_HOME}/.config/lxc"; do
    [[ -e "$dp" || -L "$dp" ]] && REMAINING_DATA+=("$dp")
done

if [[ ${#REMAINING_DATA[@]} -gt 0 || ${#LXD_LVM_VGS[@]} -gt 0 || ${#LXD_LOOP_DEVS[@]} -gt 0 ]]; then
    purge="$PURGE_DATA"
    if [[ "$purge" == "ask" ]]; then
        echo ""
        [[ ${#LXD_LVM_VGS[@]} -gt 0 ]] && echo "Detected LXD LVM volume groups: ${LXD_LVM_VGS[*]}"
        [[ ${#LXD_LOOP_DEVS[@]} -gt 0 ]] && echo "Detected LXD loop devices:      ${LXD_LOOP_DEVS[*]}"
        [[ ${#REMAINING_DATA[@]} -gt 0 ]] && echo "Remaining LXD state/data paths:  ${REMAINING_DATA[*]}"
        read -r -p "Delete these LXD LVM pools and data/config directories (destroys any LXD containers inside them)? [y/N]: " p_ans
        [[ "${p_ans:-n}" =~ ^[Yy]$ ]] && purge="yes" || purge="no"
    fi

    if [[ "$purge" == "yes" ]]; then
        cleanup_lvm_and_data
    else
        log "Kept LXD storage/data (${REMAINING_DATA[*]:-none})."
    fi
fi

echo ""
log "LXD cleanup complete!"
log "Next: run ./debian/setup-incus.sh (Debian) or ./arch/setup-incus.sh (Arch)."
