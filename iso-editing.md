# Steps
sudo cachyos-rate-mirrors
sudo pacman -Syy cdrtools xorriso -y
mkdir /tmp/iso_mount
sudo mount -o loop,ro /mnt/iso/minios-hardened-0.1.0.iso /tmp/iso_mount
sudo rsync -av /tmp/iso_mount /home/liveuser/Downloads/
cd /home/liveuser/Downloads
cd iso_mount
sudo umount /tmp/iso_mount
sudo unsquashfs 00-core-amd64.sb
export TARGET="/home/liveuser/Documents/squashfs-root/"
sudo mount --bind /dev "$TARGET/dev"
sudo mount --bind /dev/pts "$TARGET/dev/pts"
sudo mount --bind /proc "$TARGET/proc"
sudo mount --bind /sys "$TARGET/sys"
sudo mount --bind /run "$TARGET/run"
sudo chroot "$TARGET" /usr/bin/env -i PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" /bin/bash
apt-get update
apt-get full-upgrade -y
exit
export TARGET="/home/liveuser/Documents/squashfs-root"
sudo umount -f -l "$TARGET/run" 2>/dev/null
sudo umount -f -l "$TARGET/sys" 2>/dev/null
sudo umount -f -l "$TARGET/proc" 2>/dev/null
sudo umount -f -l "$TARGET/dev/pts" 2>/dev/null
sudo umount -f -l "$TARGET/dev" 2>/dev/null
sudo rm "/home/liveuser/Downloads/iso_mount/filesystem.squashfs"
sudo mksquashfs "$TARGET" /home/liveuser/Downloads/iso_mount/minios/00-core-amd64. -comp xz
sync

sudo printf $(du -sx --block-size=1 /home/liveuser/Downloads/minios/iso_mount/squashfs-root | cut -f1) | sudo tee /home/liveuser/Downloads/minios/iso_mount/filesystem.size > /dev/null
sudo chroot "$TARGET" dpkg-query -W --showformat='${Package} ${Version}\n' > /home/liveuser/Downloads/minios/iso_mount/filesystem.manifest
exit

sudo genisoimage -r -J -V "Volume_Label" \
  -o /mnt/iso/minios-hardened-0.2.0.iso /home/liveuser/Downloads/iso_mount
sudo rm -rf /home/liveuser/Downloads/minios/iso_mount

