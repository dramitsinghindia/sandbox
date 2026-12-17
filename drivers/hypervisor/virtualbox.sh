#!/usr/bin/env bash
# =============================================================================
# virtualbox.sh - VirtualBox hypervisor driver
# Uses VBoxManage CLI
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Capabilities / Detection
# -----------------------------------------------------------------------------
hv_detect() { command -v VBoxManage >/dev/null; }
hv_name() { echo "virtualbox"; }
hv_check_requirements() {
  hv_detect || die "VBoxManage not found. Install VirtualBox."
  VBoxManage list vms >/dev/null || die "Cannot access VirtualBox (vboxdrv module loaded?)"
}

# -----------------------------------------------------------------------------
# VM Lifecycle
# -----------------------------------------------------------------------------
vm_exists() { VBoxManage showvminfo "$1" >/dev/null 2>&1; }

vm_create() {
  local name=$1
  local platform="${VM_SPEC_PLATFORM}"
  local iso="${VM_SPEC_ISO}"
  local ram="${VM_SPEC_RAM_MB}"
  local vcpus="${VM_SPEC_VCPUS}"
  local disk_gb="${VM_SPEC_DISK_GB}"
  local os_variant="${VM_SPEC_OS_VARIANT}"
  local arch="${VM_SPEC_ARCH}"
  local guest_tools_iso="${VM_SPEC_GUEST_TOOLS_ISO}"
  local network_name="${VM_SPEC_NETWORK_NAME}"
  local vm_dir="${VM_DISK_DIR:-$HOME/VirtualBox VMs}"

  [[ -r $iso ]] || die "ISO not readable for $name: $iso"

  if vm_exists "$name"; then
    [[ ${VM_RECREATE:-no} == yes ]] || { warn "VM $name already exists - skipping"; return; }
    warn "Removing existing VM $name"
    vm_delete "$name" true
  fi

  log "Creating VM $name ($platform, ${ram}MB, ${vcpus} vCPU, ${disk_gb}GB) on VirtualBox"

  # Map os_variant to VirtualBox OS type
  local ostype
  case $os_variant in
    win10) ostype="Windows10_64" ;;
    win11) ostype="Windows11_64" ;;
    ubuntu*) ostype="Ubuntu_64" ;;
    debian*) ostype="Debian_64" ;;
    rhel*|centos*|rocky*|alma*) ostype="RedHat_64" ;;
    *) ostype="Other_64" ;;
  esac

  # Create VM
  VBoxManage createvm --name "$name" --ostype "$ostype" --register --basefolder "$vm_dir"
  VBoxManage modifyvm "$name" --memory "$ram" --cpus "$vcpus" --vram 32 --graphicscontroller vmsvga
  VBoxManage modifyvm "$name" --boot1 dvd --boot2 disk --boot3 none --boot4 none

  # Storage controller
  VBoxManage storagectl "$name" --name "SATA" --add sata --controller IntelAHCI --portcount 4 --bootable on
  VBoxManage storagectl "$name" --name "IDE" --add ide --controller PIIX4 --portcount 2

  # Create and attach disk
  local disk_path="$vm_dir/$name/$name.vdi"
  mkdir -p "$(dirname "$disk_path")"
  VBoxManage createmedium disk --filename "$disk_path" --size "$((disk_gb * 1024))" --format VDI
  VBoxManage storageattach "$name" --storagectl "SATA" --port 0 --device 0 --type hdd --medium "$disk_path"

  # Attach ISOs
  VBoxManage storageattach "$name" --storagectl "IDE" --port 0 --device 0 --type dvddrive --medium "$iso"
  VBoxManage storageattach "$name" --storagectl "IDE" --port 1 --device 0 --type dvddrive --medium "$guest_tools_iso"

  # VirtIO ISO for Windows
  if [[ $platform == windows && -n ${VIRTIO_ISO:-} ]]; then
    VBoxManage storageattach "$name" --storagectl "SATA" --port 1 --device 0 --type dvddrive --medium "$VIRTIO_ISO"
  fi

  # Network (host-only adapter for isolated network)
  local hostonly_if; hostonly_if=$(VBoxManage list hostonlyifs | awk -v n="$network_name" '$1=="Name:" && $2==n {print $2; exit}')
  [[ -n $hostonly_if ]] || die "Host-only network '$network_name' not found. Create with: VBoxManage hostonlyif create"
  VBoxManage modifyvm "$name" --nic1 hostonly --hostonlyadapter1 "$hostonly_if" --nictype1 virtio

  # VNC (VRDE)
  VBoxManage modifyvm "$name" --vrde on --vrdeport 5900 --vrdeaddress 127.0.0.1 --vrdeauthtype null

  vm_start "$name"
  log "  $name created. VRDE/VNC: localhost:5900"
}

vm_start() { VBoxManage startvm "$1" --type headless; }
vm_stop() { local force=$2; [[ $force == true ]] && VBoxManage controlvm "$1" poweroff || VBoxManage controlvm "$1" acpipowerbutton; }
vm_delete() {
  local name=$1 remove_storage=${2:-true}
  vm_stop "$name" true
  sleep 2
  if [[ $remove_storage == true ]]; then
    VBoxManage unregistervm "$name" --delete
  else
    VBoxManage unregistervm "$name"
  fi
}

vm_snapshot_create() {
  local name=$1 snapshot_name=$2 description=$3
  VBoxManage snapshot "$name" take "$snapshot_name" --description "$description"
}

vm_snapshot_delete() { VBoxManage snapshot "$1" delete "$2"; }
vm_snapshot_exists() { VBoxManage snapshot "$1" list --machinereadable | grep -q "SnapshotName=\"$2\""; }

vm_get_vnc_display() { echo "127.0.0.1:5900"; }  # VRDE port
vm_get_ip() { warn "vm_get_ip not implemented for VirtualBox"; return 1; }
vm_list() { VBoxManage list vms | awk -F'"' '{print $2}'; }
vm_state() {
  VBoxManage showvminfo "$1" --machinereadable | awk -F= '$1=="VMState" {gsub(/"/,"",$2); print $2}'
}

# -----------------------------------------------------------------------------
# Network
# -----------------------------------------------------------------------------
net_create() {
  local name=$1 bridge=$2 ip=$3 netmask=$4 prefix=$5
  # Create host-only network if not exists
  VBoxManage list hostonlyifs | grep -q "Name:.*$name" || {
    VBoxManage hostonlyif create
    local iface; iface=$(VBoxManage list hostonlyifs | awk '/^Name:/ {print $2}' | tail -1)
    VBoxManage hostonlyif ipconfig "$iface" --ip "$ip" --netmask "$netmask"
    # Rename to our name (VirtualBox doesn't allow custom names easily)
    warn "Created host-only interface $iface. Rename manually if needed."
  }
}

net_start() { true; }
net_autostart() { true; }
net_exists() { VBoxManage list hostonlyifs | grep -q "Name:.*$1"; }
net_delete() { warn "net_delete not fully implemented for VirtualBox"; }

# -----------------------------------------------------------------------------
# Guest Tools ISO
# -----------------------------------------------------------------------------
hv_build_guest_tools_iso() {
  local vm_name=$1 platform=$2 output_path=$3
  shift 3
  local -A settings=()
  while [[ $# -gt 0 ]]; do
    settings[$1]=$2
    shift 2
  done

  local tmp; tmp=$(mktemp -d)
  local bundle_dir="${BUNDLE_DIR:-/srv/capev2-bundle}"

  if [[ $platform == windows ]]; then
    cp -r "$bundle_dir"/guest/windows/. "$tmp/"
    cat > "$tmp/guest-settings.json" <<EOF
{ "VmIp": "${settings[VmIp]}", "PrefixLength": ${settings[PrefixLength]}, "Gateway": "${settings[Gateway]}", "Dns": "${settings[Dns]}", "AgentPort": ${settings[AgentPort]} }
EOF
  else
    cp -r "$bundle_dir"/guest/linux/. "$tmp/"
    cat > "$tmp/guest-settings.env" <<EOF
VM_IP="${settings[VmIp]}"
PREFIX="${settings[PrefixLength]}"
GATEWAY="${settings[Gateway]}"
DNS="${settings[Dns]}"
AGENT_PORT="${settings[AgentPort]}"
RPM_PACKAGES="${settings[RPM_PACKAGES]:-}"
EOF
  fi

  genisoimage -quiet -J -R -V CAPEGUEST -o "$output_path" "$tmp"
  rm -rf "$tmp"
}

# -----------------------------------------------------------------------------
# Console Access
# -----------------------------------------------------------------------------
hv_get_console_info() {
  python3 -c 'import json; print(json.dumps({"type": "vrde", "host": "127.0.0.1", "port": 5900}))'
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f hv_detect hv_name hv_check_requirements
export -f vm_exists vm_create vm_start vm_stop vm_delete vm_snapshot_create vm_snapshot_delete vm_snapshot_exists vm_get_vnc_display vm_get_ip vm_list vm_state
export -f net_create net_start net_autostart net_exists net_delete
export -f hv_build_guest_tools_iso hv_get_console_info