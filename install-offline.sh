#!/usr/bin/env bash
# =============================================================================
# install-offline.sh - Install CAPEv2 + hypervisor on the AIR-GAPPED host from a
# bundle produced by stage-online.sh. No network access is used.
#
# Phases (run as root):
#   host       verify bundle, install packages, accounts, overlay, CAPE tree,
#              Python env, tcpdump/apparmor, database, CAPE config (all VMs),
#              isolated network, network simulation
#   vm [name]  create guest VMs from the VMS table (all, or just <name>), each
#              with a CAPEGUEST tools CD; then prepare each guest by hand
#   snapshot [name]  verify the agent answers and take the clean snapshot (all
#              VMs, or just <name>), then power the VM off
#   start      enable and start all CAPE services
#   status     show services, VMs, snapshots and networks
#
# Individual host sub-steps can be run on their own:
#   verify packages accounts overlay cape python system database configure network netsim
#
# Usage: sudo ./install-offline.sh [-c config] [-b bundle_dir] <phase> [vm-name]
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${SCRIPT_DIR}/capev2-airgap.conf"
OPT_BUNDLE=""

# -----------------------------------------------------------------------------
# Load libraries
# -----------------------------------------------------------------------------
source "${SCRIPT_DIR}/lib/core.sh"
source "${SCRIPT_DIR}/lib/bundle.sh"
source "${SCRIPT_DIR}/intel/intel-driver.sh"
source "${SCRIPT_DIR}/gui/theme-install.sh"

# -----------------------------------------------------------------------------
# Logging & utilities
# -----------------------------------------------------------------------------
log()  { printf '\e[1;32m[+]\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33m[!]\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31m[x]\e[0m %s\n' "$*" >&2; exit 1; }
trap 'die "Failed at line $LINENO: $BASH_COMMAND"' ERR

usage() { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

# -----------------------------------------------------------------------------
# Load configuration and drivers
# -----------------------------------------------------------------------------
load_all_configs() {
  [[ -f $CONFIG ]] || die "Config not found: $CONFIG"
  source "$CONFIG"

  [[ -n $OPT_BUNDLE ]] && BUNDLE_DIR="$OPT_BUNDLE"

  # Load distro-specific config
  local distro_conf="${SCRIPT_DIR}/distro/${DISTRO}.conf"
  [[ -f $distro_conf ]] || die "Distro config not found: $distro_conf"
  source "$distro_conf"

  # Load hypervisor config
  local hv_conf="${SCRIPT_DIR}/hypervisor/${HYPERVISOR}.conf"
  [[ -f $hv_conf ]] || die "Hypervisor config not found: $hv_conf"
  source "$hv_conf"

  # Source driver implementations
  source "$DISTRO_CONF"
  source "$HYPERVISOR_CONF"
  source "$NETSIM_CONF"
  source "$DATABASE_CONF"

  META="$BUNDLE_DIR/meta"
}

require_root() { [[ $EUID -eq 0 ]] || die "Run as root (sudo)."; }

# -----------------------------------------------------------------------------
# Host sub-steps
# -----------------------------------------------------------------------------
step_verify() {
  verify_bundle_checksums
  # shellcheck source=/dev/null
  . /etc/os-release
  local expected_version
  case $DISTRO in
    ubuntu-22.04) expected_version="22.04" ;;
    ubuntu-24.04) expected_version="24.04" ;;
    debian-12) expected_version="12" ;;
    debian-11) expected_version="11" ;;
    rocky-9|alma-9|rhel-9) expected_version="9" ;;
    *) expected_version="" ;;
  esac
  [[ -z $expected_version || ${VERSION_ID:-} == "$expected_version" ]] || \
    warn "Host is $PRETTY_NAME, bundle built for $DISTRO"
  log "Bundle OK (CAPE commit $(cat "$META/cape-commit" 2>/dev/null || echo unknown), built $(cat "$META/built-at" 2>/dev/null))"
}

step_packages() {
  log "Configuring local package repository"
  pkg_disable_online_sources

  local repo_file
  if [[ $DISTRO_FAMILY == "debian" ]]; then
    repo_file="/etc/apt/sources.list.d/capev2-local.list"
    echo "deb [trusted=yes] file:$BUNDLE_DIR/debs ./" > "$repo_file"
    apt-get update
  else
    repo_file="/etc/yum.repos.d/capev2-local.repo"
    cat > "$repo_file" <<EOF
[capev2-local]
name=CAPEv2 Local Repository
baseurl=file://$BUNDLE_DIR/rpms
enabled=1
gpgcheck=0
EOF
    dnf makecache
  fi

  mapfile -t pkgs < <(grep -v '^\s*$' "$META/packages.txt")
  log "Installing ${#pkgs[@]} packages (pinned versions)"
  if ! pkg_install "${pkgs[@]}"; then
    warn "Pinned install failed; falling back to installing every bundled package"
    if [[ $DISTRO_FAMILY == "debian" ]]; then
      pkg_install_local "$BUNDLE_DIR"/debs/*.deb
    else
      pkg_install_local "$BUNDLE_DIR"/rpms/*.rpm
    fi
  fi
}

step_accounts() {
  log "Recreating users/groups created on staging"
  python3 - "$META/accounts.json" <<'PY'
import json, sys, subprocess, grp, pwd
d = json.load(open(sys.argv[1]))
def run(*a):
    r = subprocess.run(a, capture_output=True, text=True)
    if r.returncode: print(f"[!] {' '.join(a)}: {r.stderr.strip()}", file=sys.stderr)
def exists_g(n):
    try: grp.getgrnam(n); return True
    except KeyError: return False
def exists_u(n):
    try: pwd.getpwnam(n); return True
    except KeyError: return False
for g in d['groups']:
    if not exists_g(g['name']):
        run('groupadd', *(['-r'] if g['gid'] < 1000 else []), g['name'])
for u in d['users']:
    if exists_u(u['name']): continue
    args = ['useradd', '-s', u['shell'], '-d', u['home']]
    args += ['-r', '-M'] if u['uid'] < 1000 else ['-m']
    if u['primary_group'] and exists_g(u['primary_group']): args += ['-g', u['primary_group']]
    else: args += ['-U']
    run(*args, u['name'])
for g, m in d['members']:
    if exists_g(g) and exists_u(m): run('usermod', '-aG', g, m)
PY
  id "$CAPE_USER" &>/dev/null || useradd -m -s /bin/bash "$CAPE_USER"
}

step_overlay() {
  extract_overlay_tarball
}

step_cape() {
  extract_cape_tree_tarball
}

step_python() {
  local pyver pkgmgr venv="$CAPE_DIR/.venv"
  pyver=$(read_meta python-version); pkgmgr=$(read_meta pkg-manager)
  py_ensure_version "$pyver" || die "python$pyver not installed (check packages step)"

  log "Creating virtualenv $venv (python$pyver) from wheelhouse"
  rm -rf "$venv"
  py_create_venv "$venv" "python$pyver"
  py_install_wheels "$venv" "$(BUNDLE_WHEELS)"
  sudo -u "$CAPE_USER" "$venv/bin/pip" check || warn "pip check reported issues (see above)"
  [[ -s $META/wheel-failures.txt ]] && warn "These packages had no wheel on staging: $(tr '\n' ' ' < "$META/wheel-failures.txt")"

  if [[ $pkgmgr == poetry ]]; then
    if ! command -v poetry >/dev/null && [[ ! -x /etc/poetry/bin/poetry ]]; then
      log "Installing poetry from wheelhouse into /opt/poetry"
      "python$pyver" -m venv /opt/poetry
      /opt/poetry/bin/pip install --no-index --find-links "$BUNDLE_DIR/wheels-poetry" poetry
      ln -sf /opt/poetry/bin/poetry /usr/local/bin/poetry
    fi
    local pbin; pbin=$(command -v poetry || echo /etc/poetry/bin/poetry)
    while IFS= read -r b; do
      [[ $b == */poetry && ! -e $b ]] && { mkdir -p "$(dirname "$b")"; ln -sf "$pbin" "$b"; log "  linked $b -> $pbin"; }
    done < "$META/execstart-binaries.txt"
    cape_run "poetry config virtualenvs.in-project true"
    cape_run "poetry env info -p" | grep -q "$venv" || warn "poetry is not picking up $venv - check 'poetry env info'"
  else
    install -m 0755 "$BUNDLE_DIR/tools/uv" /usr/local/bin/uv
    while IFS= read -r b; do
      [[ $b == */uv && ! -e $b ]] && { mkdir -p "$(dirname "$b")"; ln -sf /usr/local/bin/uv "$b"; }
    done < "$META/execstart-binaries.txt"
    local u
    for u in /lib/systemd/system/cape*.service; do
      [[ -e $u ]] || continue
      mkdir -p "/etc/systemd/system/$(basename "$u").d"
      cat > "/etc/systemd/system/$(basename "$u").d/airgap.conf" <<EOF
[Service]
Environment=UV_OFFLINE=1
Environment=UV_NO_SYNC=1
Environment=UV_PROJECT_ENVIRONMENT=$venv
EOF
    done
    systemctl daemon-reload
  fi
}

step_system() {
  log "Configuring tcpdump capture permissions and groups"
  sys_configure_tcpdump
  sys_configure_libvirt "$CAPE_USER"
  sys_configure_firewall
  sys_configure_selinux
  sys_configure_apparmor
}

step_database() {
  log "Setting up PostgreSQL and MongoDB"
  db_postgresql_setup "$DB_USER" "$DB_PASSWORD" "$DB_NAME"
  db_mongodb_setup
}

step_configure() {
  log "Writing CAPE configuration"
  local c
  c=$(ensure_conf cuckoo)
  set_ini "$c" cuckoo machinery kvm
  set_ini "$c" resultserver ip "$HOST_IP"
  set_ini "$c" database connection "postgresql://$DB_USER:$DB_PASSWORD@localhost:5432/$DB_NAME"

  c=$(ensure_conf kvm)
  local names; names=$(vm_names | paste -sd, -)
  set_ini "$c" kvm machines "$names"
  set_ini "$c" kvm interface "$NET_BRIDGE"
  set_ini "$c" kvm dsn "qemu:///system"
  local n
  for n in $(vm_names); do
    vm_fields "$n"
    set_ini "$c" "$V_NAME" label "$V_NAME"
    set_ini "$c" "$V_NAME" platform "$V_PLATFORM"
    set_ini "$c" "$V_NAME" ip "$V_IP"
    set_ini "$c" "$V_NAME" snapshot "$VM_SNAPSHOT"
    set_ini "$c" "$V_NAME" arch "$V_ARCH"
    set_ini "$c" "$V_NAME" resultserver_ip "$HOST_IP"
    set_ini "$c" "$V_NAME" interface "$NET_BRIDGE"
    [[ -n $V_TAGS ]] && set_ini "$c" "$V_NAME" tags "$V_TAGS"
    log "  configured machine $V_NAME ($V_PLATFORM, $V_IP)"
  done

  c=$(ensure_conf routing)
  set_ini "$c" routing route "$NETSIM"
  set_ini "$c" routing internet none
  netsim_configure route "$NETSIM" host_ip "$HOST_IP" interface "$NET_BRIDGE" enabled "$ENABLE_NETSIM"

  chown -R "$CAPE_USER:$CAPE_USER" "$CAPE_DIR/conf"
  chmod 640 "$CAPE_DIR/conf/cuckoo.conf"
  warn "Review processing.conf / reporting.conf / integrations: disable modules that need internet (VirusTotal etc.)."
}

step_network() {
  log "Creating isolated network '$NET_NAME' ($HOST_IP/$NET_PREFIX on $NET_BRIDGE)"
  net_create "$NET_NAME" "$NET_BRIDGE" "$HOST_IP" "$NETMASK" "$NET_PREFIX"
  net_autostart "$NET_NAME"
  net_start "$NET_NAME"
}

step_netsim() {
  netsim_start
}

# -----------------------------------------------------------------------------
# Host phase (runs all sub-steps)
# -----------------------------------------------------------------------------
phase_host() {
  step_verify
  step_packages
  step_accounts
  step_overlay
  step_cape
  step_python
  step_system
  step_database
  step_configure
  step_network
  step_netsim
  intel_install_all || warn "Threat intelligence installation failed; continuing without intel"
  [[ $INSTALL_CAPE_THEME == yes ]] && install_theme || true
  install_tui || true
  log "Host setup complete. REBOOT, then run: $0 vm"
}

# -----------------------------------------------------------------------------
# VM phase
# -----------------------------------------------------------------------------
build_one_vm() {
  local name=$1
  vm_fields "$name"
  [[ -r $V_ISO ]] || die "ISO not readable for $V_NAME: $V_ISO"
  net_exists "$NET_NAME" || die "Network $NET_NAME missing - run 'host' first"

  if vm_exists "$V_NAME"; then
    [[ $VM_RECREATE == yes ]] || { warn "VM $V_NAME already exists - skipping (set VM_RECREATE=yes to replace)"; return; }
    warn "Removing existing VM $V_NAME"
    vm_stop "$V_NAME" true
    vm_delete "$V_NAME" true
  fi

  log "Building guest-tools CD for $V_NAME"
  mkdir -p "$VM_DISK_DIR"
  local tools_iso="$VM_DISK_DIR/${V_NAME}-guest-tools.iso"

  # Build settings for guest tools ISO
  local -A settings=(
    [VmIp]="$V_IP"
    [PrefixLength]="$NET_PREFIX"
    [Gateway]="$HOST_IP"
    [Dns]="$HOST_IP"
    [AgentPort]="$AGENT_PORT"
    [RPM_PACKAGES]="${GUEST_RPM_PACKAGES:-}"
  )

  hv_build_guest_tools_iso "$V_NAME" "$V_PLATFORM" "$tools_iso" \
    VmIp "${settings[VmIp]}" \
    PrefixLength "${settings[PrefixLength]}" \
    Gateway "${settings[Gateway]}" \
    Dns "${settings[Dns]}" \
    AgentPort "${settings[AgentPort]}" \
    RPM_PACKAGES "${settings[RPM_PACKAGES]}"

  # Determine network model
  local nic_model="virtio"
  [[ $V_PLATFORM == windows ]] && nic_model="e1000e"

  # Determine os_variant for this hypervisor
  local os_variant="$V_OSVARIANT"
  # Could map via matrix.yaml here if needed

  # Set VM spec environment variables for driver
  export VM_SPEC_PLATFORM="$V_PLATFORM"
  export VM_SPEC_ISO="$V_ISO"
  export VM_SPEC_RAM_MB="$V_RAM"
  export VM_SPEC_VCPUS="$V_VCPUS"
  export VM_SPEC_DISK_GB="$V_DISK"
  export VM_SPEC_OS_VARIANT="$os_variant"
  export VM_SPEC_ARCH="$V_ARCH"
  export VM_SPEC_GUEST_TOOLS_ISO="$tools_iso"
  export VM_SPEC_NETWORK_NAME="$NET_NAME"
  export VM_SPEC_NETWORK_MODEL="$nic_model"

  log "Creating VM $V_NAME ($V_PLATFORM, ${V_RAM}MB, ${V_VCPUS} vCPU, ${V_DISK}GB)"
  vm_create "$V_NAME"
}

phase_vm() {
  hv_check_requirements
  local target="${1:-}"
  for n in $(vm_names); do
    [[ -n $target && $target != "$n" ]] && continue
    build_one_vm "$n"
  done

  cat <<EOF

All requested VMs created. For EACH guest, connect over console
and finish preparation inside the guest:

  Windows:
    1. Install Windows, create a local admin account (no network is expected).
    2. Turn OFF Tamper Protection in Windows Security (cannot be scripted).
    3. From the CAPEGUEST CD, elevated PowerShell:
         powershell -ExecutionPolicy Bypass -File <CD>:\\prep-64bit.ps1 -AutoLogonPassword '<password>'
    4. Reboot, let it auto-logon, wait ~1 min.

  Ubuntu / Rocky / Debian / RHEL:
    1. Install the OS, create a user, ensure python3 and openssh are present.
       (RHEL-family: keep the DVD attached so guest prep can install extra packages.)
    2. Mount the CD and run prep as root:
         sudo mount /dev/disk/by-label/CAPEGUEST /mnt
         sudo bash /mnt/prep-generic.sh
    3. Reboot.

Then snapshot each one:
  sudo $0 snapshot <name>     # e.g. win10 / ubuntu / rocky
EOF
}

# -----------------------------------------------------------------------------
# Snapshot phase
# -----------------------------------------------------------------------------
phase_snapshot() {
  local target="${1:-}" n done_any=0
  for n in $(vm_names); do
    [[ -n $target && $target != "$n" ]] && continue
    vm_fields "$n"; done_any=1
    [[ $(vm_state "$V_NAME" 2>/dev/null) == running ]] || { warn "$V_NAME is not running - skipping"; continue; }
    log "Checking agent at http://$V_IP:$AGENT_PORT/ ($V_NAME)"
    local ok=0 i
    for i in $(seq 1 12); do
      curl -fsS --max-time 5 "http://$V_IP:$AGENT_PORT/" >/dev/null && { ok=1; break; }
      sleep 5
    done
    (( ok )) || { warn "Agent on $V_NAME not reachable - skipping snapshot (check IP, firewall, agent autostart)"; continue; }
    if vm_snapshot_exists "$V_NAME" "$VM_SNAPSHOT"; then
      warn "Replacing existing snapshot $VM_SNAPSHOT on $V_NAME"
      vm_snapshot_delete "$V_NAME" "$VM_SNAPSHOT"
    fi
    vm_snapshot_create "$V_NAME" "$VM_SNAPSHOT" "CAPE clean state $(date -u +%FT%TZ)"
    vm_stop "$V_NAME" true
    log "Snapshot '$VM_SNAPSHOT' created on $V_NAME; VM powered off."
  done
  (( done_any )) || die "No matching VM for '${target}'"
  [[ -z $target ]] && log "All snapshots done. Next: $0 start"
}

# -----------------------------------------------------------------------------
# Start phase
# -----------------------------------------------------------------------------
phase_start() {
  local s
  for s in postgresql mongod mongodb inetsim-cape fakenet-cape cape-rooter cape-processor cape cape-web; do
    svc_exists "$s" || continue
    svc_enable_now "$s" && log "started $s" || warn "failed to start $s (journalctl -u $s)"
  done
  log "Web UI: http://$(hostname -I | awk '{print $1}'):8000/"
}

# -----------------------------------------------------------------------------
# Status phase
# -----------------------------------------------------------------------------
phase_status() {
  local s n
  echo "Services:"
  for s in libvirtd postgresql mongod mongodb inetsim-cape fakenet-cape cape-rooter cape-processor cape cape-web; do
    svc_exists "$s" && printf '  %-16s %s\n' "$s" "$(systemctl is-active "$s" 2>/dev/null || echo inactive)"
  done
  echo "VMs:"
  vm_list | while read -r vm; do
    printf '  %-20s %s\n' "$vm" "$(vm_state "$vm")"
  done
  for n in $(vm_names); do
    echo "Snapshots ($n):"
    # Implementation depends on hypervisor
    case $HYPERVISOR in
      kvm) virsh snapshot-list "$n" 2>/dev/null || true ;;
      esxi) govc snapshot.ls -vm "$n" 2>/dev/null || true ;;
      virtualbox) VBoxManage snapshot "$n" list --machinereadable 2>/dev/null | grep SnapshotName || true ;;
    esac
  done
  echo "Networks:"
  case $HYPERVISOR in
    kvm) virsh net-list --all ;;
    esxi) govc network.ls ;;
    virtualbox) VBoxManage list hostonlyifs ;;
  esac
}

# -----------------------------------------------------------------------------
# TUI Installation
# -----------------------------------------------------------------------------
install_tui() {
  log "Installing CAPE TUI dashboard..."
  
  # Install python3 and pip if missing
  if ! command -v python3 >/dev/null; then
    pkg_install python3 python3-pip
  fi
  
  # Install textual
  pip3 install --no-index --find-links=/srv/capev2-bundle/wheels textual rich 2>/dev/null || \
    pip3 install textual rich
  
  # Copy TUI script
  local tui_src="/srv/capev2-bundle/tools/tui/cape-tui.py"
  local tui_dest="/usr/local/bin/cape-tui"
  
  if [[ -f "$tui_src" ]]; then
    cp "$tui_src" "$tui_dest"
    chmod +x "$tui_dest"
    log "TUI installed at $tui_dest"
  else
    warn "TUI source not found at $tui_src"
  fi
  
  # Create systemd service for auto-start (optional)
  cat > /etc/systemd/system/cape-tui.service <<'EOF'
[Unit]
Description=CAPEv2 TUI Dashboard
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/cape-tui
Restart=on-failure
User=cape
Environment=TERM=xterm-256color

[Install]
WantedBy=multi-user.target
EOF
  
  log "TUI systemd service created (run 'systemctl enable cape-tui' to auto-start)"
}

export -f install_tui
while getopts ":c:b:h" opt; do
  case $opt in
    c) CONFIG="$OPTARG";; b) OPT_BUNDLE="$OPTARG";; *) usage;;
  esac
done
shift $((OPTIND-1))
[[ $# -ge 1 ]] || usage
ACTION="$1"; shift
TARGET="${1:-}"

require_root
load_all_configs
case "$ACTION" in
  host)      require_bundle; phase_host ;;
  vm)        require_bundle; phase_vm "$TARGET" ;;
  snapshot)  phase_snapshot "$TARGET" ;;
  start)     phase_start ;;
  status)    phase_status ;;
  verify|packages|accounts|overlay|cape|python|system|database|configure|network|netsim)
             require_bundle; "step_$ACTION" ;;
  *) usage ;;
esac