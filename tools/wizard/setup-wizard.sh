#!/usr/bin/env bash
# =============================================================================
# setup-wizard.sh - Interactive CAPEv2 Air-Gap Configuration Wizard
# Guides users through generating a validated capev2-airgap.conf
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
CONFIG_TEMPLATE="$ROOT_DIR/config/capev2-airgap.conf"
CONFIG_OUTPUT="$ROOT_DIR/config/capev2-airgap.conf"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log()   { echo -e "${GREEN}[+]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[x]${NC} $*"; }
info()  { echo -e "${CYAN}[i]${NC} $*"; }

# -----------------------------------------------------------------------------
# Distro Selection
# -----------------------------------------------------------------------------
select_distro() {
  echo
  info "=== Select Target Distribution (must match staging & target) ==="
  local distros=(
    "ubuntu-22.04:Ubuntu 22.04 LTS (APT)"
    "ubuntu-24.04:Ubuntu 24.04 LTS (APT)"
    "debian-12:Debian 12 Bookworm (APT)"
    "rocky-9:Rocky Linux 9 (DNF)"
    "alma-9:AlmaLinux 9 (DNF)"
    "rhel-9:Red Hat Enterprise Linux 9 (DNF)"
  )
  
  PS3=$'\n'"Select distro [1-6]: "
  select opt in "${distros[@]}"; do
    if [[ -n "$opt" ]]; then
      DISTRO="${opt%%:*}"
      log "Selected: $DISTRO"
      break
    fi
  done
}

# -----------------------------------------------------------------------------
# Hypervisor Selection
# -----------------------------------------------------------------------------
select_hypervisor() {
  echo
  info "=== Select Hypervisor ==="
  local hvs=(
    "kvm:KVM/libvirt (Linux native, best performance)"
    "esxi:VMware ESXi (via govc, enterprise)"
    "virtualbox:VirtualBox (cross-platform, desktop)"
  )
  
  PS3=$'\n'"Select hypervisor [1-3]: "
  select opt in "${hvs[@]}"; do
    if [[ -n "$opt" ]]; then
      HYPERVISOR="${opt%%:*}"
      log "Selected: $HYPERVISOR"
      break
    fi
  done
}

# -----------------------------------------------------------------------------
# Network Simulation
# -----------------------------------------------------------------------------
select_netsim() {
  echo
  info "=== Select Network Simulation ==="
  local nets=(
    "inetsim:INetSim (fake DNS/HTTP/SMTP/..., mature)"
    "fakenet:FakeNet-NG (Python, flexible, TLS interception)"
    "drop:Drop all traffic (static analysis only)"
    "none:No simulation (requires manual routing)"
  )
  
  PS3=$'\n'"Select network sim [1-4]: "
  select opt in "${nets[@]}"; do
    if [[ -n "$opt" ]]; then
      NETSIM="${opt%%:*}"
      log "Selected: $NETSIM"
      break
    fi
  done
}

# -----------------------------------------------------------------------------
# Guest VM Configuration
# -----------------------------------------------------------------------------
configure_vms() {
  echo
  info "=== Configure Guest VMs ==="
  info "Define analysis VMs. You can add multiple."
  
  VMS=()
  while true; do
    echo
    read -rp "Add a VM? [y/N]: " yn
    [[ "$yn" =~ ^[Yy]$ ]] || break
    
    read -rp "  VM name (e.g., win10, ubuntu): " vm_name
    read -rp "  Platform [windows/linux]: " vm_platform
    read -rp "  Static IP (e.g., 192.168.30.101): " vm_ip
    read -rp "  ISO path (e.g., /data/iso/Win10.iso): " vm_iso
    read -rp "  RAM (MB) [4096]: " vm_ram; vm_ram="${vm_ram:-4096}"
    read -rp "  vCPUs [2]: " vm_vcpus; vm_vcpus="${vm_vcpus:-2}"
    read -rp "  Disk (GB) [80]: " vm_disk; vm_disk="${vm_disk:-80}"
    read -rp "  OS variant (virt-install --osinfo list): " vm_osvariant
    read -rp "  Arch [x64]: " vm_arch; vm_arch="${vm_arch:-x64}"
    read -rp "  Tags (comma-separated, e.g., win10,malware): " vm_tags
    
    VMS+=("$vm_name $vm_platform $vm_ip $vm_iso $vm_ram $vm_vcpus $vm_disk $vm_osvariant $vm_arch $vm_tags")
    log "Added: $vm_name ($vm_platform)"
  done
}

# -----------------------------------------------------------------------------
# Threat Intelligence
# -----------------------------------------------------------------------------
configure_intel() {
  echo
  info "=== Threat Intelligence (Optional) ==="
  
  read -rp "Enable MISP IOC sync? [y/N]: " yn
  if [[ "$yn" =~ ^[Yy]$ ]]; then
    read -rp "  MISP URL (e.g., https://misp.example.com): " MISP_URL
    read -rp "  MISP API Key: " MISP_API_KEY
    read -rp "  Verify SSL? [Y/n]: " yn; [[ "$yn" =~ ^[Nn]$ ]] && MISP_VERIFY_SSL="false" || MISP_VERIFY_SSL="true"
  fi
  
  read -rp "Enable YARA rules sync? [Y/n]: " yn
  [[ "$yn" =~ ^[Nn]$ ]] && YARA_RULES_DIR="" || YARA_RULES_DIR="https://github.com/Yara-Rules/rules"
  
  read -rp "Enable Sigma rules sync? [Y/n]: " yn
  [[ "$yn" =~ ^[Nn]$ ]] && SIGMA_RULES_URL="" || SIGMA_RULES_URL="https://github.com/SigmaHQ/sigma"
}

# -----------------------------------------------------------------------------
# Generate Config
# -----------------------------------------------------------------------------
generate_config() {
  log "Generating $CONFIG_OUTPUT..."
  
  # Build VMS array string
  local vms_str="VMS=("
  for vm in "${VMS[@]}"; do
    vms_str+=$'\n  '"\"$vm\""
  done
  vms_str+=$'\n)'
  
  cat > "$CONFIG_OUTPUT" <<EOF
# =============================================================================
# capev2-airgap.conf - Generated by setup-wizard.sh on $(date -u +%F)
# =============================================================================

# -----------------------------------------------------------------------------
# Core Settings
# -----------------------------------------------------------------------------
CAPE_DIR="/opt/CAPEv2"
CAPE_USER="cape"
BUNDLE_DIR="/srv/capev2-bundle"

# -----------------------------------------------------------------------------
# Distro Selection
# -----------------------------------------------------------------------------
DISTRO="$DISTRO"

# -----------------------------------------------------------------------------
# Hypervisor Selection
# -----------------------------------------------------------------------------
HYPERVISOR="$HYPERVISOR"

# -----------------------------------------------------------------------------
# Network Simulation
# -----------------------------------------------------------------------------
NETSIM="$NETSIM"
ENABLE_NETSIM="yes"

# -----------------------------------------------------------------------------
# Database
# -----------------------------------------------------------------------------
DB_USER="cape"
DB_NAME="cape"
DB_PASSWORD="$(openssl rand -base64 24)"   # CHANGE THIS

# -----------------------------------------------------------------------------
# Isolated Analysis Network
# -----------------------------------------------------------------------------
NET_NAME="hostonly"
NET_BRIDGE="virbr1"
HOST_IP="192.168.30.1"
NETMASK="255.255.255.0"
NET_PREFIX="24"

# -----------------------------------------------------------------------------
# CAPE Repository
# -----------------------------------------------------------------------------
CAPE_REPO="https://github.com/kevoreilly/CAPEv2.git"
CAPE_REF="master"
KVM_USER=""
RUN_VIRTMANAGER="yes"
CAPE2_ARGS="base"
INSTALL_OPTIONAL_DEPS="no"
COMMUNITY_ARGS="-waf"
RUN_SURICATA_UPDATE="yes"
EXTRA_DEBS="inetsim genisoimage curl"
EXTRA_RPMS="inetsim genisoimage curl"

# -----------------------------------------------------------------------------
# Filesystem Overlay
# -----------------------------------------------------------------------------
OVERLAY_PATHS="/usr /etc /opt /var/lib/suricata"
OVERLAY_EXCLUDE_REGEX='^/etc/(passwd|group|shadow|gshadow|subuid|subgid)-?$|^/etc/(hostname|hosts|machine-id|fstab|resolv\.conf|ld\.so\.cache|mtab|adjtime|timezone|localtime)$|^/etc/(netplan|ssh|cloud|apt|NetworkManager|systemd/network)/|^/etc/libvirt/qemu/|^/etc/sudoers\.d/90-cloud|/__pycache__/|\.pyc$|^/usr/share/(doc|man|info)/'

# -----------------------------------------------------------------------------
# Guest-side downloads
# -----------------------------------------------------------------------------
GUEST_PYTHON_URL="https://www.python.org/ftp/python/3.12.10/python-3.12.10.exe"
GUEST_PYTHON_VERSION="3.12"
GUEST_PIP_PACKAGES="pillow"
GUEST_UBUNTU_DEBS="strace"
GUEST_RPM_PACKAGES="strace"

# -----------------------------------------------------------------------------
# Offline Host Settings
# -----------------------------------------------------------------------------
VIRTIO_ISO=""
DISABLE_ONLINE_APT_SOURCES="yes"

# -----------------------------------------------------------------------------
# Guest VMs
# -----------------------------------------------------------------------------
$vms_str

VM_DISK_DIR="/var/lib/libvirt/images"
VM_SNAPSHOT="clean"
AGENT_PORT="8000"
VM_RECREATE="no"

# -----------------------------------------------------------------------------
# Threat Intelligence
# -----------------------------------------------------------------------------
MISP_URL="${MISP_URL:-}"
MISP_API_KEY="${MISP_API_KEY:-}"
MISP_VERIFY_SSL="${MISP_VERIFY_SSL:-true}"
YARA_RULES_DIR="${YARA_RULES_DIR:-}"
SIGMA_RULES_DIR="${SIGMA_RULES_DIR:-}"

# -----------------------------------------------------------------------------
# GUI / Theme
# -----------------------------------------------------------------------------
CAPE_WEB_DIR="/opt/CAPEv2/web"
INSTALL_CAPE_THEME="yes"
EOF

  log "Configuration written to $CONFIG_OUTPUT"
  warn "IMPORTANT: Edit DB_PASSWORD in the config before deployment!"
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
main() {
  clear
  echo -e "${CYAN}"
  cat <<'EOF'
╔════════════════════════════════════════════════════════════════════╗
║     CAPEv2 Air-Gap Build Kit - Interactive Setup Wizard          ║
║     Generates a validated capev2-airgap.conf for your environment ║
╚════════════════════════════════════════════════════════════════════╝
EOF
  echo -e "${NC}"
  
  select_distro
  select_hypervisor
  select_netsim
  configure_vms
  configure_intel
  generate_config
  
  echo
  log "Setup complete! Next steps:"
  echo "  1. Review config: cat $CONFIG_OUTPUT"
  echo "  2. Set a strong DB_PASSWORD"
  echo "  3. Run staging: sudo ./stages/stage-online.sh -c config/capev2-airgap.conf prepare"
}

main "$@"