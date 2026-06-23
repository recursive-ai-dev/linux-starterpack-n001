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
# Module daemon
# ─────────────────────────────────────────────

cat > /etc/systemd/system/disable-unwanted-modules.service << 'EOF'
[Unit]
Description=Disable unwanted kernel modules
Before=network-pre.target
Before=systemd-modules-load.service
ConditionPathExists=/etc/modprobe.d/99-block-unwanted.conf

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/disable-modules.sh

[Install]
WantedBy=basic.target
EOF

cat > /usr/local/bin/disable-modules.sh << 'EOF'
#!/bin/bash
MODULES_TO_DISABLE=(
    kvm kvm_intel kvm_amd
    vboxdrv vboxnetflt vboxnetadp vboxpci
    vmmon vmnet vmblock vsock
    veth bridge macvlan macvtap
    dccp sctp rds tipc
    bluetooth btusb
)

for mod in "${MODULES_TO_DISABLE[@]}"; do
    if lsmod | grep -q "^${mod} "; then
        rmmod -f "$mod" 2>/dev/null || true
    fi
    if [ -w "/sys/module/$mod/parameters/disable" ]; then
        echo 1 > "/sys/module/$mod/parameters/disable" 2>/dev/null || true
    fi
done
EOF

chmod +x /usr/local/bin/disable-modules.sh
systemctl daemon-reload
systemctl enable disable-unwanted-modules.service

echo "Created and enabled disable-unwanted-modules.service"
echo "Fin."
