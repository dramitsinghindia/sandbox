#!/usr/bin/env bash
# =============================================================================
# misp-intel.sh - MISP Threat Intelligence Driver
# Downloads indicators (IOCs) from a MISP instance on the staging host,
# packages them for offline transfer, and imports them into CAPE on the air-gapped host.
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

MISP_URL="${MISP_URL:-}"
MISP_API_KEY="${MISP_API_KEY:-}"
MISP_VERIFY_SSL="${MISP_VERIFY_SSL:-true}"
INTEL_DIR="${BUNDLE_DIR}/intel"

# -----------------------------------------------------------------------------
# Sync MISP indicators for offline packaging
# -----------------------------------------------------------------------------
misp_sync() {
  if [[ -z "$MISP_URL" ]] || [[ -z "$MISP_API_KEY" ]]; then
    warn "MISP_URL or MISP_API_KEY not set; skipping MISP intel sync"
    return 0
  fi

  log "Syncing MISP threat indicators from $MISP_URL"

  mkdir -p "$INTEL_DIR/misp"

  # Build curl options
  local curl_opts=(-s -H "Authorization: $MISP_API_KEY" \
    -H "Content-Type: application/json" \
    -H "Accept: application/json")
  if [[ "$MISP_VERIFY_SSL" != "true" ]]; then
    curl_opts+=(-k)
  fi

  # Fetch events from the last 30 days
  local query
  query=$(cat <<JSON
{"returnFormat":"json","event":{"to":"$(date -d '-30 days' +%Y-%m-%d)"}}
JSON
)
  curl "${curl_opts[@]}" \
    -d "$query" \
    "$MISP_URL/events/restSearch" > "$INTEL_DIR/misp/events.json" \
    || warn "MISP sync failed: check MISP_URL and API key"

  # Also fetch attributes (IOCs) directly
  curl "${curl_opts[@]}" \
    -d '{"returnFormat":"json","type_attribute":"ip-src|ip-dst|domain|hostname|md5|sha1|sha256|url"}' \
    "$MISP_URL/attributes/restSearch" > "$INTEL_DIR/misp/attributes.json" \
    || warn "MISP attribute sync failed"

  local count
  count=$(jq 'length' "$INTEL_DIR/misp/attributes.json" 2>/dev/null || echo 0)
  log "MISP sync complete: $count indicators fetched"
}

# -----------------------------------------------------------------------------
# Import MISP indicators into CAPE on the air-gapped host
# -----------------------------------------------------------------------------
misp_import() {
  local intel_dir="${1:-$INTEL_DIR/misp}"
  log "Importing MISP indicators into CAPE..."

  if [[ ! -f "$intel_dir/attributes.json" ]]; then
    warn "No MISP attributes file found; skipping import"
    return 0
  fi

  # Write indicators into CAPE's IOC directory (if CAPE supports local IOC drops)
  local cape_ioc_dir="${CAPE_DIR:-/opt/CAPEv2}/data/iocs/misp"
  mkdir -p "$cape_ioc_dir"
  cp "$intel_dir/attributes.json" "$cape_ioc_dir/misp_attributes.json"

  log "MISP indicators imported to $cape_ioc_dir/misp_attributes.json"
  log "Restart CAPE to reload threat intelligence feeds"
}

export -f misp_sync misp_import