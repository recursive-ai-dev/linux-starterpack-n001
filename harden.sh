#!/usr/bin/env bash

set -euo pipefail

# ─────────────────────────────────────────────
# Mode selection: short (auto) or long (manual confirm each item)
# ─────────────────────────────────────────────

MODE=""
while [ "$MODE" != "short" ] && [ "$MODE" != "long" ]; do
    read -r -p "Select mode (short/long): " MODE
done

# ─────────────────────────────────────────────
# Helpers
# ─────────────────────────────────────────────

SKIP_SECTION=false

confirm() {
    local prompt="$1"
    SKIP_SECTION=false
    if [ "$MODE" = "long" ]; then
        while true; do
            read -r -p "$prompt [Y/n/skip] " response
            case "$response" in
                [yY][eE][sS]|[yY]|"") return 0 ;;
                [nN][oO]|[nN])          return 1 ;;
                [sS]*)                   SKIP_SECTION=true; return 1 ;;
                *) echo "Please answer y, n, or skip." ;;
            esac
        done
    fi
    return 0
}

skip_return() {
    $SKIP_SECTION && return 0
    return 1
}

# ─────────────────────────────────────────────
# Ensure root
# ─────────────────────────────────────────────

if [ "$EUID" -ne 0 ]; then
    echo "Please run as root or use sudo."
    exit 1
fi

# =============================================================================
# 1. bashrc.sh – Limit bash history
# =============================================================================

section_bashrc() {
    echo ""
    echo "=== [1/11] Limiting bash history ==="
    confirm "Limit bash history to 0 across all users?" || return 0

    find / \( -path /proc -o -path /sys -o -path /dev -o -path /run \) -prune \
        -o -name ".bashrc" -print 2>/dev/null | while read -r file; do
        confirm "  Edit $file?" || { skip_return && break; continue; }
        echo "Processing: $file"
        for var in HISTSIZE HISTFILESIZE; do
            if grep -q "^${var}=" "$file"; then
                sed -i "s/^${var}=.*/${var}=0/" "$file"
            else
                echo "${var}=0" >> "$file"
            fi
        done
    done

    if confirm "Clear shell history for root and all users?"; then
        HISTFILE=${HISTFILE:-/root/.bash_history} history -c && history -w 2>/dev/null || true
        while IFS=: read -r user _ uid _ _ homedir _; do
            [ "$uid" -ge 1000 ] || continue
            [ -d "$homedir" ] || continue
            sudo -u "$user" bash -c "history -c && history -w" 2>/dev/null || true
        done < /etc/passwd
    fi
    $SKIP_SECTION && return

    echo "  Done."
}

# =============================================================================
# 2. boot.sh – Boot parameters
# =============================================================================

section_boot() {
    echo ""
    echo "=== [2/11] Hardening boot parameters ==="
    confirm "Harden GRUB/systemd-boot kernel parameters?" || return 0

    if [ -d /sys/firmware/efi ]; then
        BOOTLOADER="EFI"
    else
        BOOTLOADER="BIOS"
    fi
    echo "Detected boot: $BOOTLOADER"

    KERNEL_PARAMS="kvm.enable_virt_at_load=N kvm.enable_virt=0 kvm_amd.enable=0 kvm_intel.enable=0 vga=normal nomodeset modprobe.blacklist=kvm,kvm_intel,kvm_amd,vboxdrv,vmmon,veth,bridge,dccp,sctp"

    if [ -f /etc/default/grub ]; then
        if confirm "  Edit /etc/default/grub?"; then
            cp /etc/default/grub /etc/default/grub.backup
            echo "  Backed up /etc/default/grub"
            if grep -q "^GRUB_CMDLINE_LINUX=" /etc/default/grub; then
                if ! grep -q "kvm.enable_virt" /etc/default/grub; then
                    sed -i "s|^GRUB_CMDLINE_LINUX=\"|GRUB_CMDLINE_LINUX=\"$KERNEL_PARAMS |" /etc/default/grub
                else
                    echo "  Already patched, skipping."
                fi
            else
                echo "GRUB_CMDLINE_LINUX=\"$KERNEL_PARAMS\"" >> /etc/default/grub
            fi
        fi
        $SKIP_SECTION && return

        if confirm "  Rebuild GRUB config?"; then
            if [ "$BOOTLOADER" = "EFI" ]; then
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
            echo "  Updated GRUB configuration"
        fi
        $SKIP_SECTION && return
    fi

    if [ -d /boot/loader/entries ]; then
        for entry in /boot/loader/entries/*.conf; do
            [ -f "$entry" ] || continue
            confirm "  Patch $entry?" || { skip_return && return; continue; }
            if grep -q "^options" "$entry"; then
                if ! grep -q "kvm.enable_virt" "$entry"; then
                    sed -i "s|^options.*|options $KERNEL_PARAMS|" "$entry"
                    echo "  Updated: $entry"
                else
                    echo "  Already patched: $entry"
                fi
            fi
        done
        echo "  Updated systemd-boot entries"
    fi

    echo "  Done."
}

# =============================================================================
# 3. daemon.sh – Module daemon service
# =============================================================================

section_daemon() {
    echo ""
    echo "=== [3/11] Creating module disable daemon ==="
    confirm "Create systemd service to disable unwanted modules at boot?" || return 0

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

    cat > /usr/local/bin/disable-modules.sh << 'EOFMOD'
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
EOFMOD

    chmod +x /usr/local/bin/disable-modules.sh
    systemctl daemon-reload
    systemctl enable disable-unwanted-modules.service

    echo "  Created and enabled disable-unwanted-modules.service"
    echo "  Done."
}

# =============================================================================
# 4. fstab.sh – Mount hardening
# =============================================================================

section_fstab() {
    echo ""
    echo "=== [4/11] Hardening mount options ==="
    confirm "Remount /tmp with hardening?" || { skip_return && return; } && mount -o remount,noexec,nosuid,nodev /tmp 2>/dev/null || true
    confirm "Remount /dev/shm with hardening?" || { skip_return && return; } && mount -o remount,noexec,nosuid,nodev /dev/shm 2>/dev/null || true
    confirm "Remount /proc with hidepid?" || { skip_return && return; } && mount -o remount,hidepid=2,gid=proc /proc 2>/dev/null || true

    if confirm "Make hardened mounts persistent in /etc/fstab?"; then
        if ! grep -q "# Hardened mounts" /etc/fstab 2>/dev/null; then
            cat >> /etc/fstab << 'EOF'

# Hardened mounts
tmpfs     /tmp      tmpfs  defaults,noexec,nosuid,nodev,size=2G  0 0
tmpfs     /dev/shm  tmpfs  defaults,noexec,nosuid,nodev          0 0
proc      /proc     proc   defaults,hidepid=2,gid=proc           0 0
EOF
            echo "  Updated /etc/fstab with hardened mount options."
        else
            echo "  Hardened mounts already in fstab."
        fi
    fi
    $SKIP_SECTION && return

    echo "  Done."
}

# =============================================================================
# 5. modules.sh – Module cleanup and blacklist
# =============================================================================

section_modules() {
    echo ""
    echo "=== [5/11] Removing and blacklisting kernel modules ==="

    MODULES=(
        raid0 raid1 raid456 raid6 raid10
        raid6_pq async_pq async_memcpy async_xor async_raid6_recov
        uvcvideo videobuf2_vmalloc videobuf2_memops
        videobuf2_v4l2 videobuf2_common videodev uvc mc
    )

    if confirm "Unload and delete kernel modules?"; then
        for mod in "${MODULES[@]}"; do
            confirm "  Delete module: $mod?" || { skip_return && return; continue; }
            rmmod -f "$mod" 2>/dev/null || true
            find /lib/modules/ -name "${mod}.ko*" -type f -delete
            echo "  Removed $mod"
        done
    fi
    $SKIP_SECTION && return

    for kver in /lib/modules/*/; do
        kver="${kver%/}"
        kver="${kver##*/}"
        echo "  Running depmod for kernel: $kver"
        depmod "$kver" 2>/dev/null || true
    done

    if confirm "Create module blacklist at /etc/modprobe.d/99-block-unwanted.conf?"; then
        cat > /etc/modprobe.d/99-block-unwanted.conf << 'EOF'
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

blacklist dccp
blacklist sctp
blacklist rds
blacklist tipc
blacklist bluetooth
blacklist btusb
blacklist btrtl
blacklist btbcm
blacklist btintel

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
        echo "  Created /etc/modprobe.d/99-block-unwanted.conf"
    fi
    $SKIP_SECTION && return

    if confirm "Update initramfs?"; then
        update-initramfs -u 2>/dev/null || dracut -f 2>/dev/null || mkinitcpio -P 2>/dev/null || true
    fi
    $SKIP_SECTION && return

    echo "  Done."
}

# =============================================================================
# 6. packages.sh – Package removal
# =============================================================================

section_packages() {
    echo ""
    echo "=== [6/11] Removing unwanted packages ==="

    if [ -f /etc/os-release ]; then
        . /etc/os-release
        DISTRO="${ID:-unknown}"
    else
        echo "  Cannot detect distro. Skipping."
        return
    fi
    echo "  Detected distro: $DISTRO"

    case "$DISTRO" in
        debian|ubuntu|kali|zorin|linuxmint|pop|raspbian|elementary)
            PKG_REMOVE="apt-get purge -y"
            PKG_AUTOREMOVE="apt-get autoremove -y"
            PACKAGES=(
                avahi-daemon
                cups cups-common cups-core-drivers cups-daemon
                bind9 bind9-utils bind9-host
                ppp pptp-linux
                v4l-utils
                openssh-server openssh-client
                mailcap
                printer-driver-all printer-driver-brlaser
                printer-driver-c2esp printer-driver-cjet
                printer-driver-cups-pdf printer-driver-escpr
                printer-driver-foo2zjs printer-driver-gutenprint
                printer-driver-hpcups printer-driver-hpijs
                printer-driver-m2300w printer-driver-min12xxw
                printer-driver-pnm2ppa printer-driver-postscript-hp
                printer-driver-ptouch printer-driver-pxljr
                printer-driver-sag-gdi printer-driver-splix
                strace
                plocate mlocate locate
            )
            ;;
        rhel|centos|fedora|rocky|almalinux|ol)
            if command -v dnf &>/dev/null; then
                PKG_REMOVE="dnf remove -y"
                PKG_AUTOREMOVE="dnf autoremove -y"
            else
                PKG_REMOVE="yum remove -y"
                PKG_AUTOREMOVE="yum autoremove -y"
            fi
            PACKAGES=(
                avahi avahi-tools
                cups cups-libs cups-lpd
                bind bind-utils
                ppp pptp
                v4l-utils
                openssh-server openssh-clients
                mailcap
                cups-filters gutenprint-cups
                hplip foomatic
                strace
                mlocate plocate
            )
            ;;
        arch|manjaro|archbang|endeavouros|garuda)
            PKG_REMOVE="pacman -Rns --noconfirm"
            PKG_AUTOREMOVE=""
            PACKAGES=(
                avahi
                cups cups-pdf
                bind
                ppp pptpclient
                v4l-utils
                openssh
                mailcap
                foomatic-db foomatic-db-engine
                gutenprint
                strace
                plocate mlocate
            )
            ;;
        opensuse*|sles)
            PKG_REMOVE="zypper remove -y"
            PKG_AUTOREMOVE="zypper clean"
            PACKAGES=(
                avahi
                cups
                bind
                ppp pptp
                v4l-utils
                openssh
                mailcap
                cups-drivers gutenprint
                strace
                mlocate plocate
            )
            ;;
        alpine)
            PKG_REMOVE="apk del"
            PKG_AUTOREMOVE=""
            PACKAGES=(
                avahi
                cups
                bind
                ppp pptp
                v4l-utils
                openssh
                mailcap
                strace
                mlocate
            )
            ;;
        gentoo)
            PKG_REMOVE="emerge --unmerge"
            PKG_AUTOREMOVE="emerge --depclean"
            PACKAGES=(
                net-dns/avahi
                net-print/cups
                net-dns/bind
                net-dialup/ppp net-dialup/pptp-client
                media-libs/v4l-utils
                net-misc/openssh
                app-misc/mailcap
                net-print/gutenprint
                dev-util/strace
                sys-apps/mlocate
            )
            ;;
        *)
            echo "  Unsupported distro: $DISTRO"
            return
            ;;
    esac

    failed=()
    for pkg in "${PACKAGES[@]}"; do
        confirm "  Remove package: $pkg?" || { skip_return && return; continue; }
        echo "  Removing: $pkg"
        if ! $PKG_REMOVE "$pkg" 2>/dev/null; then
            echo "    [skipped] not found or already removed"
            failed+=("$pkg")
        fi
    done

    if [ -n "${PKG_AUTOREMOVE:-}" ]; then
        if confirm "  Run autoremove/cleanup?"; then
            $PKG_AUTOREMOVE || true
        fi
        $SKIP_SECTION && return
    fi

    [ ${#failed[@]} -gt 0 ] && echo "  Skipped (not installed): ${failed[*]}"
    echo "  Done."
}

# =============================================================================
# 7. pam.sh – PAM limits, faillock, SSH
# =============================================================================

section_pam() {
    echo ""
    echo "=== [7/11] Hardening PAM, limits, and SSH ==="

    LIMITS_CONF="/etc/security/limits.conf"
    if confirm "Set hard resource limits in $LIMITS_CONF?"; then
        if ! grep -q "# Hard limits for all users" "$LIMITS_CONF" 2>/dev/null; then
            cat >> "$LIMITS_CONF" << 'EOF'

# Hard limits for all users
* hard nproc 200
* soft nproc 100
* hard nofile 1024
* soft nofile 512
* hard core 0
* soft core 0
* hard maxlogins 3
* soft maxlogins 3

root hard nproc 500
root soft nproc 250
EOF
            echo "  Updated $LIMITS_CONF"
        else
            echo "  Limits already configured."
        fi
    fi
    $SKIP_SECTION && return

    PAM_AUTH="/etc/pam.d/common-auth"
    if [ -f "$PAM_AUTH" ]; then
        if confirm "Add faillock (account lockout) to $PAM_AUTH?"; then
            if ! grep -q "pam_faillock.so" "$PAM_AUTH"; then
                cat >> "$PAM_AUTH" << 'EOF'
auth required pam_faillock.so preauth silent audit deny=5 unlock_time=900
auth required pam_faillock.so authfail audit deny=5 unlock_time=900
EOF
                echo "  Added faillock to $PAM_AUTH"
            else
                echo "  faillock already present."
            fi
        fi
        $SKIP_SECTION && return
    fi

    for f in /etc/pam.d/common-auth /etc/pam.d/system-auth; do
        [ -f "$f" ] || continue
        confirm "  Remove nullok from $f?" || { skip_return && return; continue; }
        sed -i 's/\bnullok\b//g' "$f"
        echo "  Removed nullok from $f"
    done

    if confirm "Harden SSH client config?"; then
        cat > /etc/ssh/ssh_config << 'EOF'
Host *
    Ciphers aes256-gcm@openssh.com,chacha20-poly1305@openssh.com
    MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
    KexAlgorithms curve25519-sha256,curve25519-sha256@libssh.org
    HostKeyAlgorithms ssh-ed25519,rsa-sha2-512
    ForwardAgent no
    ForwardX11 no
    PermitLocalCommand no
    ProxyCommand none
    ConnectTimeout 10
    ServerAliveInterval 300
    ServerAliveCountMax 2
    StrictHostKeyChecking ask
    VerifyHostKeyDNS yes
    CheckHostIP yes
EOF
        echo "  Updated /etc/ssh/ssh_config"
    fi
    $SKIP_SECTION && return

    if systemctl is-active --quiet sshd 2>/dev/null; then
        if confirm "Harden SSH server config?"; then
            cat > /etc/ssh/sshd_config << 'EOF'
ListenAddress 127.0.0.1
Protocol 2
HostKey /etc/ssh/ssh_host_ed25519_key
HostKey /etc/ssh/ssh_host_rsa_key
PermitRootLogin no
PasswordAuthentication no
PermitEmptyPasswords no
ChallengeResponseAuthentication no
UsePAM yes
AuthenticationMethods publickey
MaxAuthTries 3
MaxSessions 2
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding no
PermitTunnel no
GatewayPorts no
Ciphers aes256-gcm@openssh.com,chacha20-poly1305@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
KexAlgorithms curve25519-sha256,curve25519-sha256@libssh.org
EOF
            echo "  Updated /etc/ssh/sshd_config"
            systemctl reload sshd 2>/dev/null || true
        fi
        $SKIP_SECTION && return
    fi

    echo "  Done."
}

# =============================================================================
# 8. perms.sh – Permission hardening
# =============================================================================

section_perms() {
    echo ""
    echo "=== [8/11] Hardening file permissions ==="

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

    if confirm "Remove SUID/SGID from risky binaries?"; then
        for bin in "${SUID_REMOVE[@]}"; do
            [ -f "$bin" ] || continue
            confirm "  Remove SUID from $bin?" || { skip_return && return; continue; }
            chmod -s "$bin"
            echo "  Removed SUID/SGID from: $bin"
        done
    fi
    $SKIP_SECTION && return

    declare -A FILE_PERMS=(
        ["/root"]="700"
        ["/etc/crontab"]="600"
        ["/etc/cron.d"]="700"
        ["/etc/cron.daily"]="700"
        ["/etc/cron.weekly"]="700"
        ["/etc/cron.monthly"]="700"
        ["/etc/cron.hourly"]="700"
        ["/etc/passwd-"]="600"
        ["/etc/shadow"]="600"
        ["/etc/shadow-"]="600"
        ["/etc/gshadow"]="600"
        ["/etc/gshadow-"]="600"
        ["/etc/passwd"]="644"
        ["/etc/group"]="644"
    )

    if confirm "Harden sensitive file/directory permissions?"; then
        for path in "${!FILE_PERMS[@]}"; do
            [ -e "$path" ] || continue
            chmod "${FILE_PERMS[$path]}" "$path"
            echo "  Set $path to ${FILE_PERMS[$path]}"
        done
    fi
    $SKIP_SECTION && return

    for f in /etc/ssh/sshd_config /boot/grub/grub.cfg /boot/grub2/grub.cfg; do
        [ -f "$f" ] || continue
        confirm "  Set $f to 600?" || { skip_return && return; continue; }
        chmod 600 "$f" 2>/dev/null || true
    done

    for d in /etc/iptables /etc/ufw; do
        [ -d "$d" ] || continue
        confirm "  Set $d to 700?" || { skip_return && return; continue; }
        chmod 700 "$d" 2>/dev/null || true
    done

    echo "  Done."
}

# =============================================================================
# 9. sysctl.sh – Kernel parameter hardening
# =============================================================================

section_sysctl() {
    echo ""
    echo "=== [9/11] Applying sysctl hardening ==="
    confirm "Apply kernel sysctl hardening?" || return 0

    SYSCTL_FILE="/etc/sysctl.d/99-hardened.conf"

    cat > "$SYSCTL_FILE" << 'EOF'
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.yama.ptrace_scope = 2
kernel.sysrq = 0
kernel.perf_event_paranoid = 3
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.unprivileged_userns_clone = 0
kernel.core_pattern = |/bin/false
fs.suid_dumpable = 0
kernel.randomize_va_space = 2
kernel.printk = 3 3 3 3
fs.protected_symlinks = 1
fs.protected_hardlinks = 1
fs.protected_fifos = 2
fs.protected_regular = 2
net.ipv4.ip_forward = 0
net.ipv6.conf.all.forwarding = 0
net.ipv6.conf.default.forwarding = 0
net.ipv4.conf.all.mc_forwarding = 0
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_syn_retries = 2
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_max_syn_backlog = 4096
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
net.ipv6.conf.all.accept_ra = 0
net.ipv6.conf.default.accept_ra = 0
net.ipv6.conf.all.autoconf = 0
net.ipv6.conf.default.autoconf = 0
net.ipv4.tcp_rfc1337 = 1
net.ipv4.tcp_timestamps = 0
net.ipv4.tcp_sack = 0
net.ipv4.tcp_dsack = 0
net.ipv4.tcp_fack = 0
net.ipv4.ip_local_port_range = 32768 60999
net.ipv4.conf.all.arp_ignore = 1
net.ipv4.conf.all.arp_announce = 2
net.bridge.bridge-nf-call-iptables = 0
net.bridge.bridge-nf-call-ip6tables = 0
net.bridge.bridge-nf-call-arptables = 0
net.ipv4.conf.all.proxy_arp = 0
net.ipv4.conf.default.proxy_arp = 0
net.ipv4.conf.all.bootp_relay = 0
vm.mmap_min_addr = 65536
vm.mmap_rnd_bits = 32
vm.mmap_rnd_compat_bits = 16
vm.unprivileged_userfaultfd = 0
EOF
    echo "  Base sysctl rules written."

    IFACE_FILE="/etc/sysctl.d/99-iface-allow.conf"
    cat > "$IFACE_FILE" << 'EOF'
net.ipv4.conf.lo.accept_redirects = 0
net.ipv4.conf.lo.send_redirects = 0
net.ipv4.conf.lo.accept_source_route = 0
net.ipv4.conf.lo.log_martians = 0
EOF

    for iface in $(ip link show 2>/dev/null | awk -F': ' '{print $2}' | grep -E '^(en|eth|wl|wlan)' | head -2); do
        confirm "  Write per-interface rules for $iface?" || { skip_return && return; continue; }
        cat >> "$IFACE_FILE" << EOF

net.ipv4.conf.$iface.accept_redirects = 0
net.ipv4.conf.$iface.send_redirects = 0
net.ipv4.conf.$iface.accept_source_route = 0
net.ipv4.conf.$iface.rp_filter = 1
net.ipv4.conf.$iface.log_martians = 1
net.ipv4.conf.$iface.arp_ignore = 1
net.ipv4.conf.$iface.arp_announce = 2
net.ipv4.conf.$iface.proxy_arp = 0
net.ipv4.conf.$iface.forwarding = 0
EOF
        echo "  Added rules for $iface"
    done

    echo "  Interface-specific rules written."

    if confirm "Apply sysctl rules now?"; then
        sysctl --system 2>/dev/null || true
    fi
    $SKIP_SECTION && return

    echo "  Done."
}

# =============================================================================
# 10. systemd.sh – Systemd service masking
# =============================================================================

section_systemd() {
    echo ""
    echo "=== [10/11] Masking unwanted systemd services ==="

    SERVICES=(
        avahi-daemon cups bluetooth ModemManager
        apport whoopsie kerneloops saned rpcbind
        nfs-server rsync telnet rsh rlogin
        libvirtd virtlogd virtlockd docker containerd lxd lxcfs
    )

    confirm "Stop, disable, and mask unwanted services?" || return 0
    for svc in "${SERVICES[@]}"; do
        if systemctl list-unit-files --no-pager "${svc}.service" 2>/dev/null | grep -q "${svc}.service"; then
            confirm "  Mask $svc?" || { skip_return && return; continue; }
            systemctl stop    "${svc}" 2>/dev/null || true
            systemctl disable "${svc}" 2>/dev/null || true
            systemctl mask    "${svc}" 2>/dev/null || true
            echo "  Masked: $svc"
        fi
    done

    echo "  Done."
}

# =============================================================================
# 11. udev.sh – udev rules
# =============================================================================

section_udev() {
    echo ""
    echo "=== [11/11] Creating udev rules ==="

    if confirm "Create udev rules to block virtualization modules?"; then
        cat > /etc/udev/rules.d/99-block-virtualization.rules << 'EOF'
SUBSYSTEM=="module", DEVPATH=="/module/kvm", ACTION=="add", ATTR{parameters/disable}=="N", RUN+="/bin/sh -c 'echo 1 > /sys/module/kvm/parameters/disable'"
SUBSYSTEM=="module", DEVPATH=="/module/kvm_intel", ACTION=="add", RUN+="/bin/sh -c 'echo 1 > /sys/module/kvm_intel/parameters/disable'"
SUBSYSTEM=="module", DEVPATH=="/module/kvm_amd", ACTION=="add", RUN+="/bin/sh -c 'echo 1 > /sys/module/kvm_amd/parameters/disable'"
SUBSYSTEM=="module", DEVPATH=="/module/vmmon", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vmnet", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vmblock", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vsock", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxdrv", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxnetflt", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxnetadp", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/vboxpci", OPTIONS="ignore_device"
SUBSYSTEM=="module", DEVPATH=="/module/xen*", OPTIONS="ignore_device"
EOF
        echo "  Created 99-block-virtualization.rules"
    fi
    $SKIP_SECTION && return

    if confirm "Create udev rules to block virtual network interfaces?"; then
        cat > /etc/udev/rules.d/99-block-networking.rules << 'EOF'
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
        echo "  Created 99-block-networking.rules"
    fi
    $SKIP_SECTION && return

    if command -v udevadm &>/dev/null; then
        if confirm "Reload udev rules?"; then
            udevadm control --reload-rules && udevadm trigger || true
        fi
        $SKIP_SECTION && return
    fi

    echo "  Done."
}

# =============================================================================
# Main execution
# =============================================================================

echo ""
echo "=============================================="
echo "  System Hardening Script"
echo "  Mode: $MODE"
echo "=============================================="
echo ""

section_bashrc
section_boot
section_daemon
section_fstab
section_modules
section_packages
section_pam
section_perms
section_sysctl
section_systemd
section_udev

echo ""
echo "=============================================="
echo "  All hardening sections complete."
echo "=============================================="
