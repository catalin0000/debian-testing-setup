# Step 3: Verify Base Setup & Deploy Workstation

## 1. Verify Btrfs, Encryption, Secure Boot, and Trim

```bash
lsblk
# Expect LUKS cryptroot -> Btrfs mounts (/, /home, /var/log, /var/cache/pacman/pkg)

mount -v | grep btrfs
btrfs subvolume list /

sudo sbctl status
# Setup Mode:  ✓ Disabled
# Secure Boot: ✓ Enabled

sudo sbctl verify
# All UKIs and Limine BOOTX64.EFI should show as signed

sudo systemctl enable --now fstrim.timer
```

## 2. Optional: Take a Clean Base Snapshot Before Desktop Setup

See [Step 4: Snapshots Setup (Timeshift)](./snapshots-setup.md) if you want a clean base snapshot before running the desktop/Incus scripts.

## 3. Deploy Sway + Incus + Split-Tunnel VPN

```bash
git clone git@github.com:catalin0000/debian-testing-setup.git
cd debian-testing-setup

./arch/setup-sway.sh
./arch/setup-incus.sh

# Optional: host Firefox FoxyProxy + Multi-Account Containers + netns vpn-proxy CLI
./arch/setup-firefox-vpn.sh
```

Reboot or start `greetd` (`sudo systemctl start greetd`) to log into Sway.
