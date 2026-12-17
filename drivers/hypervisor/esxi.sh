#!/usr/bin/env bash
# =============================================================================
# esxi.sh - VMware ESXi hypervisor driver
# Uses govc (Go CLI for vSphere) and vim-cmd (on ESXi host)
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Configuration (set via environment or config)
# -----------------------------------------------------------------------------
: "${GOVC_URL:=}"          # e.g., https://user:pass@esxi-host/sdk
: "${GOVC_DATACENTER:=}"   # Datacenter name
: "${GOVC_DATASTORE:=}"    # Datastore for VMs
: "${GOVC_NETWORK:=}"      # Port group for VM network
: "${GOVC_RESOURCE_POOL:=}" # Resource pool (optional)
: "${ESXI_HOST:=}"         # ESXi host for vim-cmd (ssh access)
: "${ESXI_USER:=root}"

# -----------------------------------------------------------------------------
# Capabilities / Detection
# -----------------------------------------------------------------------------
hv_detect() {
  command -v govc >/dev/null && [[ -n $GOVC_URL ]]
}

hv_name() { echo "esxi"; }

hv_check_requirements() {
  hv_detect || die "govc not installed or GOVC_URL not set. Install govc: https://github.com/vmware/govmomi/releases"
  govc about 2>/dev/null | grep -q "VMware" || die "Cannot connect to vCenter/ESXi at $GOVC_URL"
  command -v genisoimage >/dev/null || die "genisoimage not found"
}

# -----------------------------------------------------------------------------
# VM Lifecycle (using govc)
# -----------------------------------------------------------------------------
vm_exists() {
  govc vm.info "$1" >/dev/null 2>&1
}

vm_create() {
  local name=$1
  local platform="${VM_SPEC_PLATFORM}"
  local iso="${VM_SPEC_ISO}"
  local ram="${VM_SPEC_RAM_MB}"
  local vcpus="${VM_SPEC_VCPUS}"
  local disk_gb="${VM_SPEC_DISK_GB}"
  local os_variant="${VM_SPEC_OS_VARIANT}"
  local guest_tools_iso="${VM_SPEC_GUEST_TOOLS_ISO}"
  local network_name="${VM_SPEC_NETWORK_NAME}"
  local firmware="${VM_SPEC_FIRMWARE:-bios}"  # bios or efi

  [[ -r $iso ]] || die "ISO not readable for $name: $iso"

  if vm_exists "$name"; then
    [[ ${VM_RECREATE:-no} == yes ]] || { warn "VM $name already exists - skipping"; return; }
    warn "Removing existing VM $name"
    vm_delete "$name" true
  fi

  log "Creating VM $name ($platform, ${ram}MB, ${vcpus} vCPU, ${disk_gb}GB) on ESXi"

  # Convert OS variant to ESXi guest ID
  local guest_id
  case $os_variant in
    win10|win11|windows*) guest_id="windows9_64Guest" ;;
    ubuntu*|debian*)      guest_id="ubuntu64Guest" ;;
    rhel*|centos*|rocky*|alma*) guest_id="rhel8_64Guest" ;;
    *)                    guest_id="other_64Guest" ;;
  esac

  # Create VM
  govc vm.create \
    -name "$name" \
    -guest "$guest_id" \
    -m "$ram" \
    -c "$vcpus" \
    -disk "${disk_gb}GB" \
    -disk.controller pvscsi \
    -net.adapter vmxnet3 \
    -net.address auto \
    -net "$network_name" \
    -firmware "$firmware" \
    -on=false

  # Add CDROMs (ISO + guest tools)
  govc device.cdrom.insert -vm "$name" -device cdrom-3000 "$iso"
  govc device.cdrom.insert -vm "$name" -device cdrom-3001 "$guest_tools_iso"

  # Add virtio ISO for Windows if specified
  if [[ $platform == windows && -n ${VIRTIO_ISO:-} ]]; then
    govc device.cdrom.insert -vm "$name" -device cdrom-3002 "$VIRTIO_ISO"
  fi

  # Enable VNC (requires ESXi 6.7+ with VNC enabled in firewall)
  govc vm.change -vm "$name" -e "RemoteDisplay.vnc.enabled=TRUE" \
    -e "RemoteDisplay.vnc.port=5900" \
    -e "RemoteDisplay.vnc.password=capev2"

  vm_start "$name"
  log "  $name created. VNC: $(vm_get_vnc_display "$name")"
}

vm_start() { govc vm.power -on "$1"; }
vm_stop() { local force=$2; [[ $force == true ]] && govc vm.power -off "$1" || govc vm.power -suspend "$1"; }
vm_delete() {
  local name=$1 remove_storage=${2:-true}
  vm_stop "$name" true
  if [[ $remove_storage == true ]]; then
    govc vm.destroy "$name"
  else
    govc vm.unregister "$name"
  fi
}

# Snapshots on ESXi
vm_snapshot_create() {
  local name=$1 snapshot_name=$2 description=$3
  govc snapshot.create -vm "$name" -name "$snapshot_name" -description "$description" -memory=false -quiesce=true
}

vm_snapshot_delete() { govc snapshot.remove -vm "$1" -name "$2"; }
vm_snapshot_exists() { govc snapshot.info -vm "$1" "$2" >/dev/null 2>&1; }

vm_get_vnc_display() {
  # Returns host:port for VNC (port is configured per-VM above)
  local host; host=$(echo "$GOVC_URL" | sed -E 's|.*@([^:/]+).*|\1|')
  echo "$host:5900"
}

vm_get_ip() {
  govc vm.ip "$1" 2>/dev/null | head -1
}

vm_list() { govc vm.info -json | jq -r '.virtualMachines[].name'; }
vm_state() {
  local power; power=$(govc vm.info -json "$1" | jq -r '.virtualMachines[0].runtime.powerState')
  echo "${power,,}"
}

# -----------------------------------------------------------------------------
# Network (port groups on vSwitch)
# -----------------------------------------------------------------------------
net_create() {
  local name=$1 bridge=$2 ip=$3 netmask=$4 prefix=$5
  # On ESXi, networks are port groups. We assume the port group exists.
  # This is a no-op if using existing port group.
  govc network.info "$name" >/dev/null 2>&1 || warn "Port group '$name' not found - must exist on ESXi"
}

net_start() { true; }
net_autostart() { true; }
net_exists() { govc network.info "$1" >/dev/null 2>&1; }
net_delete() { warn "net_delete not implemented for ESXi (port groups managed externally)"; }

# -----------------------------------------------------------------------------
# Guest Tools ISO
# -----------------------------------------------------------------------------
hv_build_guest_tools_iso() {
  # Same as KVM - generate ISO locally, then upload to datastore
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

  # Upload to datastore if output_path is a datastore path
  if [[ $output_path == \[*\]* ]]; then
    govc datastore.upload "$output_path" "$output_path"
  fi
}

# -----------------------------------------------------------------------------
# Console Access
# -----------------------------------------------------------------------------
hv_get_console_info() {
  local name=$1 host
  host=$(echo "$GOVC_URL" | sed -E 's|.*@([^:/]+).*|\1|')
  python3 -c "
import json
print(json.dumps({'type': 'vnc', 'host': '$host', 'port': 5900, 'password': 'capev2'}))
"
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f hv_detect hv_name hv_check_requirements
export -f vm_exists vm_create vm_start vm_stop vm_delete vm_snapshot_create vm_snapshot_delete vm_snapshot_exists vm_get_vnc_display vm_get_ip vm_list vm_state
export -f net_create net_start net_autostart net_exists net_delete
export -f hv_build_guest_tools_iso hv_get_console_info