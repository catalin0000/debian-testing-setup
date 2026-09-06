# fstab setup

Edit the fstab in the new `@` subvolume to mount the correct subvolumes:

`nano /mnt/@/etc/fstab`

Find the line that mounts `/` and change it:

Before:

`/dev/mapper/debian--vg-root /               btrfs   relatime,compress,ssd,discard,subvol=@rootfs 0       0`

After:

`/dev/mapper/debian--vg-root /               btrfs   relatime,compress,ssd,discard,subvol=@ 0       0`

Add a new line for `/home`:

`/dev/mapper/debian--vg-root /home           btrfs   relatime,compress,ssd,discard,subvol=@home 0       0`

Your fstab should look similar to this:

```
cat /mnt/@/etc/fstab
# /dev/mapper/debian--vg-root /               btrfs   relatime,compress,ssd,discard,subvol=@ 0       0
# /dev/mapper/debian--vg-root /home           btrfs   relatime,compress,ssd,discard,subvol=@home 0       0
# # /boot was on /dev/vda2 during installation
# UUID=2647b326-dd45-4f11-8823-2724d7a02cb8 /boot           ext4    defaults        0       2
# # /boot/efi was on /dev/vda1 during installation
# UUID=A03F-21A1  /boot/efi       vfat    umask=0077      0       1
# /dev/mapper/debian--vg-swap_1 none            swap    sw              0       0
# /dev/sr0        /media/cdrom0   udf,iso9660 user,noauto     0       0
# /dev/sr1        /media/cdrom1   udf,iso9660 user,noauto     0       0
```

Compression: Optionally, change the compress option to zstd:1 for SSDs or zstd:3 for HDDs, it is set to zlib:3 if not otherwise specified.

```
sed -i 's/compress/compress=zstd:1/' /mnt/@/etc/fstab
```

## Next up:

[Detailed instructions](./chroot-grub-setup.md)
