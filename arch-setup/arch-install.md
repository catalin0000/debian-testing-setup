# Step 1: Encrypted Arch Install via `archinstall`

Boot the latest Arch Linux live ISO in **UEFI mode**.

## 1. Verify UEFI, Network, and Clock

```bash
cat /sys/firmware/efi/fw_platform_size
# Must print: 64

# If on Wi-Fi, connect via iwctl:
# iwctl station wlan0 connect "YOUR_SSID"

timedatectl set-ntp true
```

## 2. Launch `archinstall`

```bash
archinstall
```

Select the following options in the `archinstall` menu:

| Menu Option | Selection | Notes |
|---|---|---|
| **Mirrors / Locales** | Your region + `en_US.UTF-8` | Set keyboard layout & timezone too |
| **Disk configuration** | **Use a best-effort default partition layout** | Pick your target disk |
| ↳ Filesystem | **Btrfs** | Choose **default subvolume structure** (`@`, `@home`, `@log`, `@pkg`, `@.snapshots`) + **compression (`zstd`)** |
| **Disk encryption** | **LUKS** | Encrypt the root partition (`cryptroot`) and set your passphrase |
| **Bootloader** | **Limine** | Lightweight UEFI bootloader |
| **Unified kernel images** | **Enabled (`Yes`)** | Bundles kernel + initramfs + cmdline into signed-ready `.efi` UKIs in `/boot/EFI/Linux/` |
| **Profile** | **Minimal** | `./arch/setup-sway.sh` installs and themes the full Sway desktop |
| **Audio** | **PipeWire** | `./arch/setup-sway.sh` also ensures PipeWire + WirePlumber |
| **Network configuration** | **Use NetworkManager** | Configured with `openresolv` in Step 3 |
| **Root password / User account** | Create your user with **sudo (`wheel`)** | Keep a normal user account |
| **Additional packages** | `sbctl git micro` | Ready on first boot for Secure Boot & cloning this repo |

*(Optional: under **Kernels**, keep `linux` — or add `linux-lts` if you want a second UKI fallback.)*

Choose **Install**, wait for it to finish, then **Reboot** into your new system (keep Secure Boot **disabled** in UEFI until Step 2).

## Next up

[Step 2: Secure Boot (`sbctl` + Limine)](./secure-boot.md)
