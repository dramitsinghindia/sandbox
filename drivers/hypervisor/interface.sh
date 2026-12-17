#!/usr/bin/env bash
# =============================================================================
# hypervisor driver interface - REQUIRED FUNCTIONS
# Each hypervisor driver (kvm.sh, esxi.sh, virtualbox.sh) MUST implement these.
# =============================================================================

# -----------------------------------------------------------------------------
# Capabilities / Detection
# -----------------------------------------------------------------------------
# hv_detect() -> 0/1                    # return 0 if this hypervisor is available
# hv_name() -> "kvm"|"esxi"|"virtualbox"
# hv_check_requirements() -> 0/1        # verify nested VT-x/AMD-V, tools installed

# -----------------------------------------------------------------------------
# VM Lifecycle
# -----------------------------------------------------------------------------
# vm_exists(name) -> 0/1
# vm_create(name, spec)                 # spec: associative array with keys:
#   platform: windows|linux
#   iso: path
#   ram_mb: int
#   vcpus: int
#   disk_gb: int
#   os_variant: string (libvirt osinfo name)
#   arch: x64|arm64
#   guest_tools_iso: path
#   extra_disks: array of {path, bus, device}  # e.g., virtio ISO for Windows
#   network: {name, model}                # network name + NIC model
#   graphics: {type, listen}              # vnc, spice, etc.
# vm_start(name)
# vm_stop(name, force=false)
# vm_delete(name, remove_storage=true)
# vm_snapshot_create(name, snapshot_name, description)
# vm_snapshot_delete(name, snapshot_name)
# vm_snapshot_exists(name, snapshot_name) -> 0/1
# vm_get_vnc_display(name) -> "host:port" or ":N"
# vm_get_ip(name) -> IP (if guest agent reports)
# vm_list() -> list of VM names
# vm_state(name) -> running|shutoff|paused|...

# -----------------------------------------------------------------------------
# Network
# -----------------------------------------------------------------------------
# net_create(name, bridge, ip, netmask, prefix)
# net_start(name)
# net_autostart(name)
# net_exists(name) -> 0/1
# net_delete(name)

# -----------------------------------------------------------------------------
# Guest Tools ISO
# -----------------------------------------------------------------------------
# hv_build_guest_tools_iso(vm_name, platform, settings, output_path)
#   platform: windows|linux
#   settings: associative array (VmIp, PrefixLength, Gateway, Dns, AgentPort, RPM_PACKAGES)
#   output_path: path to write .iso

# -----------------------------------------------------------------------------
# Console Access
# -----------------------------------------------------------------------------
# hv_get_console_info(name) -> JSON with {type, host, port, password?, tls?}