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
# Systemd service hardening
# ─────────────────────────────────────────────

SERVICES=(
    avahi-daemon
    cups
    bluetooth
    ModemManager
    apport
    whoopsie
    kerneloops
    saned
    rpcbind
    nfs-server
    rsync
    telnet
    rsh
    rlogin
    libvirtd
    virtlogd
    virtlockd
    docker
    containerd
    lxd
    lxcfs
)

for svc in "${SERVICES[@]}"; do
    # Check if the unit file actually exists before touching it
    if systemctl list-unit-files --no-pager "${svc}.service" 2>/dev/null | grep -q "${svc}.service"; then
        systemctl stop    "${svc}" 2>/dev/null || true
        systemctl disable "${svc}" 2>/dev/null || true
        systemctl mask    "${svc}" 2>/dev/null || true
        echo "Masked: $svc"
    fi
done

echo "Fin."
