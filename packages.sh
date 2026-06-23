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
# Package removal
# ─────────────────────────────────────────────

if [ -f /etc/os-release ]; then
    . /etc/os-release
    DISTRO="${ID:-unknown}"
else
    echo "Cannot detect distro. Exiting."
    exit 1
fi

echo "Detected distro: $DISTRO"

# Common packages shared across distros (by logical group)
COMMON_PKGS_COMMENT="avahi cups bind ppp v4l strace locate"

case "$DISTRO" in

    # ── Debian / Ubuntu family ──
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

    # ── RHEL / CentOS / Fedora / Rocky / Alma ──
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

    # ── Arch / Manjaro / EndeavourOS ──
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

    # ── OpenSUSE / SLES ──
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

    # ── Alpine ──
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

    # ── Gentoo ──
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
        echo "Unsupported distro: $DISTRO"
        exit 1
        ;;
esac

echo "Starting package removal..."

failed=()
for pkg in "${PACKAGES[@]}"; do
    echo "Removing: $pkg"
    if ! $PKG_REMOVE "$pkg" 2>/dev/null; then
        echo "  [skipped] $pkg not found or already removed"
        failed+=("$pkg")
    fi
done

if [ -n "${PKG_AUTOREMOVE:-}" ]; then
    echo "Running autoremove/cleanup..."
    $PKG_AUTOREMOVE
fi

[ ${#failed[@]} -gt 0 ] && echo "Skipped (not installed): ${failed[*]}"
echo "Fin."
