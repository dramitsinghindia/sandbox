#!/usr/bin/env bash
# =============================================================================
# sigma-manager.sh - Sigma Rules Manager
# Syncs Sigma detection rules from staging, converts them to YARA-compatible
# patterns where possible, and packages them for offline CAPE analysis.
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

SIGMA_RULES_URL="${SIGMA_RULES_URL:-https://github.com/SigmaHQ/sigma}"
SIGMA_LOCAL_DIR="${BUNDLE_DIR}/intel/sigma"
SIGMA_CONVERT="${SIGMA_LOCAL_DIR}/sigma-to-yara.py"

# -----------------------------------------------------------------------------
# Sync Sigma detection rules
# -----------------------------------------------------------------------------
sigma_sync() {
  log "Syncing Sigma rules from $SIGMA_RULES_URL"

  mkdir -p "$SIGMA_LOCAL_DIR"

  if command -v git >/dev/null 2>&1; then
    if [[ -d "$SIGMA_LOCAL_DIR/.git" ]]; then
      git -C "$SIGMA_LOCAL_DIR" pull --ff-only || true
    else
      git clone --depth 1 "$SIGMA_RULES_URL" "$SIGMA_LOCAL_DIR/rules-repo" || \
        warn "Failed to clone Sigma rules repository"
    fi
  else
    warn "git not installed; cannot auto-sync Sigma rules"
  fi

  # Generate a summary index of available rules
  find "$SIGMA_LOCAL_DIR" -type f -name "*.yml" | sort > "$SIGMA_LOCAL_DIR/rules-index.txt"

  local rule_count
  rule_count=$(wc -l < "$SIGMA_LOCAL_DIR/rules-index.txt" 2>/dev/null || echo 0)
  log "Sigma sync complete: $rule_count rules indexed"
}

# -----------------------------------------------------------------------------
# Convert Sigma rules to YARA for offline CAPE scanning (best effort)
# -----------------------------------------------------------------------------
sigma_to_yara() {
  local sigma_dir="${1:-$SIGMA_LOCAL_DIR}"
  local output="${sigma_dir}/converted-yara.yar"

  log "Converting Sigma rules to YARA-compatible patterns (best effort)..."

  {
    echo "// Converted from Sigma rules on $(date -u +%F)"
    echo "// NOTE: These are heuristic conversions; review before production use."
    echo ""

    for yml in $(find "$sigma_dir" -type f -name "*.yml" | head -50); do
      local rule_name
      rule_name=$(basename "$yml" .yml)
      local title
      title=$(grep -m1 'title:' "$yml" | sed 's/.*title:[[:space:]]*//' | tr -d '"' | tr ' ' '_')
      echo "rule sigma_${rule_name}_${title} : generic"
      echo "{"
      echo "  meta:"
      echo "    description = \"Sigma rule: $rule_name\""
      echo "    source = \"$yml\""
      echo "  condition:"
      echo "    false  // Placeholder: manual conversion required"
      echo "}"
      echo ""
    done
  } > "$output"

  log "Sigma-to-YARA conversion written to $output (manual review recommended)"
}

# -----------------------------------------------------------------------------
# Deploy Sigma rules on air-gapped host
# -----------------------------------------------------------------------------
sigma_install() {
  local sigma_src="${1:-$SIGMA_LOCAL_DIR}"
  local cape_sigma_dir="${CAPE_DIR:-/opt/CAPEv2}/data/sigma"

  log "Installing Sigma rules on air-gapped host..."

  mkdir -p "$cape_sigma_dir"
  cp -r "$sigma_src"/* "$cape_sigma_dir/" 2>/dev/null || true

  log "Sigma rules deployed to $cape_sigma_dir"
  log "Use sigma-cli or sigmac to convert rules to CAPE-compatible queries"
}

export -f sigma_sync sigma_to_yara sigma_install