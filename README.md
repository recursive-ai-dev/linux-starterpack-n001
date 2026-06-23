# Security Hardening Toolkit

A collection of scripts to harden Linux systems — kernel parameters, boot
configuration, filesystem mounts, PAM, SSH, systemd services, permissions, and
more.

## Overview

**harden.sh** — unified runner that applies all 11 hardening sections in order,
with two interactive modes:

- **short** — non-interactive; applies every section automatically.
- **long** — prompts before each item with `[Y/n/skip]`:
  - `y` or Enter — run this item.
  - `n` — skip this item, continue to the next.
  - `skip` — skip the remainder of the current section.

Individual per-section scripts are included alongside the combined runner and
can be used independently.

## Sections

| # | Script | What it does |
|---|--------|-------------|
| 1 | `bashrc.sh` | Sets `HISTSIZE` / `HISTFILESIZE` to 0 for all users, clears history |
| 2 | `boot.sh` | Appends hardening kernel parameters to GRUB / systemd-boot |
| 3 | `daemon.sh` | Creates a systemd oneshot service that disables unwanted modules at boot |
| 4 | `fstab.sh` | Remounts `/tmp`, `/dev/shm`, `/proc` with restrictive options; persists in `/etc/fstab` |
| 5 | `modules.sh` | Unloads and deletes unnecessary kernel modules; creates a modprobe blacklist; updates initramfs |
| 6 | `packages.sh` | Removes avahi, cups, bind, ssh, printers, strace, locate, etc. (distro-aware) |
| 7 | `pam.sh` | Sets resource limits, adds faillock, removes nullok, hardens SSH client & server config |
| 8 | `perms.sh` | Strips SUID from risky binaries, hardens file/directory permissions |
| 9 | `sysctl.sh` | Writes 50+ kernel runtime parameters (sysctl) |
| 10 | `systemd.sh` | Stops, disables, and masks avahi, cups, bluetooth, ModemManager, libvirt, docker, etc. |
| 11 | `udev.sh` | Creates udev rules to block virtualization and virtual network interfaces |

## Usage

```console
# Run everything (short mode — no prompts)
sudo ./harden.sh
# Select "short" at the mode prompt.

# Walk through every item manually
sudo ./harden.sh
# Select "long" at the mode prompt.
```

Individual scripts can be run directly:

```console
sudo ./boot.sh
sudo ./pam.sh
```

## ISO Editing

`iso-editor.sh` is a TUI for extracting, modifying, and repacking a live ISO.
See [`iso-editing.md`](iso-editing.md) for workflow details.

## License

MIT — see [`LICENSE.md`](LICENSE.md).
