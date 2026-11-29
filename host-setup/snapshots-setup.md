# Snapshot tools

With BTRFS set up with @ and @home subvolumes, you can now use various snapshot and backup tools:

* Timeshift: A popular GUI tool for system snapshots. Note that Timeshift requires the @ and @home subvolume naming convention we set up in this guide.
* grub-btrfs: Automatically adds GRUB menu entries for your snapshots, allowing you to boot directly into any snapshot.
* Btrbk: A powerful tool for snapshot management and backup with support for incremental send/receive to remote locations. Personally, I prefer Btrbk for its flexibility and send/receive capabilities.
* Snapper: Another snapshot management tool, popular in openSUSE.


We will now focus only on Timeshift as it is (in my opinion) the most user-friendly one.

## Install and configure Timeshift

```
apt install -y timeshift
```

### Open Timeshift from Applications menu and configure it:

* Select BTRFS as the Snapshot Type; click Next.
* Select your BTRFS system partition as the Snapshot Location; click Next. Ignore the warning “Selected device does not have BTRFS partition”-this is a bug with encrypted devices.
* Select Snapshot Levels (my recommendations):
	* Activate Monthly and set to 2.
	* Activate Weekly and set to 3.
	* Activate Daily and set to 5.
	* Deactivate Hourly.
	* Activate Boot and set to 5.
	* Click Next.
* Include the @home subvolume.
* Click Finish.

## Create a manual snapshot

Simply click the “Create” button and name the label to “Clean Install” (or whatever you want).

## Verify snapshots

In a terminal with root privileges, you can verify the snapshots:

```
btrfs subvolume list /
```

It should print something like the following:

```
# ID 257 gen 300 top level 5 path @
# ID 258 gen 300 top level 5 path @home
# ID 259 gen 295 top level 5 path timeshift-btrfs/snapshots/2025-12-10_10-00-00/@
# ID 260 gen 295 top level 5 path timeshift-btrfs/snapshots/2025-12-10_10-00-00/@home
```


## Next up:

[Detailed instructions](./snapshots-test.md)

---

## Headless setup (CLI only, no GUI)

If you have not installed a desktop environment or window manager yet, you can configure Timeshift and create snapshots directly from the terminal.

### 1. Find the root Btrfs device UUID

```bash
ROOT_DEV="$(findmnt -n -o SOURCE / | sed 's/\[.*\]//')"
ROOT_UUID="$(sudo /sbin/blkid -s UUID -o value "$ROOT_DEV")"
echo "$ROOT_DEV -> $ROOT_UUID"
```

### 2. Write `/etc/timeshift/timeshift.json`

This enables BTRFS mode, includes `@home`, and applies the recommended retention schedule (Monthly: 2, Weekly: 3, Daily: 5, Hourly: off, Boot: 5):

```bash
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

### 3. Create and verify a manual snapshot

> [!NOTE]
> Omit `--tags` for an on-demand (`O`) snapshot. On Debian 13's `timeshift` (`v24.06.6`), on-demand is the default when `--tags` is omitted, while passing `--tags O` fails with `Unknown value specified for option --tags (O)`.

```bash
sudo timeshift --create --comments "Clean Install"
sudo timeshift --list
sudo btrfs subvolume list /
```

### Useful CLI commands

```bash
# Restore a snapshot from CLI
sudo timeshift --restore --snapshot '2026-11-29_12-00-00' --skip-grub

# Delete a snapshot from CLI
sudo timeshift --delete --snapshot '2026-11-29_12-00-00'
```
