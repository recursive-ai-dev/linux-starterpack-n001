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
# Permission hardening
# ─────────────────────────────────────────────

# ── Remove SUID/SGID from binaries that don't need it ──
SUID_REMOVE=(
    /usr/bin/at
    /usr/bin/newgrp
    /usr/bin/chfn
    /usr/bin/chsh
    /usr/bin/wall
    /usr/bin/write
    /usr/bin/rcp
    /usr/bin/rlogin
    /usr/bin/rsh
    /usr/bin/traceroute
    /usr/bin/traceroute6
    /usr/sbin/pppd
    /usr/bin/mtr
)

for bin in "${SUID_REMOVE[@]}"; do
    if [ -f "$bin" ]; then
        chmod -s "$bin"
        echo "Removed SUID/SGID from: $bin"
    fi
done

# ── Harden sensitive file permissions ──
chmod 700 /root
chmod 600 /etc/crontab
chmod 700 /etc/cron.d
chmod 700 /etc/cron.daily
chmod 700 /etc/cron.weekly
chmod 700 /etc/cron.monthly
chmod 700 /etc/cron.hourly
chmod 600 /etc/passwd-
chmod 600 /etc/shadow
chmod 600 /etc/shadow-
chmod 600 /etc/gshadow
chmod 600 /etc/gshadow-
chmod 644 /etc/passwd
chmod 644 /etc/group

# These may not exist on all systems
chmod 600 /etc/ssh/sshd_config    2>/dev/null || true
chmod 600 /boot/grub/grub.cfg     2>/dev/null || true
chmod 600 /boot/grub2/grub.cfg    2>/dev/null || true

# ── Make sensitive dirs root-only ──
chmod 700 /etc/iptables 2>/dev/null || true
chmod 700 /etc/ufw      2>/dev/null || true

echo "Fin."
