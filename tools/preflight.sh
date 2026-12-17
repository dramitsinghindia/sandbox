#!/usr/bin/env bash
# =============================================================================
# preflight.sh - Environment Validation Tool
# Runs before installation to ensure the host is ready
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/core.sh"

log "Starting Pre-flight Validation"

# 1. CPU Virtualization Support
log "  Checking CPU Virtualization (VT-x/AMD-V)..."
if grep -qE 'vmx|svm' /proc/cpuinfo; then
  log "    OK: Hardware virtualization supported"
else
  die "    FAIL: Hardware virtualization not supported or not enabled in BIOS"
fi

# 2. Kernel Modules
log "  Checking Kernel Modules..."
for mod in kvm kvm_intel kvm_amd; do
  if lsmod | grep -q "$mod"; then
    log "    OK: $mod loaded"
  fi
done

# 3. Disk Space & IOPS
log "  Checking Storage..."
SPACE=$(df -BG /var/lib/libvirt/images --output=avail | tail -1 | tr -d 'G ')
if [[ $SPACE -lt 200 ]]; then
  warn "    LOW SPACE: Only ${SPACE}GB available in /var/lib/libvirt/images. Recommended: 500GB+"
else
  log "    OK: ${SPACE}GB available"
fi

# 4. RAM
log "  Checking Memory..."
TOTAL_RAM=$(free -g | awk '/^Mem:/{print $2}')
if [[ $TOTAL_RAM -lt 16 ]]; then
  warn "    LOW RAM: ${TOTAL_RAM}GB detected. Recommended: 32GB+ for multi-VM analysis"
else
  log "    OK: ${TOTAL_RAM}GB RAM detected"
fi

# 5. OS Version
log "  Checking OS Compatibility..."
detect_distro
log "    Detected: $DETECTED_PRETTY_NAME"

# 6. Dependency binaries
log "  Checking required tools..."
for tool in git curl python3 virt-install genisoimage sha256sum; do
  if command -v "$tool" >/dev/null; then
    log "    OK: $tool found"
  else
    warn "    MISSING: $tool (will be installed by packages step)"
  fi
done

log "Pre-flight validation complete."
