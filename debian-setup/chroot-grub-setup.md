# Chroot and update initramfs and GRUB

Unmount `mnt` and remount the `@` subvolume:

```
umount /mnt
mount -o subvol=@ /dev/mapper/debian--vg-root /mnt
```

Create a chroot environment:

```
for i in /dev /dev/pts /proc /sys /run; do mount -B $i /mnt$i; done
chroot /mnt
```

Mount all filesystems and verify:

```
mount -av
# /                        : ignored
# /home                    : successfully mounted
# /boot                    : successfully mounted
# /boot/efi                : successfully mounted
# none                     : ignored
# /media/cdrom0            : ignored
# /media/cdrom1            : ignored
```

Update the initramfs and GRUB to apply the changes:

```
update-initramfs -c -k all
update-grub
```

Note on GRUB: There is nothing to change in /etc/default/grub. Debian either relies on /etc/fstab for the subvolume setting or uses prober code to figure out the subvolume. Since we are in the chroot, it works without any changes.

Exit the chroot:

`exit`



## Next up:

[Detailed instructions](./verify.md)
