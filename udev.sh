#!/usr/bin/env bash

set -euo pipefail

# ─────────────────────────────────────────────
# Ensure root
# ─────────────────────────────────────────────

if [ "$EUID" -ne 0 ]; then
  echo "Please run as root or use sudo."
  exit 1
fi

# ─────────────────────────────────────────────
# Udev rules
# ─────────────────────────────────────────────

cat > /etc/udev/rules.d/99-block-virtualization.rules << 'EOF'
# Block KVM/QEMU virtualization modules
SUBSYSTEM=="module", DEVPATH=="/module/kvm", ACTION=="add", ATTR{parameters/disable}=="N", RUN+="/bin/sh -c 'echo 1 > /sys/module/kvm/parameters/disable'"
SUBSYSTEM=="module", DEVPATH=="/module/kvm_intel", ACTION=="add", RUN+="/bin/sh -c 'echo 1 > /sys/module/kvm_intel/parameters/disable'"
SUBSYSTEM=="module", DEVPATH=="/module/kvm_amd", ACTION=="add", RUN+="/bin/sh -c 'echo 1 > /sys/module/kvm_amd/parameters/disable'"

# Block VMware modules
SUBSYSTEM=="module", DEVPATH=="/module/vmmon", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vmnet", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vmblock", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vsock", OPTIONS="ignore_device"

# Block VirtualBox modules
SUBSYSTEM=="module", DEVPATH=="/module/vboxdrv", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxnetflt", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxnetadp", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxpci", OPTIONS="ignore_device"

# Block Xen modules
SUBSYSTEM=="module", DEVPATH=="/module/xen*", OPTIONS="ignore_device"
EOF

echo "Created /etc/udev/rules.d/99-block-virtualization.rules"

cat > /etc/udev/rules.d/99-block-networking.rules << 'EOF'
# Ignore virtual network interfaces
ACTION=="add", SUBSYSTEM=="net", KERNEL=="veth*",    OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="docker*",  OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="lxcbr*",   OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="virbr*",   OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="vmnet*",   OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="vboxnet*", OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="tun*",     OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="tap*",     OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="bond*",    OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="team*",    OPTIONS="ignore_device"
ACTION=="add", SUBSYSTEM=="net", KERNEL=="br-*",     OPTIONS="ignore_device"
EOF

echo "Created /etc/udev/rules.d/99-block-networking.rules"

# Reload udev rules so they take effect immediately
if command -v udevadm &>/dev/null; then
    udevadm control --reload-rules
    udevadm trigger
    echo "udev rules reloaded."
fi

echo "Fin."
