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
