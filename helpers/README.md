# Helpers

Small standalone utility scripts compatible with both Debian and Arch Sway setups.

| Script | Description | Usage |
|---|---|---|
| `touchpad-scroll.sh` | Switch touchpad scroll direction live & in `~/.config/sway/config` | `./helpers/touchpad-scroll.sh [traditional\|natural\|toggle\|status]` |
| `setup-wallpapers.sh` | Clone/sync a Git wallpaper repo (`Pictures/*.{png,jpg}`) and rotate hourly via `systemd --user` | `./helpers/setup-wallpapers.sh [--next\|--pull\|--status\|--restore]` |
| `cleanup-x11-wm.sh` | Disable/remove old X11 display managers, WMs/DEs, Xorg packages & dotfiles before Sway | `./helpers/cleanup-x11-wm.sh [--dry-run\|-y]` |
| `cleanup-lxd.sh` | Stop/remove LXD packages/snap, LXD LVM pools & optional data before `setup-incus.sh` | `./helpers/cleanup-lxd.sh [--dry-run\|--keep-data\|--purge-data]` |
