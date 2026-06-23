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
# Sysctl conf
# ─────────────────────────────────────────────

WIFI_IFACE=$(iw dev 2>/dev/null | awk '$1=="Interface"{print $2}' | head -n1 || true)
IPHETH_IFACE=$(ip link show 2>/dev/null | awk -F': ' '{print $2}' | grep -E '^en[0-9]+|^eth[0-9]+' | head -n1 || true)

echo "Detected WiFi interface  : ${WIFI_IFACE:-none}"
echo "Detected ipheth interface: ${IPHETH_IFACE:-none}"

SYSCTL_FILE="/etc/sysctl.d/99-hardened.conf"

echo "Writing sysctl rules to $SYSCTL_FILE..."

cat > "$SYSCTL_FILE" << 'EOF'
# Hide kernel pointers in /proc (prevents KASLR bypass)
kernel.kptr_restrict = 2

# Restrict dmesg to root only (prevents info leaks)
kernel.dmesg_restrict = 1

# Restrict ptrace to parent processes only (prevents process injection)
kernel.yama.ptrace_scope = 2

# Disable magic SysRq key (prevents local attacks)
kernel.sysrq = 0

# Restrict kernel profiling
kernel.perf_event_paranoid = 3

# Disable unprivileged BPF (eBPF exploit mitigation)
kernel.unprivileged_bpf_disabled = 1

# Enable BPF JIT hardening
net.core.bpf_jit_harden = 2

# Restrict unprivileged user namespaces (container escape mitigation)
kernel.unprivileged_userns_clone = 0

# Disable core dumps (prevents sensitive data extraction)
kernel.core_pattern = |/bin/false
fs.suid_dumpable = 0

# Randomize memory layout (ASLR - full randomization)
kernel.randomize_va_space = 2

# Restrict access to kernel logs
kernel.printk = 3 3 3 3

# Prevent symlink and hardlink attacks
fs.protected_symlinks = 1
fs.protected_hardlinks = 1
fs.protected_fifos = 2
fs.protected_regular = 2

# ── Disable IP forwarding (we are not a router) ──
net.ipv4.ip_forward = 0
net.ipv6.conf.all.forwarding = 0
net.ipv6.conf.default.forwarding = 0

# ── Disable packet forwarding between interfaces ──
net.ipv4.conf.all.mc_forwarding = 0

# ── SYN flood protection ──
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_syn_retries = 2
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_max_syn_backlog = 4096

# ── Disable ICMP redirects (prevents MITM routing attacks) ──
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

# ── Disable sending ICMP redirects ──
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0

# ── Disable source routing (prevents spoofed packet routing) ──
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0

# ── Enable reverse path filtering (drop spoofed packets) ──
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# ── Disable ICMP broadcast responses (Smurf attack mitigation) ──
net.ipv4.icmp_echo_ignore_broadcasts = 1

# ── Ignore bogus ICMP error responses ──
net.ipv4.icmp_ignore_bogus_error_responses = 1

# ── Log martian packets (packets with impossible source addresses) ──
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1

# ── Disable IPv6 completely (comment out if you need IPv6) ──
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1

# ── Disable IPv6 router advertisements ──
net.ipv6.conf.all.accept_ra = 0
net.ipv6.conf.default.accept_ra = 0

# ── Disable IPv6 autoconfiguration ──
net.ipv6.conf.all.autoconf = 0
net.ipv6.conf.default.autoconf = 0

# ── TCP hardening ──
net.ipv4.tcp_rfc1337 = 1
net.ipv4.tcp_timestamps = 0
net.ipv4.tcp_sack = 0
net.ipv4.tcp_dsack = 0
net.ipv4.tcp_fack = 0

# ── Restrict local port range ──
net.ipv4.ip_local_port_range = 32768 60999

# ── ARP hardening (prevents ARP spoofing/poisoning) ──
net.ipv4.conf.all.arp_ignore = 1
net.ipv4.conf.all.arp_announce = 2

# ── Disable netfilter on bridges (container/VM isolation) ──
net.bridge.bridge-nf-call-iptables = 0
net.bridge.bridge-nf-call-ip6tables = 0
net.bridge.bridge-nf-call-arptables = 0

# ── Disable proxy ARP ──
net.ipv4.conf.all.proxy_arp = 0
net.ipv4.conf.default.proxy_arp = 0

# ── Disable bootp relay ──
net.ipv4.conf.all.bootp_relay = 0

# ── Disable ICMP echo (optional - uncomment to make host invisible to ping) ──
# net.ipv4.icmp_echo_ignore_all = 1

# Restrict mmap to prevent certain exploits
vm.mmap_min_addr = 65536

# Randomize mmap base address
vm.mmap_rnd_bits = 32
vm.mmap_rnd_compat_bits = 16

# Disable unprivileged access to userfaultfd (exploit mitigation)
vm.unprivileged_userfaultfd = 0
EOF

echo "Base sysctl rules written."

IFACE_FILE="/etc/sysctl.d/99-iface-allow.conf"

write_iface_rules() {
    local iface="$1"
    echo "Writing permissive rules for interface: $iface"
    cat >> "$IFACE_FILE" << EOF

# ── Allow rules for: $iface ──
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
}

cat > "$IFACE_FILE" << 'EOF'
# Loopback hardening
net.ipv4.conf.lo.accept_redirects = 0
net.ipv4.conf.lo.send_redirects = 0
net.ipv4.conf.lo.accept_source_route = 0
net.ipv4.conf.lo.log_martians = 0
EOF

[ -n "${WIFI_IFACE:-}" ]   && write_iface_rules "$WIFI_IFACE"
[ -n "${IPHETH_IFACE:-}" ] && write_iface_rules "$IPHETH_IFACE"

echo "Interface-specific rules written to $IFACE_FILE"

echo "Applying sysctl rules..."
sysctl --system
sysctl -p "$SYSCTL_FILE"
sysctl -p "$IFACE_FILE"

echo ""
echo "─────────────── Verification ───────────────"

check_sysctl() {
    local key="$1" expected="$2" actual
    actual=$(sysctl -n "$key" 2>/dev/null || echo "N/A")
    if [ "$actual" = "$expected" ]; then
        echo "  [OK]   $key = $actual"
    else
        echo "  [WARN] $key = $actual (expected $expected)"
    fi
}

check_sysctl "kernel.kptr_restrict"               "2"
check_sysctl "kernel.dmesg_restrict"              "1"
check_sysctl "kernel.sysrq"                       "0"
check_sysctl "kernel.randomize_va_space"          "2"
check_sysctl "kernel.unprivileged_bpf_disabled"   "1"
check_sysctl "net.ipv4.ip_forward"                "0"
check_sysctl "net.ipv4.conf.all.accept_redirects" "0"
check_sysctl "net.ipv4.conf.all.send_redirects"   "0"
check_sysctl "net.ipv4.conf.all.rp_filter"        "1"
check_sysctl "net.ipv4.tcp_syncookies"            "1"
check_sysctl "net.ipv4.tcp_timestamps"            "0"
check_sysctl "net.ipv4.tcp_sack"                  "0"
check_sysctl "net.ipv6.conf.all.disable_ipv6"     "1"
check_sysctl "vm.mmap_min_addr"                   "65536"

[ -n "${WIFI_IFACE:-}" ]   && check_sysctl "net.ipv4.conf.$WIFI_IFACE.forwarding"   "0"
[ -n "${IPHETH_IFACE:-}" ] && check_sysctl "net.ipv4.conf.$IPHETH_IFACE.forwarding" "0"

echo "Fin."
