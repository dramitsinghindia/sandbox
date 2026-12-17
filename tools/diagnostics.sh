#!/usr/bin/env bash
# =============================================================================
# diagnostics.sh - Enterprise Diagnostic Collector
# Collects system logs, service states, and configs for troubleshooting
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/core.sh"

load_main_config "$(dirname "${BASH_SOURCE[0]}")/../config/capev2-airgap.conf"

OUT_DIR="/tmp/cape-diag-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT_DIR"

log "Collecting diagnostics to $OUT_DIR"

# 1. System Info
log "  Collecting system info"
{
  uname -a
  lsb_release -a 2>/dev/null || cat /etc/os-release
  uptime
  free -h
  df -h
} > "$OUT_DIR/system_info.txt"

# 2. Service States
log "  Collecting service states"
systemctl list-units --type=service --all > "$OUT_DIR/services.txt"

# 3. Journal Logs (Last 1000 lines for each CAPE service)
log "  Collecting CAPE logs"
mkdir -p "$OUT_DIR/logs"
for svc in libvirtd postgresql mongod inetsim-cape fakenet-cape cape-rooter cape-processor cape cape-web; do
  if unit_exists "$svc"; then
    journalctl -u "$svc" -n 1000 > "$OUT_DIR/logs/$svc.log"
  fi
done

# 4. Network Configuration
log "  Collecting network config"
{
  ip addr
  ip route
  iptables-save
  nft list ruleset 2>/dev/null
  virsh net-list --all
  virsh net-dumpxml "$NET_NAME" 2>/dev/null || true
} > "$OUT_DIR/network.txt"

# 5. CAPE Configuration (Redacting Passwords)
log "  Collecting CAPE configs (redacted)"
mkdir -p "$OUT_DIR/config"
cp -r "$CAPE_DIR/conf" "$OUT_DIR/config/"
find "$OUT_DIR/config" -type f -name "*.conf" -exec sed -i 's/password = .*/password = REDACTED/' {} +

# 6. VM Information
log "  Collecting VM information"
{
  virsh list --all
  for vm in $(virsh list --all --name); do
    echo "--- VM: $vm ---"
    virsh dominfo "$vm"
    virsh dumpxml "$vm"
  done
} > "$OUT_DIR/vms.txt"

# Archive
TARBALL="/tmp/$(basename "$OUT_DIR").tar.gz"
tar -czf "$TARBALL" -C "/tmp" "$(basename "$OUT_DIR")"
rm -rf "$OUT_DIR"

log "Diagnostics complete: $TARBALL"
log "Please transfer this file for analysis."
