# Step 7: Practice recovery and system rollback

Let’s simulate a system failure to practice recovery.

### Delete the /etc folder and reboot (simulating disaster):

```
rm -rf /etc
reboot now
```

If you try to reboot, the system will fail.

## Rollback with Timeshift from live environment

1\. Boot from the Debian live installer.
2\. Open Files and click on the encrypted partition. Enter your passphrase which will mount the partition even though there might be an error message.
3\. Open a terminal and check whether the partition is unlocked:
```
sudo -i
ls /dev/mapper/
# control   debian--vg-root   debian--vg-swap_1   luks-[UUID-OF-ENCRYPTED-PARTITION]
```
4\. Install Timeshift:
```
apt update
apt install -y timeshift
```
5\. Open Timeshift from Applications menu and select BTRFS, and choose your disk. Ignore the warning “Selected device does not have BTRFS partition”-this is a bug with encrypted devices.
6\. Select a snapshot and click Restore.
7\. Reboot.

Now the system should be back alive.

## Rollback manually

1\. Boot from the Debian live USB, unlock, and activate LVM in the terminal:

```
sudo -i
cryptsetup luksOpen /dev/vda3 vda3_crypt
mount -o subvolid=5 /dev/mapper/debian--vg-root /mnt
ls /mnt
# @ @home timeshift-btrfs
```

2\. Move the broken subvolume:

```
mv /mnt/@ /mnt/@.broken
```

3\. Find a valid snapshot:

```
ls /mnt/timeshift-btrfs/snapshots
```

4\. Create a snapshot of the good subvolume as the new @:

```
btrfs subvolume snapshot /mnt/timeshift-btrfs/snapshots/2025-12-10_10-00-00/@ /mnt/@
```

5\. Reboot.


## Once back in your system, delete the broken subvolume:

```
mount -o subvolid=5 /dev/mapper/debian--vg-root /mnt
btrfs subvolume delete /mnt/@.broken
umount /mnt
```
