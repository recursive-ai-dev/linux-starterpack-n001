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
# Limit bash history
# ─────────────────────────────────────────────

# Exclude virtual filesystems to avoid errors and unnecessary traversal
find / \( -path /proc -o -path /sys -o -path /dev -o -path /run \) -prune \
  -o -name ".bashrc" -print 2>/dev/null | while read -r file; do
    echo "Processing: $file"
    for var in HISTSIZE HISTFILESIZE; do
        if grep -q "^${var}=" "$file"; then
            sed -i "s/^${var}=.*/${var}=0/" "$file"
        else
            echo "${var}=0" >> "$file"
        fi
    done
done

# Clear history for root and all human users
history -c && history -w
while IFS=: read -r user _ uid _ _ homedir _; do
    [ "$uid" -ge 1000 ] || continue
    [ -d "$homedir" ] || continue
    sudo -u "$user" bash -c "history -c && history -w" 2>/dev/null || true
done < /etc/passwd

echo "Fin."
