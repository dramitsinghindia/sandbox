#!/usr/bin/env bash
# =============================================================================
# yara-manager.sh - YARA Rules Manager
# Syncs YARA rule repositories for offline malware scanning,
# compiles rules on staging, and deploys compiled rules to CAPE on air-gapped host.
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

YARA_RULES_DIR="${YARA_RULES_DIR:-https://github.com/Yara-Rules/rules}"
YARA_LOCAL_DIR="${BUNDLE_DIR}/intel/yara"
YARA_COMPILED="$YARA_LOCAL_DIR/rules-compiled.yar"

# -----------------------------------------------------------------------------
# Sync YARA rules from configured sources
# -----------------------------------------------------------------------------
yara_sync() {
  log "Syncing YARA rules from $YARA_RULES_DIR"

  mkdir -p "$YARA_LOCAL_DIR"

  if command -v git >/dev/null 2>&1; then
    if [[ -d "$YARA_LOCAL_DIR/.git" ]]; then
      git -C "$YARA_LOCAL_DIR" pull --ff-only || true
    else
      git clone --depth 1 "$YARA_RULES_DIR" "$YARA_LOCAL_DIR/rules-repo" || \
        warn "Failed to clone YARA rules repository"
    fi
  else
    warn "git not installed; cannot auto-sync YARA rules. Please place rules manually in $YARA_LOCAL_DIR"
  fi

  # Concatenate all .yar / .yara rules into a single master file
  find "$YARA_LOCAL_DIR" -type f \( -name "*.yar" -o -name "*.yara" \) -exec cat {} + \
    > "$YARA_COMPILED" 2>/dev/null || true

  local rule_count
  rule_count=$(grep -c 'rule ' "$YARA_COMPILED" 2>/dev/null || echo 0)
  log "YARA sync complete: $rule_count rules compiled into $YARA_COMPILED"
}

# -----------------------------------------------------------------------------
# Install YARA binary and deploy rules on air-gapped host
# -----------------------------------------------------------------------------
yara_install() {
  local rules_src="${1:-$YARA_LOCAL_DIR}"
  log "Installing YARA rules on air-gapped host..."

  # Install yara binary if missing
  if ! command -v yara >/dev/null 2>&1; then
    if command -v dnf >/dev/null 2>&1; then
      dnf install -y yara || true
    elif command -v apt-get >/dev/null 2>&1; then
      apt-get install -y yara || true
    fi
  fi

  # Deploy rules to CAPE data directory
  local cape_yara_dir="${CAPE_DIR:-/opt/CAPEv2}/data/yara"
  mkdir -p "$cape_yara_dir"
  cp -r "$rules_src"/* "$cape_yara_dir/" 2>/dev/null || true

  log "YARA rules deployed to $cape_yara_dir"
  log "Run: yara -r $cape_yara_dir <sample> to scan manually"
}

export -f yara_sync yara_install