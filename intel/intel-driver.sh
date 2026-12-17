#!/usr/bin/env bash
# =============================================================================
# intel-driver.sh - Unified Threat Intelligence Driver
# Orchestrates MISP, YARA, and Sigma intelligence syncing and deployment.
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# Sync all threat intel sources (run on staging host)
# -----------------------------------------------------------------------------
intel_sync_all() {
  log "=== Starting Threat Intelligence Sync ==="
  misp_sync || true
  yara_sync || true
  sigma_sync || true
  log "=== Threat Intelligence Sync Complete ==="
}

# -----------------------------------------------------------------------------
# Install all threat intel on air-gapped host
# -----------------------------------------------------------------------------
intel_install_all() {
  log "=== Installing Threat Intelligence on Air-Gapped Host ==="
  misp_import || true
  yara_install || true
  sigma_install || true
  log "=== Threat Intelligence Installation Complete ==="
}

export -f intel_sync_all intel_install_all