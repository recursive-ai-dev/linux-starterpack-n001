# ISO Editing Workflow

This document describes the process for extracting, modifying, and repacking a
live ISO filesystem using the tools in this repository.

---

## Prerequisites

```console
sudo pacman -Syy cdrtools xorriso
```

---

## Step 1 — Extract the ISO

Mount the source ISO and copy its contents to a working directory:

```console
mkdir /tmp/iso_mount
sudo mount -o loop,ro /mnt/iso/minios-hardened-0.1.0.iso /tmp/iso_mount
sudo rsync -av /tmp/iso_mount /home/liveuser/Downloads/
cd /home/liveuser/Downloads/iso_mount
sudo umount /tmp/iso_mount
```

---

## Step 2 — Unsquash the root filesystem

```console
sudo unsquashfs 00-core-amd64.sb
```

Set the target path for subsequent operations:

```console
export TARGET="/home/liveuser/Documents/squashfs-root/"
```

---

## Step 3 — Chroot into the target

Bind-mount the required pseudo-filesystems:

```console
sudo mount --bind /dev          "$TARGET/dev"
sudo mount --bind /dev/pts      "$TARGET/dev/pts"
sudo mount --bind /proc         "$TARGET/proc"
sudo mount --bind /sys          "$TARGET/sys"
sudo mount --bind /run          "$TARGET/run"
```

Enter the chroot:

```console
sudo chroot "$TARGET" /usr/bin/env -i \
  PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  /bin/bash
```

---

## Step 4 — Update packages (inside chroot)

```console
apt-get update
apt-get full-upgrade -y
exit
```

---

## Step 5 — Clean up and repack

```console
export TARGET="/home/liveuser/Documents/squashfs-root"

sudo umount -f -l "$TARGET/run"  2>/dev/null
sudo umount -f -l "$TARGET/sys"  2>/dev/null
sudo umount -f -l "$TARGET/proc" 2>/dev/null
sudo umount -f -l "$TARGET/dev/pts" 2>/dev/null
sudo umount -f -l "$TARGET/dev"  2>/dev/null

sudo rm "/home/liveuser/Downloads/iso_mount/filesystem.squashfs"
sudo mksquashfs "$TARGET" /home/liveuser/Downloads/iso_mount/minios/00-core-amd64.sb -comp xz
sync
```

Update the manifest and size metadata:

```console
sudo printf "%d" "$(du -sx --block-size=1 "$TARGET" | cut -f1)" \
  | sudo tee /home/liveuser/Downloads/minios/iso_mount/filesystem.size > /dev/null

sudo chroot "$TARGET" dpkg-query -W \
  --showformat='${Package} ${Version}\n' \
  > /home/liveuser/Downloads/minios/iso_mount/filesystem.manifest
```

---

## Step 6 — Generate the new ISO

```console
sudo genisoimage -r -J -V "Volume_Label" \
  -o /mnt/iso/minios-hardened-0.2.0.iso \
  /home/liveuser/Downloads/iso_mount

sudo rm -rf /home/liveuser/Downloads/minios/iso_mount /tmp/iso_mount
```

---

## Automation

The `iso-editor.sh` script provides a TUI that wraps the entire workflow
above into a guided, step-by-step process.
