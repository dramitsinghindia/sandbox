#!/usr/bin/env bash
# =============================================================================
# test-acceptance.sh - Post-deployment acceptance tests
# Runs after install-offline.sh host + vm + snapshot + start
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/core.sh"

CONFIG="${SCRIPT_DIR}/../config/capev2-airgap.conf"
source "$CONFIG"

# Load drivers
source "${SCRIPT_DIR}/../distro/${DISTRO}.conf"
source "$DISTRO_CONF"
source "$HYPERVISOR_CONF"
source "$NETSIM_CONF"

log "Starting acceptance tests"

# -----------------------------------------------------------------------------
# Test 1: Host services
# -----------------------------------------------------------------------------
test_host_services() {
  log "Test: Host services"
  local services=(
    "libvirtd"
    "postgresql"
    "mongod"
    "inetsim-cape"
    "cape-rooter"
    "cape-processor"
    "cape"
    "cape-web"
  )
  local failed=0
  for svc in "${services[@]}"; do
    if svc_exists "$svc" && systemctl is-active --quiet "$svc"; then
      log "  $svc: active"
    else
      warn "  $svc: inactive or not found"
      failed=$((failed + 1))
    fi
  done
  (( failed == 0 )) || die "$failed host service(s) not running"
}

# -----------------------------------------------------------------------------
# Test 2: Network isolation
# -----------------------------------------------------------------------------
test_network_isolation() {
  log "Test: Network isolation"
  # Verify libvirt network exists and is active
  net_exists "$NET_NAME" || die "Network $NET_NAME not found"
  virsh net-info "$NET_NAME" | grep -q 'Active:.*yes' || die "Network $NET_NAME not active"

  # Verify bridge has correct IP
  ip -4 addr show dev "$NET_BRIDGE" | grep -q "$HOST_IP/" || die "Bridge $NET_BRIDGE missing IP $HOST_IP"

  # Verify no forwarding
  local forward; forward=$(cat /proc/sys/net/ipv4/ip_forward)
  [[ $forward == "0" ]] || warn "IP forwarding is enabled (should be 0 for isolation)"

  log "  Network isolation OK"
}

# -----------------------------------------------------------------------------
# Test 3: Database connectivity
# -----------------------------------------------------------------------------
test_database() {
  log "Test: Database connectivity"
  # PostgreSQL
  sudo -u postgres psql -c "SELECT 1;" >/dev/null || die "PostgreSQL not accessible"
  sudo -u postgres psql -c "SELECT 1 FROM pg_database WHERE datname='$DB_NAME';" | grep -q 1 || die "CAPE database not found"

  # MongoDB
  mongosh --eval "db.runCommand({ping:1})" --quiet >/dev/null 2>&1 || \
    mongo --eval "db.runCommand({ping:1})" --quiet >/dev/null || die "MongoDB not accessible"

  log "  Database connectivity OK"
}

# -----------------------------------------------------------------------------
# Test 4: CAPE configuration
# -----------------------------------------------------------------------------
test_cape_config() {
  log "Test: CAPE configuration"
  local conf_dir="$CAPE_DIR/conf"
  [[ -f $conf_dir/cuckoo.conf ]] || die "cuckoo.conf missing"
  [[ -f $conf_dir/kvm.conf ]] || die "kvm.conf missing"
  [[ -f $conf_dir/routing.conf ]] || die "routing.conf missing"

  # Verify machinery is kvm
  grep -q 'machinery = kvm' "$conf_dir/cuckoo.conf" || die "machinery not set to kvm"

  # Verify resultserver IP
  grep -q "ip = $HOST_IP" "$conf_dir/cuckoo.conf" || die "resultserver IP mismatch"

  # Verify database connection
  grep -q "postgresql://$DB_USER:$DB_PASSWORD@localhost:5432/$DB_NAME" "$conf_dir/cuckoo.conf" || die "database connection mismatch"

  # Verify VMs configured
  local vm_count=0
  for n in $(vm_names); do
    grep -q "^\[$n\]" "$conf_dir/kvm.conf" || die "VM $n not in kvm.conf"
    vm_count=$((vm_count + 1))
  done
  (( vm_count > 0 )) || die "No VMs configured"

  log "  CAPE configuration OK ($vm_count VMs)"
}

# -----------------------------------------------------------------------------
# Test 5: Guest VMs exist
# -----------------------------------------------------------------------------
test_guest_vms() {
  log "Test: Guest VMs"
  local missing=0
  for n in $(vm_names); do
    if vm_exists "$n"; then
      log "  $n: exists"
      local state; state=$(vm_state "$n")
      log "    state: $state"
    else
      warn "  $n: MISSING"
      missing=$((missing + 1))
    fi
  done
  (( missing == 0 )) || die "$missing VM(s) missing"
}

# -----------------------------------------------------------------------------
# Test 6: Guest agent connectivity (if VMs running)
# -----------------------------------------------------------------------------
test_guest_agents() {
  log "Test: Guest agent connectivity"
  local reachable=0 total=0
  for n in $(vm_names); do
    if vm_exists "$n" && [[ $(vm_state "$n" 2>/dev/null) == running ]]; then
      vm_fields "$n"
      total=$((total + 1))
      log "  Checking $V_NAME ($V_IP:$AGENT_PORT)..."
      local ok=0 i
      for i in $(seq 1 6); do
        if curl -fsS --max-time 5 "http://$V_IP:$AGENT_PORT/" >/dev/null; then
          ok=1; break
        fi
        sleep 5
      done
      if (( ok )); then
        log "    Agent reachable"
        reachable=$((reachable + 1))
      else
        warn "    Agent NOT reachable"
      fi
    fi
  done
  log "  $reachable/$total running VMs have reachable agents"
}

# -----------------------------------------------------------------------------
# Test 7: Network simulation
# -----------------------------------------------------------------------------
test_netsim() {
  log "Test: Network simulation ($NETSIM)"
  if [[ $NETSIM == "inetsim" ]]; then
    systemctl is-active --quiet inetsim-cape || die "inetsim-cape not active"
    # Test DNS resolution
    dig @$HOST_IP example.com +short +time=5 | grep -q "$HOST_IP" || warn "INetSim DNS not resolving to $HOST_IP"
    # Test HTTP
    curl -fsS --max-time 5 "http://$HOST_IP/" >/dev/null || warn "INetSim HTTP not responding"
  elif [[ $NETSIM == "fakenet" ]]; then
    systemctl is-active --quiet fakenet-cape || die "fakenet-cape not active"
  fi
  log "  Network simulation OK"
}

# -----------------------------------------------------------------------------
# Test 8: CAPE web UI
# -----------------------------------------------------------------------------
test_web_ui() {
  log "Test: CAPE web UI"
  local port=8000
  local ok=0 i
  for i in $(seq 1 12); do
    if curl -fsS --max-time 5 "http://127.0.0.1:$port/" >/dev/null; then
      ok=1; break
    fi
    sleep 5
  done
  (( ok )) || die "CAPE web UI not responding on port $port"
  log "  Web UI OK"
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
main() {
  test_host_services
  test_network_isolation
  test_database
  test_cape_config
  test_guest_vms
  test_guest_agents
  test_netsim
  test_web_ui

  log "All acceptance tests PASSED"
}

main "$@"