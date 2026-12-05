# Prepare BTRFS subvolumes

After booting into your new Debian system, open a terminal and become root.

## Examine the current setup

First, let’s see the current partition layout:

```
lsblk
# NAME                    MAJ:MIN RM   SIZE RO TYPE  MOUNTPOINTS
# sr0                      11:0    1   3.8G  0 rom
# sr1                      11:1    1  1024M  0 rom
# vda                     254:0    0    16G  0 disk
# ├─vda1                  254:1    0   869M  0 part  /boot/efi
# ├─vda2                  254:2    0   870M  0 part  /boot
# └─vda3                  254:3    0  14.3G  0 part
#   └─vda3_crypt          252:0    0  14.3G  0 crypt
#     ├─debian--vg-root   252:1    0  13.5G  0 lvm   /
#     └─debian--vg-swap_1 252:2    0   804M  0 lvm   [SWAP]
```

Check the current BTRFS subvolumes:

```
btrfs subvolume list /
# ID 256 gen 63 top level 5 path @rootfs
```

The installer created a subvolume called `@rootfs`. We’ll create `@` as a snapshot of this and add `@home` for `/home`.

## Mount the top-level BTRFS root

Mount the top-level BTRFS volume (subvolid=5) to `/mnt`:

```
mount -o subvolid=5 /dev/mapper/debian--vg-root /mnt
ls /mnt
# @rootfs
```

`debian–vg-root: Sometimes (e.g. in VMs) you might see the volume group name as debian–13–vg-root instead of debian–vg-root. Adjust the commands below accordingly!`

## Create the `@` subvolume

Create a snapshot of `@rootfs` called `@`:

```
btrfs subvolume snapshot /mnt/@rootfs /mnt/@
# Create a snapshot of '/mnt/@rootfs' in '/mnt/@'
```

## Create the `@home` subvolume

Create the `@home` subvolume and move the home directory contents from the `@` subvolume (not the `@rootfs`):

```
btrfs subvolume create /mnt/@home
# Create subvolume '/mnt/@home'
mv /mnt/@/home/* /mnt/@home/
```

Verify the subvolumes:

```
ls -a /mnt/@/home
# . ..
ls -a /mnt/@home
# . .. wmutschl
btrfs subvolume list /mnt
# ID 256 gen 68 top level 5 path @rootfs
# ID 257 gen 68 top level 5 path @
# ID 258 gen 68 top level 5 path @home
```

## Next up:

[Detailed instructions](./fstab-setup.md)
