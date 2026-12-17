#!/usr/bin/env bash
# =============================================================================
# inetsim.sh - INetSim network simulation driver
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Configuration
# -----------------------------------------------------------------------------
NETSIM_ROUTE="${NETSIM_ROUTE:-inetsim}"
NETSIM_HOST_IP="${HOST_IP:-192.168.30.1}"
NETSIM_INTERFACE="${NET_BRIDGE:-virbr1}"
NETSIM_ENABLED="${ENABLE_INETSIM:-yes}"

# -----------------------------------------------------------------------------
# Interface
# -----------------------------------------------------------------------------
netsim_configure() {
  local -A config=()
  while [[ $# -gt 0 ]]; do
    config[$1]=$2
    shift 2
  done

  NETSIM_ROUTE="${config[route]:-$NETSIM_ROUTE}"
  NETSIM_HOST_IP="${config[host_ip]:-$NETSIM_HOST_IP}"
  NETSIM_INTERFACE="${config[interface]:-$NETSIM_INTERFACE}"
  NETSIM_ENABLED="${config[enabled]:-$NETSIM_ENABLED}"

  [[ $NETSIM_ENABLED == yes ]] || { log "INetSim disabled in config"; return; }
  command -v inetsim >/dev/null || { warn "inetsim not installed - skipping"; return; }

  log "Configuring INetSim on $NETSIM_HOST_IP"
  local f=/etc/inetsim/inetsim.conf k
  for k in service_bind_address dns_default_ip; do
    if grep -qE "^#?\s*$k\s" "$f"; then
      sed -i -E "0,/^#?\s*$k\s.*/s//$k $NETSIM_HOST_IP/" "$f"
    else
      echo "$k $NETSIM_HOST_IP" >> "$f"
    fi
  done

  # Disable default inetsim service (we use our own unit)
  systemctl disable --now inetsim 2>/dev/null || true

  cat > /etc/systemd/system/inetsim-cape.service <<EOF
[Unit]
Description=INetSim fake internet for CAPE (bound to $NETSIM_HOST_IP)
After=network-online.target libvirtd.service
Wants=network-online.target

[Service]
ExecStartPre=/bin/sh -c 'for i in \$\$(seq 1 30); do ip -4 addr show dev $NETSIM_INTERFACE | grep -q "$NETSIM_HOST_IP/" && exit 0; sleep 2; done; exit 1'
ExecStart=$(command -v inetsim)
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
}

netsim_start() {
  [[ $NETSIM_ENABLED == yes ]] || return 0
  command -v inetsim >/dev/null || return 0
  systemctl enable --now inetsim-cape || warn "inetsim-cape failed to start - check: journalctl -u inetsim-cape"
}

netsim_stop() {
  systemctl disable --now inetsim-cape 2>/dev/null || true
}

netsim_status() {
  [[ $NETSIM_ENABLED == yes ]] || return 1
  systemctl is-active --quiet inetsim-cape
}

netsim_logs() {
  journalctl -u inetsim-cape -f
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f netsim_configure netsim_start netsim_stop netsim_status netsim_logs