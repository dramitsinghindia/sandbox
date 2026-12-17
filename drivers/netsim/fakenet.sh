#!/usr/bin/env bash
# =============================================================================
# fakenet.sh - FakeNet-NG network simulation driver
# Python-based, runs on Windows and Linux
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Configuration
# -----------------------------------------------------------------------------
NETSIM_ROUTE="${NETSIM_ROUTE:-fakenet}"
NETSIM_HOST_IP="${HOST_IP:-192.168.30.1}"
NETSIM_INTERFACE="${NET_BRIDGE:-virbr1}"
NETSIM_ENABLED="${ENABLE_FAKENET:-yes}"
FAKENET_CONFIG="/etc/cape/fakenet.yaml"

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

  [[ $NETSIM_ENABLED == yes ]] || { log "FakeNet disabled in config"; return; }
  command -v fakenet >/dev/null && command -v python3 >/dev/null || { warn "fakenet or python3 not installed - skipping"; return; }

  log "Configuring FakeNet on $NETSIM_HOST_IP"
  mkdir -p /etc/cape
  cat > "$FAKENET_CONFIG" <<EOF
# FakeNet-NG configuration for CAPE
listen:
  ip: "$NETSIM_HOST_IP"
  interface: "$NETSIM_INTERFACE"

dns:
  enabled: true
  default_ip: "$NETSIM_HOST_IP"

http:
  enabled: true
  port: 80

https:
  enabled: true
  port: 443
  cert: "/etc/cape/fakenet.pem"
  key: "/etc/cape/fakenet.key"

smb:
  enabled: false

ftp:
  enabled: false

logging:
  level: INFO
  file: "/var/log/fakenet.log"
EOF

  # Generate self-signed cert if needed
  [[ -f /etc/cape/fakenet.pem ]] || {
    openssl req -x509 -newkey rsa:2048 -nodes -keyout /etc/cape/fakenet.key -out /etc/cape/fakenet.pem \
      -days 365 -subj "/CN=fakenet.cape" 2>/dev/null
  }

  cat > /etc/systemd/system/fakenet-cape.service <<EOF
[Unit]
Description=FakeNet-NG fake internet for CAPE
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$(command -v python3) -m fakenet --config $FAKENET_CONFIG
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
}

netsim_start() {
  [[ $NETSIM_ENABLED == yes ]] || return 0
  command -v fakenet >/dev/null || return 0
  systemctl enable --now fakenet-cape || warn "fakenet-cape failed to start - check: journalctl -u fakenet-cape"
}

netsim_stop() {
  systemctl disable --now fakenet-cape 2>/dev/null || true
}

netsim_status() {
  [[ $NETSIM_ENABLED == yes ]] || return 1
  systemctl is-active --quiet fakenet-cape
}

netsim_logs() {
  journalctl -u fakenet-cape -f
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f netsim_configure netsim_start netsim_stop netsim_status netsim_logs