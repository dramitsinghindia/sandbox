#!/usr/bin/env bash
# =============================================================================
# debian.sh - Debian/Ubuntu distro driver
# Implements the distro driver interface for Debian-family systems
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Distro Identification
# -----------------------------------------------------------------------------
distro_id() { echo "debian"; }
distro_version() { . /etc/os-release; echo "${VERSION_ID%%.*}"; }
distro_codename() { . /etc/os-release; echo "${VERSION_CODENAME:-}"; }

# -----------------------------------------------------------------------------
# Package Management (APT)
# -----------------------------------------------------------------------------
pkg_update() {
  DEBIAN_FRONTEND=noninteractive apt-get update
}

pkg_install() {
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

pkg_install_local() {
  local files=("$@")
  [[ ${#files[@]} -eq 0 ]] && return 0
  DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades "${files[@]}"
}

pkg_download() {
  # Download .debs to /var/cache/apt/archives (requires staging_keep_debs called first)
  DEBIAN_FRONTEND=noninteractive apt-get download "$@"
}

pkg_list_installed() {
  dpkg-query -W -f='${binary:Package}=${Version}\n' | sort -u
}

pkg_repack() {
  local pkg=$1
  ( cd /var/cache/apt/archives && dpkg-repack "$pkg" >/dev/null )
}

pkg_create_repo() {
  local dir=$1
  ( cd "$dir" && dpkg-scanpackages --multiversion . /dev/null 2>/dev/null | gzip -9c > Packages.gz )
}

pkg_disable_online_sources() {
  local bk=/etc/apt/airgap-disabled-sources
  mkdir -p "$bk"
  [[ -f /etc/apt/sources.list ]] && mv /etc/apt/sources.list "$bk/" && touch /etc/apt/sources.list
  find /etc/apt/sources.list.d -maxdepth 1 -type f ! -name 'capev2-local.list' -exec mv {} "$bk/" \;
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
  if command -v aa-disable >/dev/null; then
    aa-disable "$tcpd" 2>/dev/null || true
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
}

sys_configure_firewall() {
  # Disable ufw if present; nftables rules managed by libvirt
  command -v ufw >/dev/null && ufw disable 2>/dev/null || true
}

sys_configure_selinux() {
  # Noop on Debian
  true
}

sys_configure_apparmor() {
  systemctl reload apparmor 2>/dev/null || true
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
^/etc/(netplan|ssh|cloud|apt|NetworkManager|systemd/network)/|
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
  cat > /etc/apt/apt.conf.d/99capev2-keep-debs <<'EOF'
APT::Keep-Downloaded-Packages "true";
Binary::apt::APT::Keep-Downloaded-Packages "true";
APT::Clean-Installed "false";
EOF
}

staging_install_helpers() {
  pkg_install git curl ca-certificates dpkg-dev dpkg-repack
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