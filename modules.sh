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
# Module cleanup
# ─────────────────────────────────────────────

MODULES=(
    raid0 raid1 raid456 raid6 raid10
    raid6_pq async_pq async_memcpy async_xor async_raid6_recov
    uvcvideo videobuf2_vmalloc videobuf2_memops
    videobuf2_v4l2 videobuf2_common videodev uvc mc
)

echo "Unloading and deleting modules..."

for mod in "${MODULES[@]}"; do
    rmmod -f "$mod" 2>/dev/null || true
    find /lib/modules/ -name "${mod}.ko*" -type f -delete
    echo "Removed $mod"
done

# Update module dependency database for each installed kernel
for kver in /lib/modules/*/; do
    kver="${kver%/}"
    kver="${kver##*/}"
    echo "Running depmod for kernel: $kver"
    depmod "$kver" 2>/dev/null || true
done

# ── Blacklist unwanted modules ──
cat > /etc/modprobe.d/99-block-unwanted.conf << 'EOF'
# Virtualization modules
blacklist kvm
blacklist kvm_intel
blacklist kvm_amd
blacklist vboxdrv
blacklist vboxnetflt
blacklist vboxnetadp
blacklist vboxpci
blacklist vmmon
blacklist vmnet
blacklist vmblock
blacklist vsock
blacklist xen_blkfront
blacklist xen_netfront
blacklist xen_fbfront
blacklist xenfs
blacklist xen_privcmd

# Virtual networking modules
blacklist veth
blacklist bridge
blacklist macvlan
blacklist macvtap
blacklist ipvlan
blacklist vxlan
blacklist geneve
blacklist nsh
blacklist openvswitch
blacklist gre
blacklist ipip
blacklist sit
blacklist ip6_tunnel

# Unwanted protocol modules
blacklist dccp
blacklist sctp
blacklist rds
blacklist tipc
blacklist bluetooth
blacklist btusb
blacklist btrtl
blacklist btbcm
blacklist btintel

# Prevent loading entirely
install kvm /bin/false
install kvm_intel /bin/false
install kvm_amd /bin/false
install vboxdrv /bin/false
install veth /bin/false
install bridge /bin/false
install dccp /bin/false
install sctp /bin/false
install rds /bin/false
install tipc /bin/false
EOF

echo "Created /etc/modprobe.d/99-block-unwanted.conf"

# Update initramfs
update-initramfs -u 2>/dev/null || dracut -f 2>/dev/null || mkinitcpio -P 2>/dev/null || true

echo "Fin."
