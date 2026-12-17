#!/usr/bin/env bash
# =============================================================================
# prep-generic.sh - Unified Linux guest preparation for CAPEv2
# Works on Ubuntu, Debian, Rocky, Alma, RHEL, Fedora, Oracle Linux
# Run as root from the CAPEGUEST CD inside the guest:
#   sudo mount /dev/disk/by-label/CAPEGUEST /mnt && sudo bash /mnt/prep-generic.sh
# =============================================================================
set -Eeuo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENT_DIR="/opt/cape-agent"

log()  { printf '\e[1;32m[+]\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33m[!]\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31m[x]\e[0m %s\n' "$*" >&2; exit 1; }
trap 'die "Failed at line $LINENO: $BASH_COMMAND"' ERR

[[ $EUID -eq 0 ]] || die "Run as root."
[[ -f $SRC/guest-settings.env ]] || die "guest-settings.env not found next to this script"
# shellcheck source=/dev/null
source "$SRC/guest-settings.env"     # VM_IP PREFIX GATEWAY DNS AGENT_PORT RPM_PACKAGES

# -----------------------------------------------------------------------------
# Distro detection
# -----------------------------------------------------------------------------
# shellcheck source=/dev/null
. /etc/os-release
case "${ID:-}" in
  ubuntu|debian)            FAMILY=debian ;;
  rocky|rhel|almalinux|centos|fedora|ol) FAMILY=rhel ;;
  *) die "Unsupported distribution: ${ID:-unknown}" ;;
esac
log "Detected $PRETTY_NAME ($FAMILY)"

command -v python3 >/dev/null || die "python3 is missing - install it from the distro media first"

# -----------------------------------------------------------------------------
# 1. Static IP
# -----------------------------------------------------------------------------
IFACE=$(ip -o link show | awk -F': ' '$2!="lo"{print $2; exit}' | cut -d@ -f1)
[[ -n $IFACE ]] || die "No network interface found"
log "Configuring $IFACE: $VM_IP/$PREFIX gw/dns $GATEWAY"

if [[ $FAMILY == debian ]]; then
  mkdir -p /etc/netplan/disabled
  find /etc/netplan -maxdepth 1 -name '*.yaml' ! -name '99-cape.yaml' -exec mv {} /etc/netplan/disabled/ \;
  cat > /etc/netplan/99-cape.yaml <<EOF
network:
  version: 2
  ethernets:
    $IFACE:
      dhcp4: false
      dhcp6: false
      addresses: [$VM_IP/$PREFIX]
      routes:
        - to: default
          via: $GATEWAY
      nameservers:
        addresses: [$DNS]
EOF
  chmod 600 /etc/netplan/99-cape.yaml
  netplan apply
else
  CON=$(nmcli -g NAME,DEVICE con show | awk -F: -v d="$IFACE" '$2==d{print $1; exit}')
  if [[ -z $CON ]]; then
    nmcli con add type ethernet ifname "$IFACE" con-name cape-static
    CON=cape-static
  fi
  nmcli con mod "$CON" ipv4.method manual ipv4.addresses "$VM_IP/$PREFIX" \
    ipv4.gateway "$GATEWAY" ipv4.dns "$DNS" ipv6.method disabled connection.autoconnect yes
  nmcli con up "$CON"
fi

# -----------------------------------------------------------------------------
# 2. Firewall / SELinux
# -----------------------------------------------------------------------------
if [[ $FAMILY == debian ]]; then
  command -v ufw >/dev/null && ufw disable || true
else
  systemctl disable --now firewalld 2>/dev/null || true
  if command -v setenforce >/dev/null; then
    setenforce 0 || true
    sed -i -E 's/^SELINUX=.*/SELINUX=permissive/' /etc/selinux/config
    log "SELinux set to permissive"
  fi
fi

# -----------------------------------------------------------------------------
# 3. Disable automatic updates / background noise
# -----------------------------------------------------------------------------
if [[ $FAMILY == debian ]]; then
  systemctl disable --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true
  cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
EOF
  command -v snap >/dev/null && snap refresh --hold 2>/dev/null || true
  systemctl disable --now motd-news.timer 2>/dev/null || true
else
  systemctl disable --now dnf-makecache.timer dnf-automatic.timer 2>/dev/null || true
fi
systemctl disable --now systemd-timesyncd chronyd 2>/dev/null || true

# -----------------------------------------------------------------------------
# 4. Optional packages (offline)
# -----------------------------------------------------------------------------
if [[ $FAMILY == debian ]]; then
  if compgen -G "$SRC/debs/*.deb" >/dev/null; then
    log "Installing bundled .debs"
    dpkg -i "$SRC"/debs/*.deb || warn "Some .debs failed (release mismatch or missing deps)"
  fi
else
  # Find the Rocky/RHEL DVD (carries BaseOS/AppStream repositories)
  DVD=""
  for dev in /dev/sr*; do
    mnt=$(mktemp -d)
    if mount -o ro "$dev" "$mnt" 2>/dev/null; then
      if [[ -d $mnt/BaseOS ]]; then DVD=$mnt; break; fi
      umount "$mnt"
    fi
    rmdir "$mnt" 2>/dev/null || true
  done
  if [[ -n $DVD && -n ${RPM_PACKAGES// } ]]; then
    log "Using install DVD at $DVD as a local repository"
    cat > /etc/yum.repos.d/cape-dvd.repo <<EOF
[cape-dvd-baseos]
name=DVD BaseOS
baseurl=file://$DVD/BaseOS
enabled=1
gpgcheck=0
[cape-dvd-appstream]
name=DVD AppStream
baseurl=file://$DVD/AppStream
enabled=1
gpgcheck=0
EOF
    # shellcheck disable=SC2086
    dnf -y --disablerepo='*' --enablerepo='cape-dvd-*' install $RPM_PACKAGES \
      || warn "dnf install failed for: $RPM_PACKAGES"
    rm -f /etc/yum.repos.d/cape-dvd.repo
    umount "$DVD" || true
  elif [[ -n ${RPM_PACKAGES// } ]]; then
    warn "Install DVD not found - skipping packages: $RPM_PACKAGES"
  fi
fi

# -----------------------------------------------------------------------------
# 5. CAPE agent as a root systemd service
# -----------------------------------------------------------------------------
# The upstream agent refuses to start unless Python is 32-bit. On a normal 64-bit
# Linux guest that check must be neutralised so the system keeps working.
# We copy agent.py and disable only that guard.
install -d -m 0700 "$AGENT_DIR"
install -m 0600 "$SRC/agent.py" "$AGENT_DIR/agent.py"

PYBITS=$(python3 -c "import struct;print(struct.calcsize('P')*8)")
if [[ $PYBITS != 32 ]]; then
  if grep -qE 'calcsize\(.P.\)' "$AGENT_DIR/agent.py"; then
    python3 - "$AGENT_DIR/agent.py" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
# Force the 32/64-bit gate to treat this interpreter as acceptable.
s2 = re.sub(r'struct\.calcsize\(\s*["\']P["\']\s*\)\s*\*\s*8', '32', s)
if s2 != s:
    open(p, 'w').write(s2)
    print("[+] patched 32-bit architecture check in agent.py")
PY
  else
    warn "Could not find the arch check in agent.py (agent format changed); verify it starts on 64-bit."
  fi
fi

cat > /etc/systemd/system/cape-agent.service <<EOF
[Unit]
Description=CAPE agent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=$AGENT_DIR
ExecStart=$(command -v python3) $AGENT_DIR/agent.py
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now cape-agent

sleep 3
if python3 - "$AGENT_PORT" <<'PY'
import sys, urllib.request
urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/", timeout=5)
PY
then log "Agent answering on port $AGENT_PORT"
else warn "Agent not answering yet - check: journalctl -u cape-agent"; fi

log "Done. Reboot the guest, then on the host run: sudo ./install-offline.sh snapshot <vm-name>"