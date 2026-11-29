
Reboot your system:

`reboot`

After logging in, become root and verify the setup:

```
su -
mount -av
# /                        : ignored
# /home                    : already mounted
# /boot                    : already mounted
# /boot/efi                : already mounted
# none                     : ignored
# /media/cdrom0            : ignored
# /media/cdrom1            : ignored
```

Verify the BTRFS mount options:

```
mount -v | grep btrfs
# /dev/mapper/debian--vg-root on / type btrfs (rw,relatime,compress=zstd:1,ssd,discard,space_cache=v2,subvolid=257,subvol=/@)
# /dev/mapper/debian--vg-root on /home type btrfs (rw,relatime,compress=zstd:1,ssd,discard,space_cache=v2,subvolid=258,subvol=/@home)


btrfs subvolume list /
# ID 256 gen 96 top level 5 path @rootfs
# ID 257 gen 101 top level 5 path @
# ID 258 gen 101 top level 5 path @home
```

Enable `fstrim.timer` for SSD/NVMe:


`systemctl enable fstrim.timer`

Update the system:

```
apt update
apt upgrade
apt dist-upgrade
apt autoremove --purge
apt autoclean
```

Optionally, delete the old @rootfs subvolume (after confirming everything works):

```
mount -o subvolid=5 /dev/mapper/debian--vg-root /mnt
btrfs subvolume delete /mnt/@rootfs
# Delete subvolume 256 (no-commit): '/mnt/@rootfs'
umount /mnt
btrfs subvolume list /
# ID 257 gen 101 top level 5 path @
# ID 258 gen 101 top level 5 path @home
```



## Next up:

[Detailed instructions](./snapshots-setup.md)
