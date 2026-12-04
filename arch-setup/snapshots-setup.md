# Step 4: Host Snapshots with Timeshift (`@` and `@home`)

`archinstall`'s default Btrfs layout creates `@` and `@home`, which matches Timeshift's BTRFS requirement out of the box.

## 1. Install Timeshift & Enable Cronie

`timeshift` is in `extra` and pulls `cronie` as a dependency automatically. Unlike Debian, Arch does not auto-enable systemd services on install, so enable `cronie.service` if you want scheduled/boot snapshots to run:

```bash
sudo pacman -S --needed timeshift
sudo systemctl enable --now cronie.service
```

## 2. Headless CLI Setup

Find the Btrfs root device UUID:

```bash
ROOT_DEV="$(findmnt -n -o SOURCE / | sed 's/\[.*\]//')"
ROOT_UUID="$(sudo blkid -s UUID -o value "$ROOT_DEV")"
echo "$ROOT_DEV -> $ROOT_UUID"
```

Write `/etc/timeshift/timeshift.json` (BTRFS mode, includes `@home`):

```bash
sudo mkdir -p /etc/timeshift
sudo tee /etc/timeshift/timeshift.json >/dev/null <<EOF
{
  "backup_device_uuid" : "${ROOT_UUID}",
  "parent_device_uuid" : "",
  "do_first_run" : "false",
  "btrfs_mode" : "true",
  "include_btrfs_home" : "true",
  "stop_cron_emails" : "true",
  "schedule_monthly" : "true",
  "schedule_weekly" : "true",
  "schedule_daily" : "true",
  "schedule_hourly" : "false",
  "schedule_boot" : "true",
  "count_monthly" : "2",
  "count_weekly" : "3",
  "count_daily" : "5",
  "count_hourly" : "6",
  "count_boot" : "5",
  "snapshot_size" : "0",
  "snapshot_count" : "0",
  "exclude" : [],
  "exclude-apps" : []
}
EOF
```

Create and verify your baseline snapshot:

```bash
sudo timeshift --create --comments "Clean Install"
sudo timeshift --list
sudo btrfs subvolume list /
```

*(You can also open `timeshift-gtk` once in Sway to manage snapshots visually.)*

## 3. Rollback & Arch UKI Caveat

From a booting Arch host:

```bash
sudo timeshift --list
sudo timeshift --restore --snapshot 'YYYY-MM-DD_HH-MM-SS' --skip-grub
sudo reboot
```

> [!WARNING]
> Because `/boot` is a separate FAT32 ESP holding your signed UKI (`arch-linux.efi`), rolling `@` back across a **kernel version upgrade** leaves `/usr/lib/modules/<new-ver>` on `/` out of sync with the UKI on `/boot`.
> If a restored snapshot fails to boot cleanly, boot the Arch ISO, unlock `cryptroot`, mount `@` + `/boot`, `arch-chroot /mnt`, and run `mkinitcpio -P && sbctl sign-all` before rebooting.
