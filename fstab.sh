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
# fstab hardening
# ─────────────────────────────────────────────

# Remount immediately (best-effort — may fail in containers or on live systems)
mount -o remount,noexec,nosuid,nodev /tmp     2>/dev/null || true
mount -o remount,noexec,nosuid,nodev /dev/shm 2>/dev/null || true
mount -o remount,hidepid=2,gid=proc  /proc    2>/dev/null || true

# Make persistent in fstab — idempotent: only append if block not already present
if ! grep -q "# Hardened mounts" /etc/fstab 2>/dev/null; then
    cat >> /etc/fstab << 'EOF'

# Hardened mounts
tmpfs     /tmp      tmpfs  defaults,noexec,nosuid,nodev,size=2G  0 0
tmpfs     /dev/shm  tmpfs  defaults,noexec,nosuid,nodev          0 0
proc      /proc     proc   defaults,hidepid=2,gid=proc           0 0
EOF
    echo "Updated /etc/fstab with hardened mount options."
else
    echo "Hardened mounts already present in /etc/fstab, skipping."
fi

echo "Fin."
