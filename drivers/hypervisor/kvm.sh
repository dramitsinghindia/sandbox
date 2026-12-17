#!/usr/bin/env bash
# =============================================================================
# kvm.sh - KVM/QEMU libvirt hypervisor driver
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Capabilities / Detection
# -----------------------------------------------------------------------------
hv_detect() {
  command -v virsh >/dev/null && command -v virt-install >/dev/null
}

hv_name() { echo "kvm"; }

hv_check_requirements() {
  # Check nested virtualization
  if [[ -f /sys/module/kvm_intel/parameters/nested ]]; then
    grep -q "^Y$" /sys/module/kvm_intel/parameters/nested || warn "Intel nested VT-x not enabled"
  elif [[ -f /sys/module/kvm_amd/parameters/nested ]]; then
    grep -q "^1$" /sys/module/kvm_amd/parameters/nested || warn "AMD nested virtualization not enabled"
  else
    warn "Could not verify nested virtualization (not running on bare metal?)"
  fi
  command -v genisoimage >/dev/null || die "genisoimage not found (install cdrkit/genisoimage)"
}

# -----------------------------------------------------------------------------
# VM Lifecycle
# -----------------------------------------------------------------------------
vm_exists() { virsh dominfo "$1" &>/dev/null; }

vm_create() {
  local name=$1
  # Parse spec from environment variables (passed by caller)
  local platform="${VM_SPEC_PLATFORM}"
  local iso="${VM_SPEC_ISO}"
  local ram="${VM_SPEC_RAM_MB}"
  local vcpus="${VM_SPEC_VCPUS}"
  local disk_gb="${VM_SPEC_DISK_GB}"
  local os_variant="${VM_SPEC_OS_VARIANT}"
  local arch="${VM_SPEC_ARCH}"
  local guest_tools_iso="${VM_SPEC_GUEST_TOOLS_ISO}"
  local network_name="${VM_SPEC_NETWORK_NAME}"
  local network_model="${VM_SPEC_NETWORK_MODEL}"
  local disk_dir="${VM_DISK_DIR:-/var/lib/libvirt/images}"

  [[ -r $iso ]] || die "ISO not readable for $name: $iso"

  # Handle existing VM
  if vm_exists "$name"; then
    [[ ${VM_RECREATE:-no} == yes ]] || { warn "VM $name already exists - skipping (set VM_RECREATE=yes to replace)"; return; }
    warn "Removing existing VM $name"
    vm_stop "$name" true
    virsh undefine "$name" --snapshots-metadata --remove-all-storage 2>/dev/null || virsh undefine "$name"
  fi

  log "Creating VM $name ($platform, ${ram}MB, ${vcpus} vCPU, ${disk_gb}GB)"

  # Create disk
  local disk="$disk_dir/${name}.qcow2"
  qemu-img create -f qcow2 "$disk" "${disk_gb}G" >/dev/null

  # Build virt-install command
  local nic_model="$network_model"
  local extra_disks=()
  local qemu_args=()

  # Anti-VM Hardening: Mask virtualization signatures
  qemu_args+=(
    "--sysinfo" "type=smbios,system.manufacturer=Dell_Inc.,system.product=OptiPlex_7090,system.version=1.0.0"
    "--qemu-commandline=-cpu host,kvm=off,hv_vendor_id=genuineintel"
  )

  if [[ $platform == windows ]]; then
    [[ -n ${VIRTIO_ISO:-} ]] && extra_disks+=(--disk "path=$VIRTIO_ISO,device=cdrom,bus=sata")
  else
    nic_model="virtio"
  fi

  virt-install \
    --name "$name" --memory "$ram" --vcpus "$vcpus" \
    "${qemu_args[@]}" \
    --os-variant "$os_variant" \
    --disk "path=$disk,format=qcow2,bus=sata" \
    --cdrom "$iso" \
    --disk "path=$guest_tools_iso,device=cdrom,bus=sata" "${extra_disks[@]}" \
    --network "network=$network_name,model=$nic_model" \
    --graphics vnc,listen=127.0.0.1 \
    --noautoconsole

  log "  $name started. VNC: $(vm_get_vnc_display "$name" 2>/dev/null || echo unknown) (localhost only)"
}

vm_start() { virsh start "$1"; }
vm_stop() { local force=$2; [[ $force == true ]] && virsh destroy "$1" || virsh shutdown "$1"; }
vm_delete() {
  local name=$1 remove_storage=${2:-true}
  vm_stop "$name" true
  if [[ $remove_storage == true ]]; then
    virsh undefine "$name" --snapshots-metadata --remove-all-storage 2>/dev/null
  else
    virsh undefine "$name" 2>/dev/null
  fi
}

vm_snapshot_create() {
  local name=$1 snapshot_name=$2 description=$3
  if vm_snapshot_exists "$name" "$snapshot_name"; then
    warn "Replacing existing snapshot $snapshot_name on $name"
    vm_snapshot_delete "$name" "$snapshot_name"
  fi
  virsh snapshot-create-as --domain "$name" --name "$snapshot_name" \
    --description "$description" --atomic
}

vm_snapshot_delete() { virsh snapshot-delete "$1" "$2"; }
vm_snapshot_exists() { virsh snapshot-info "$1" "$2" &>/dev/null; }

vm_get_vnc_display() { virsh vncdisplay "$1" 2>/dev/null | sed 's/^ *//'; }

vm_get_ip() {
  # Try to get IP from libvirt DHCP leases or guest agent
  virsh domifaddr "$1" 2>/dev/null | awk '/ipv4/ {print $4}' | cut -d/ -f1 | head -1
}

vm_list() { virsh list --all --name; }

vm_state() { virsh domstate "$1" 2>/dev/null; }

# -----------------------------------------------------------------------------
# Network
# -----------------------------------------------------------------------------
net_create() {
  local name=$1 bridge=$2 ip=$3 netmask=$4 prefix=$5
  if ! net_exists "$name"; then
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
net_exists() { virsh net-info "$1" &>/dev/null; }
net_delete() { virsh net-destroy "$1" 2>/dev/null; virsh net-undefine "$1" 2>/dev/null; }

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
  local name=$1 display
  display=$(vm_get_vnc_display "$name")
  python3 -c "
import json
d = '$display'
if d.startswith(':'):
    port = 5900 + int(d[1:])
else:
    port = int(d.split(':')[-1])
print(json.dumps({'type': 'vnc', 'host': '127.0.0.1', 'port': port}))
"
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f hv_detect hv_name hv_check_requirements
export -f vm_exists vm_create vm_start vm_stop vm_delete vm_snapshot_create vm_snapshot_delete vm_snapshot_exists vm_get_vnc_display vm_get_ip vm_list vm_state
export -f net_create net_start net_autostart net_exists net_delete
export -f hv_build_guest_tools_iso hv_get_console_info