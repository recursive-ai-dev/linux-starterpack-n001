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
# Boot parameters
# ─────────────────────────────────────────────

if [ -d /sys/firmware/efi ]; then
    BOOTLOADER="EFI"
else
    BOOTLOADER="BIOS"
fi

echo "Detected boot: $BOOTLOADER"

KERNEL_PARAMS="kvm.enable_virt_at_load=N kvm.enable_virt=0 kvm_amd.enable=0 kvm_intel.enable=0 vga=normal nomodeset modprobe.blacklist=kvm,kvm_intel,kvm_amd,vboxdrv,vmmon,veth,bridge,dccp,sctp"

# ── GRUB ──
if [ -f /etc/default/grub ]; then
    cp /etc/default/grub /etc/default/grub.backup
    echo "Backed up /etc/default/grub"

    if grep -q "^GRUB_CMDLINE_LINUX=" /etc/default/grub; then
        # Avoid double-appending on re-runs
        if ! grep -q "kvm.enable_virt" /etc/default/grub; then
            sed -i "s|^GRUB_CMDLINE_LINUX=\"|GRUB_CMDLINE_LINUX=\"$KERNEL_PARAMS |" /etc/default/grub
        else
            echo "GRUB_CMDLINE_LINUX already contains our params, skipping."
        fi
    else
        echo "GRUB_CMDLINE_LINUX=\"$KERNEL_PARAMS\"" >> /etc/default/grub
    fi

    # Rebuild GRUB config — try each variant in turn
    update_grub() {
        if [ "$BOOTLOADER" = "EFI" ]; then
            # Use a glob to find the EFI grub.cfg without relying on a specific distro path
            local efi_cfg
            efi_cfg=$(find /boot/efi/EFI -name "grub.cfg" 2>/dev/null | head -n1 || true)
            if [ -n "$efi_cfg" ]; then
                grub2-mkconfig -o "$efi_cfg" 2>/dev/null ||
                grub-mkconfig  -o "$efi_cfg" 2>/dev/null ||
                update-grub 2>/dev/null || true
            else
                update-grub 2>/dev/null || true
            fi
        else
            grub2-mkconfig -o /boot/grub2/grub.cfg 2>/dev/null ||
            grub-mkconfig  -o /boot/grub/grub.cfg  2>/dev/null ||
            update-grub 2>/dev/null || true
        fi
    }

    update_grub
    echo "Updated GRUB configuration"
fi

# ── systemd-boot ──
if [ -d /boot/loader/entries ]; then
    for entry in /boot/loader/entries/*.conf; do
        [ -f "$entry" ] || continue
        if grep -q "^options" "$entry"; then
            if ! grep -q "kvm.enable_virt" "$entry"; then
                sed -i "s|^options.*|options $KERNEL_PARAMS|" "$entry"
                echo "Updated: $entry"
            else
                echo "Already patched: $entry"
            fi
        fi
    done
    echo "Updated systemd-boot entries"
fi

echo "Fin."
