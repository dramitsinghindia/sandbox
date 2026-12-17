#!/usr/bin/env bash
# =============================================================================
# rhel.sh - RHEL/Rocky/Alma distro driver
# Implements the distro driver interface for RHEL-family systems
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Distro Identification
# -----------------------------------------------------------------------------
distro_id() { echo "rhel"; }
distro_version() { . /etc/os-release; echo "${VERSION_ID%%.*}"; }
distro_codename() { echo ""; }  # RHEL doesn't use codenames

# -----------------------------------------------------------------------------
# Package Management (DNF/RPM)
# -----------------------------------------------------------------------------
pkg_update() {
  dnf makecache
}

pkg_install() {
  DEBIAN_FRONTEND=noninteractive dnf install -y "$@"
}

pkg_install_local() {
  local files=("$@")
  [[ ${#files[@]} -eq 0 ]] && return 0
  DEBIAN_FRONTEND=noninteractive dnf install -y --allow-downgrades "${files[@]}"
}

pkg_download() {
  # Download .rpms to current directory
  dnf download "$@"
}

pkg_list_installed() {
  rpm -qa --qf '%{NAME}=%{VERSION}-%{RELEASE}\n' | sort -u
}

pkg_repack() {
  local pkg=$1
  # rpmrebuild is not standard; use dnf repoquery + rpm2cpio workaround
  warn "pkg_repack not fully supported on RHEL; ensure packages are cached during staging"
  return 1
}

pkg_create_repo() {
  local dir=$1
  command -v createrepo_c >/dev/null || dnf install -y createrepo_c
  createrepo_c "$dir"
}

pkg_disable_online_sources() {
  # Move all .repo files aside except capev2-local
  local bk=/etc/yum.repos.d/airgap-disabled
  mkdir -p "$bk"
  find /etc/yum.repos.d -maxdepth 1 -name '*.repo' ! -name 'capev2-local.repo' -exec mv {} "$bk/" \;
}

# -----------------------------------------------------------------------------
# Service Management (systemd)
# -----------------------------------------------------------------------------
svc_enable_now() {
  systemctl enable --now "$1" >/dev/null 2>&1 || warn "Failed to enable/start $1"
}

svc_disable_now() {
  systemctl disable --now "$1" 2>/dev/null || true
}

svc_exists() {
  systemctl list-unit-files "$1.service" --no-legend 2>/dev/null | grep -q .
}

svc_map_logical_to_system() {
  case $1 in
    libvirt)   echo "libvirtd" ;;
    postgresql) echo "postgresql" ;;
    mongo)      echo "mongod" ;;
    *)          echo "$1" ;;
  esac
}

# -----------------------------------------------------------------------------
# System Configuration
# -----------------------------------------------------------------------------
sys_configure_tcpdump() {
  local tcpd; tcpd=$(command -v tcpdump) || die "tcpdump missing"
  getent group pcap >/dev/null || groupadd -r pcap
  chgrp pcap "$tcpd"; chmod 750 "$tcpd"
  setcap cap_net_raw,cap_net_admin=eip "$tcpd"
  # SELinux: allow tcpdump to read network
  if command -v semanage >/dev/null; then
    semanage fcontext -a -t bin_t "$tcpd" 2>/dev/null || true
    restorecon -v "$tcpd" 2>/dev/null || true
  fi
}

sys_configure_libvirt() {
  local user=$1
  for g in kvm libvirt libvirt-qemu pcap; do
    getent group "$g" >/dev/null && usermod -aG "$g" "$user"
  done
  local svc
  for svc in libvirtd libvirt; do
    svc_exists "$svc" && { svc_enable_now "$svc"; break; }
  done
  # SELinux: allow libvirt to manage VMs
  setsebool -P virt_use_nfs=1 virt_use_samba=1 2>/dev/null || true
}

sys_configure_firewall() {
  # Disable firewalld; libvirt manages its own nftables rules
  systemctl disable --now firewalld 2>/dev/null || true
}

sys_configure_selinux() {
  # Set to permissive for CAPE compatibility
  if command -v setenforce >/dev/null; then
    setenforce 0 2>/dev/null || true
    sed -i -E 's/^SELINUX=.*/SELINUX=permissive/' /etc/selinux/config
    log "SELinux set to permissive"
  fi
}

sys_configure_apparmor() {
  # Noop on RHEL
  true
}

# -----------------------------------------------------------------------------
# Network (libvirt)
# -----------------------------------------------------------------------------
net_create_isolated() {
  local name=$1 bridge=$2 ip=$3 netmask=$4
  if ! virsh net-info "$name" &>/dev/null; then
    local x; x=$(mktemp)
    cat > "$x" <<EOF
<network>
  <name>$name</name>
  <bridge name="$bridge" stp="on" delay="0"/>
  <ip address="$ip" netmask="$netmask"/>
</network>
EOF
    virsh net-define "$x"; rm -f "$x"
  fi
}

net_start() { virsh net-start "$1" 2>/dev/null || true; }
net_autostart() { virsh net-autostart "$1"; }

# -----------------------------------------------------------------------------
# Database
# -----------------------------------------------------------------------------
db_setup_postgresql() {
  local user=$1 pass=$2 name=$3
  svc_enable_now postgresql
  sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$user'" | grep -q 1 \
    || sudo -u postgres psql -c "CREATE ROLE \"$user\" LOGIN PASSWORD '$pass';"
  sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$name'" | grep -q 1 \
    || sudo -u postgres createdb -O "$user" "$name"
}

db_setup_mongodb() {
  local svc
  for svc in mongod mongodb; do
    svc_exists "$svc" && { svc_enable_now "$svc"; break; }
  done
}

# -----------------------------------------------------------------------------
# Python / Virtualenv
# -----------------------------------------------------------------------------
py_ensure_version() {
  command -v "python$1" >/dev/null
}

py_create_venv() {
  local path=$1 python_bin=$2
  "$python_bin" -m venv "$path"
}

py_install_wheels() {
  local venv=$1 wheel_dir=$2
  "$venv/bin/pip" install --no-index --find-links "$wheel_dir" --no-deps "$wheel_dir"/*.whl
}

py_detect_pkg_manager() {
  local cape_dir=$1
  if [[ -f $cape_dir/uv.lock ]]; then echo "uv"
  elif [[ -f $cape_dir/poetry.lock ]]; then echo "poetry"
  else die "Neither uv.lock nor poetry.lock found in $cape_dir"; fi
}

# -----------------------------------------------------------------------------
# Overlay / Filesystem
# -----------------------------------------------------------------------------
overlay_paths() { echo "/usr /etc /opt /var/lib/suricata"; }

overlay_exclude_regex() {
  cat <<'EOF'
^/etc/(passwd|group|shadow|gshadow|subuid|subgid)-?$|
^/etc/(hostname|hosts|machine-id|fstab|resolv\.conf|ld\.so\.cache|mtab|adjtime|timezone|localtime)$|
^/etc/(ssh|cloud|dnf|yum|NetworkManager|systemd/network)/|
^/etc/libvirt/qemu/|
^/etc/sudoers\.d/90-cloud|
/__pycache__/|
\.pyc$|
^/usr/share/(doc|man|info)/
EOF
}

# -----------------------------------------------------------------------------
# Staging Helpers
# -----------------------------------------------------------------------------
staging_keep_debs() {
  # DNF keeps packages by default in /var/cache/dnf
  # Ensure we don't clean them
  cat > /etc/dnf/dnf.conf.d/99capev2-keep-rpms <<'EOF'
[main]
keepcache=True
EOF
}

staging_install_helpers() {
  pkg_install git curl ca-certificates rpm-build createrepo_c dnf-plugins-core
}

# -----------------------------------------------------------------------------
# Export all functions
# -----------------------------------------------------------------------------
export -f distro_id distro_version distro_codename
export -f pkg_update pkg_install pkg_install_local pkg_download pkg_list_installed pkg_repack pkg_create_repo pkg_disable_online_sources
export -f svc_enable_now svc_disable_now svc_exists svc_map_logical_to_system
export -f sys_configure_tcpdump sys_configure_libvirt sys_configure_firewall sys_configure_selinux sys_configure_apparmor
export -f net_create_isolated net_start net_autostart
export -f db_setup_postgresql db_setup_mongodb
export -f py_ensure_version py_create_venv py_install_wheels py_detect_pkg_manager
export -f overlay_paths overlay_exclude_regex
export -f staging_keep_debs staging_install_helpers