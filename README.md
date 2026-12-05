# Debian Testing Pentest Workstation Setup

Reproducible Debian 13 (`trixie`) workstation with LUKS2 + Btrfs, a Catppuccin Mocha **Sway** (Wayland) desktop, native **Incus** on Btrfs CoW storage, a **Kali Linux** Golden Image, shared `/repos` and per-engagement `/work` mounts, and the `container` management CLI.

---

## 1. Base Debian Installation (Steps 1–7)

Follow the existing guides in order to install minimal Debian on LUKS2 + LVM + Btrfs (`@` and `@home` subvolumes):

1. [debian-install.md](./debian-setup/debian-install.md) — Encrypted LVM + Btrfs installation
2. [btrfs-setup.md](./debian-setup/btrfs-setup.md) — Create `@` and `@home` subvolumes
3. [fstab-setup.md](./debian-setup/fstab-setup.md) — Configure `/etc/fstab` (`compress=zstd:1`)
4. [chroot-grub-setup.md](./debian-setup/chroot-grub-setup.md) — Update `initramfs` and GRUB
5. [verify.md](./debian-setup/verify.md) — Verify mounts and `fstrim.timer`
6. *(Optional on laptop)* [snapshots-setup.md](./debian-setup/snapshots-setup.md) & [snapshots-test.md](./debian-setup/snapshots-test.md) — Host OS snapshots via Timeshift

---

## 2. Workstation Setup

Clone this repo as your normal user (with `sudo` access) and run:

**Debian 13 (`trixie`):**
```bash
./debian/setup-sway.sh
./debian/setup-incus.sh
# Optional: isolated per-tab host Firefox VPN split-tunneling
./debian/setup-firefox-vpn.sh
```

**Arch Linux** (see [`arch-setup/`](./arch-setup/arch-install.md) for `archinstall` LUKS2 + Btrfs + Limine + `sbctl` Secure Boot + Timeshift):
```bash
./arch/setup-sway.sh
./arch/setup-incus.sh
# Optional: isolated per-tab host Firefox VPN split-tunneling
./arch/setup-firefox-vpn.sh
```

Log out or reboot into the **greetd + gtkgreet** graphical login screen to start Sway.

### What Each Script Configures

- **`debian/setup-sway.sh`** / **`arch/setup-sway.sh`**
  - Installs **Sway**, **greetd + gtkgreet** (Wayland graphical login manager), **Waybar** (top bar: focused window, containers, disk storage, CPU/RAM, volume, battery with charging/plugged status, NetworkManager tray; bottom bar: workspaces, clock, backlight, active VPN IP, Wi-Fi/Ethernet IPv4/CIDR with click-to-toggle IPv6), **Wofi**, **Alacritty**, **Mako**, **Swaylock/Swayidle**, **XWayland**, **waypipe**, **wl-clipboard**, **`xclipc`**, **`micro`**, **plain Dark-theme `firefox-esr`**, **PipeWire** + `xdg-desktop-portal-wlr`, **`brightness-udev`** (`video` group backlight control), and **NetworkManager** + **`openresolv`** (`rc-manager=resolvconf`).
  - Deploys Catppuccin Mocha configs from [`configs/`](./configs) into `~/.config/` and `/etc/greetd/`, and generates `~/.config/sway/wallpaper.png`.
  - Sets `_JAVA_AWT_WM_NONREPARENTING=1` and `MOZ_ENABLE_WAYLAND=1` for Burp Suite / Java and browsers.
  - Safely migrates `ifupdown` DHCP interfaces in `/etc/network/interfaces` to `NetworkManager` (backup at `/etc/network/interfaces.pre-nm.bak`).

- **`debian/setup-incus.sh`** / **`arch/setup-incus.sh`**
  - Creates dedicated top-level Btrfs subvolumes **`@incus`** (mounted at `/var/lib/incus`), **`@work`** (mounted at `/work`), and **`@repos`** (mounted at `/repos`) with `compress=zstd:1` and qgroups disabled so host `@` Timeshift snapshots/rollbacks never touch container/VM storage, repos, or engagement data.
  - Installs Incus, QEMU/OVMF/SWTPM/virt-viewer, `dnsmasq-base`, `nftables`, and enables `btrfsmaintenance` timers (`btrfs-scrub.timer`, `btrfs-balance.timer`, `btrfs-trim.timer`).
  - Configures Incus profiles:
    - `default`: Btrfs CoW pool, `incusbr0` NAT (`10.100.0.1/24`), and host `/repos` mounted read-only at `/repos` inside instances.
    - `lan-bridge`: Bridges `eth0` onto host `br0` (`br0` is **not** kept up permanently; `container` creates and tears it down on-demand).
    - `gui-wayland`: Maps host UID/GID (`1000`) and passes `/dev/dri` GPU devices when available, plus adds `root:<uid>:1` to `/etc/subuid` and `/etc/subgid`.
  - When `container new <name>` creates an instance, it automatically creates `/work/<name>` on the host and mounts it read-write inside the container at both `/home/kali/<name>` and `/root/<name>` (preserved on `container rm` unless `--purge-work` is passed). Inside containers, bash `history` uses human-readable timestamps (`HISTTIMEFORMAT="%F %T "`), commands log to `/work/<name>/history_<user>.log`, and `xclipc` copies straight to the host Sway clipboard (via `wl-copy` under Waypipe or OSC 52 in plain terminal shells).
  - Builds **`kali-golden`** from `images:kali/current` using [`tools.txt`](./tools.txt) (plus Dark-theme `firefox-esr` with offline-cached, toolbar-pinned FoxyProxy, Wappalyzer, Cookie-Editor, HackTools, and Multi-Account Containers), creates snapshot `kali-golden/clean`, and installs `/usr/local/bin/container`.
  - Supports `--rebuild-golden` (recreate `kali-golden`), `--minimal` (minimal base packages for fast testing), `--update-hooks` (sync shell/history/`xclipc`/Firefox hooks into existing containers), and `--skip-golden` (update profiles/CLI only).

- **`debian/setup-firefox-vpn.sh`** / **`arch/setup-firefox-vpn.sh` & `vpn-proxy`**
  - Ensures `firefox-esr` is installed with Dark theme + toolbar-pinned **FoxyProxy** and **Firefox Multi-Account Containers** (without container pentest tools).
  - Installs `/usr/local/bin/vpn-proxy` (`microsocks` + `socat` + `openvpn`/`wireguard-tools` in an isolated `ip netns`) so host routes stay untouched while specific Firefox tabs/containers route through `SOCKS5 127.0.0.1:<port>`.

- **`helpers/`** — Standalone utility scripts ([touchpad-scroll.sh](./helpers/touchpad-scroll.sh) for traditional/natural scroll direction, etc.).

---

## 3. `container` CLI Usage

```text
container new <name> [--vm] [--bridge]   CoW clone from kali-golden/clean & open shell (NAT default; --no-shell to skip)
container [shell] <name> [--root]        Open interactive shell (auto-starts if stopped)
container gui <name> [cmd...]            Launch GUI app via waypipe + Xwayland (default: firefox-esr)
container gui <name> --permanent|--off   Keep persistent waypipe tunnel so you can run GUI apps from shell
container bridge <name> on|off           Toggle lan-bridge (creates/removes host br0 on-demand)
container host-bridge on|off|status      Manually toggle or inspect host br0 bridge
container start|stop <name>              Start or stop an instance
container snap <name> [snap-name]        Create Btrfs snapshot
container restore <name> [snap-name]     Restore snapshot (lists snapshots if omitted)
container rm <name> [-f|--force]         Delete instance and its snapshots
container ls [--all] [--names]           List instances, network mode, IP, and idle time (flags >=90d)
container prune [--days 90] [--dry-run]  Interactive archive/delete/stop for idle instances
container update-golden [--tools <file>] Update golden image (apt full-upgrade) & refresh clean snap
container seal-golden [--vm]             Stop golden image, rotate clean -> pre-update, seal new clean
```

### Common Workflows

```bash
# Start a new NAT-isolated engagement container (auto-drops into shell; run OpenVPN/WireGuard inside it)
container new acme-2026

# Launch Burp Suite or Firefox from inside the container onto host Sway
container gui acme-2026 burpsuite
container gui acme-2026 firefox-esr

# Or enable persistent GUI forwarding so you can run GUI apps directly from inside the shell
container gui acme-2026 --permanent
container acme-2026   # inside shell: firefox &  or  burpsuite &

# Temporarily bridge onto physical Ethernet for heavy nmap/Nessus scans, then revert
container bridge acme-2026 on
container bridge acme-2026 off

# Snapshot before risky exploit/tooling changes
container snap acme-2026 pre-exploit
container restore acme-2026 pre-exploit

# Launch a KVM VM (requires /dev/kvm) or Windows VM
container new win11 --vm --bridge
incus console --type=vga win11

# Review and archive engagements >= 90 days old
container ls
container prune

# Monthly Golden Image update (preserves previous clean as pre-update before upgrading)
container update-golden
container update-golden --tools ./tools.txt

# Manual Golden Image update (e.g., installing or updating Burp Suite Pro)
incus file push ./burpsuite_pro_linux.sh kali-golden/tmp/   # or download inside shell
container gui kali-golden bash /tmp/burpsuite_pro_linux.sh  # or: container shell kali-golden
container seal-golden                                       # stops kali-golden & seals new clean snap
```

---

## 4. Sway Keybindings Quick Reference (`$mod` = `Super`)

| Keybinding | Action |
|---|---|
| `$mod + Return` | Alacritty terminal |
| `$mod + d` | Wofi app launcher (`drun`) |
| `$mod + Shift + d` | Wofi command runner (`run`) |
| `$mod + p` | Quick Incus container menu (Shell or Firefox) |
| `$mod + Shift + q` | Kill focused window |
| `$mod + Arrows` or `$mod + Alt + h/j/k/l` | Focus window |
| `$mod + Shift + Arrows` or `$mod + Alt + Shift + h/j/k/l` | Move window |
| `$mod + 1..0` / `$mod + Shift + 1..0` | Switch / move to workspace 1–10 |
| `$mod + Tab` then `(Shift+)1..0` (or `$mod + Ctrl + (Shift+)1..0`) | Switch / move to workspace 11–20 |
| `$mod + b` / `$mod + v` | Horizontal / vertical split |
| `$mod + s` / `w` / `e` / `f` | Stacking / tabbed / split / fullscreen |
| `$mod + Shift + Space` | Toggle floating |
| `$mod + r` | Resize mode |
| `Print` / `Ctrl + Print` / `Shift + Print` | Region edit (`swappy`) / full edit / instant full screenshot (`~/Pictures/Screenshots`) |
| `$mod + l` | Lock screen (`swaylock`) |
| `$mod + Shift + c` | Reload Sway config |
| `$mod + Shift + e` | Exit Sway |

---

## 5. Real Laptop Deployment Checklist (AMD + Secure Boot + Wi-Fi)

1. **BIOS / Firmware**
   - Enable **SVM Mode** (AMD virtualization) and **IOMMU** for KVM (`--vm` and Windows VM).
   - Keep **Secure Boot** enabled (Debian `shim-signed` + `grub-efi-amd64-signed` work out of the box).
2. **Base OS & Hardware Firmware**
   - Install Debian 13 (`trixie`) following Steps 1–5.
   - Verify `non-free-firmware` is in `/etc/apt/sources.list` and install AMD GPU/Wi-Fi firmware if missing:
     ```bash
     sudo apt install -y firmware-amd-graphics firmware-linux-nonfree
     ```
   - Verify KVM and AMD iGPU render node exist after boot:
     ```bash
     ls -l /dev/kvm /dev/dri/renderD128
     ```
3. **Run Setup Scripts**
   - Run `./debian/setup-sway.sh` (or `./arch/setup-sway.sh`) first so `NetworkManager` is active, then connect to Wi-Fi via `nmtui` or `nm-applet`.
   - Run `./debian/setup-incus.sh` (or `./arch/setup-incus.sh`). Host networking stays unbridged by default; `container bridge <name> on` (or `container new --bridge`) brings up `br0` on your wired NIC on-demand and tears it back down once no bridged instances remain.
4. **Timeshift (Host Rollback Protection)**
   - Configure Timeshift per [debian-setup/snapshots-setup.md](./debian-setup/snapshots-setup.md) (or [arch-setup/snapshots-setup.md](./arch-setup/snapshots-setup.md)). Because Incus lives on the top-level `@incus` subvolume, Timeshift snapshots of `@` and `@home` will not bloat or roll back your containers.
5. **Windows VM (Optional)**
   - Download a Windows ISO, create an Incus VM (`incus init win11 --empty --vm -c limits.cpu=4 -c limits.memory=8GiB -c security.secureboot=true -d root,size=80GiB`), add a TPM (`incus config device add win11 tpm tpm`), attach the ISO + VirtIO drivers, and view via `incus console --type=vga win11`.
6. **90-Day Retention Routine**
   - Stop containers between sessions (`container stop <name>`) to free RAM/CPU while keeping CoW state compressed with `zstd:1`.
   - Periodically run `container ls` and `container prune` to export `.tar.zst` archives of `>=90d` assessments before removing them.
