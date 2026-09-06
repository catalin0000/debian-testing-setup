# Boot from the Debian installation media and run the installer (graphical or text-based). Proceed through the standard steps:

1. Select language, location, and keyboard layout.
2. Configure network, hostname and domain name.
3. Set up users and passwords including a root password.
4. When you reach `Partition disks`, select `Guided - use entire disk and set up encrypted LVM`.
5. Select your target disk.
6. Choose the partitioning scheme: `All files in one partition`.
7. Since we chose encryption, the installer then overwrites the disk “with random data to prevent meta-inform”. This might take a few minutes.
8. Enter your encryption passphrase and adjust the `Amount of volume group to use for guided partitioning` to e.g. `max`.
9. Important: Before continuing with the the partitioning process, double click the root partition (`LVM VG debian-vg, LV root`, look for `/` in the right column); then double click Use as and change the filesystem from `Ext4 journaling file system` to `btrfs journaling file system`.
10. Enter `Mount options` and select `relatime`, `compress`, `ssd`, and `discard` (actually these should be the default options anyways, except for compress).
11. Select `Done setting up the partition` and then `Finish partitioning and write changes to disk`. Write the changes to disk and wait for the installation to finish.
12. Finish the installation (package selection, GRUB installation, etc.).


## Next up:

[Detailed instructions](./btrfs-setup.md)

