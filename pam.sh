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
# PAM / limits conf
# ─────────────────────────────────────────────

LIMITS_CONF="/etc/security/limits.conf"

# Idempotent: only append if our block isn't already present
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

# Root gets slightly more room
root hard nproc 500
root soft nproc 250
EOF
    echo "Updated $LIMITS_CONF"
else
    echo "Limits already configured, skipping."
fi

# ── PAM faillock (account lockout) ──
PAM_AUTH="/etc/pam.d/common-auth"
if [ -f "$PAM_AUTH" ] && ! grep -q "pam_faillock.so" "$PAM_AUTH"; then
    cat >> "$PAM_AUTH" << 'EOF'
auth required pam_faillock.so preauth silent audit deny=5 unlock_time=900
auth required pam_faillock.so authfail audit deny=5 unlock_time=900
EOF
    echo "Added faillock to $PAM_AUTH"
else
    echo "faillock already present or file missing, skipping."
fi

# ── Disable null passwords ──
for f in /etc/pam.d/common-auth /etc/pam.d/system-auth; do
    [ -f "$f" ] && sed -i 's/\bnullok\b//g' "$f" && echo "Removed nullok from $f" || true
done

# ─────────────────────────────────────────────
# SSH conf
# ─────────────────────────────────────────────

# ── Client hardening ──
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
echo "Updated /etc/ssh/ssh_config"

# ── Server hardening (only if sshd is installed and active) ──
if systemctl is-active --quiet sshd 2>/dev/null; then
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
    echo "Updated /etc/ssh/sshd_config"
    systemctl reload sshd 2>/dev/null || true
fi

echo "Fin."
