#!/usr/bin/env bash
# =============================================================================
# bundle-manager.sh - Bundle Versioning, Storage & Rollback
# Manages multiple bundle versions with metadata, verification, and rollback.
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

BUNDLE_STORE="/srv/capev2-bundles"
META_DIR="$BUNDLE_STORE/.meta"
CURRENT_SYMLINK="/srv/capev2-bundle"

# -----------------------------------------------------------------------------
# Initialize bundle store
# -----------------------------------------------------------------------------
init_store() {
  mkdir -p "$BUNDLE_STORE" "$META_DIR"
  log "Bundle store initialized at $BUNDLE_STORE"
}

# -----------------------------------------------------------------------------
# Add a new bundle (called after stage-online.sh collect)
# -----------------------------------------------------------------------------
add_bundle() {
  local src_tarball="${1:-/srv/capev2-bundle.tar}"
  local src_checksum="${2:-/srv/capev2-bundle.tar.sha256}"
  
  [[ -f "$src_tarball" ]] || die "Source tarball not found: $src_tarball"
  [[ -f "$src_checksum" ]] || die "Source checksum not found: $src_checksum"
  
  # Verify before storing
  log "Verifying bundle integrity..."
  sha256sum -c "$src_checksum" || die "Checksum verification failed"
  
  # Generate version ID: YYYYMMDD-HHMMSS-gitref
  local timestamp
  timestamp=$(date -u +%Y%m%d-%H%M%S)
  local git_ref
  git_ref=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && git rev-parse --short HEAD 2>/dev/null || echo "nogit")
  local version="capev2-${timestamp}-${git_ref}"
  
  local dest_dir="$BUNDLE_STORE/$version"
  mkdir -p "$dest_dir"
  
  # Copy bundle and metadata
  cp "$src_tarball" "$dest_dir/bundle.tar"
  cp "$src_checksum" "$dest_dir/bundle.tar.sha256"
  
  # Extract metadata from bundle
  local tmp_extract
  tmp_extract=$(mktemp -d)
  tar -xf "$src_tarball" -C "$tmp_extract" meta/ 2>/dev/null || true
  
  # Create version metadata
  cat > "$META_DIR/$version.json" <<EOF
{
  "version": "$version",
  "created": "$(date -u +%FT%TZ)",
  "git_ref": "$git_ref",
  "size_bytes": $(stat -c%s "$src_tarball"),
  "sha256": "$(sha256sum "$src_tarball" | cut -d' ' -f1)",
  "distro": "$(cat "$tmp_extract/meta/distro" 2>/dev/null || echo "unknown")",
  "hypervisor": "$(cat "$tmp_extract/meta/hypervisor" 2>/dev/null || echo "unknown")",
  "netsim": "$(cat "$tmp_extract/meta/netsim" 2>/dev/null || echo "unknown")",
  "cape_ref": "$(cat "$tmp_extract/meta/cape-ref" 2>/dev/null || echo "unknown")",
  "sbom": "$(cat "$tmp_extract/meta/sbom.json" 2>/dev/null | jq -c . 2>/dev/null || echo "null")",
  "deployed": false,
  "deployed_at": null,
  "deployed_host": null
}
EOF
  
  rm -rf "$tmp_extract"
  
  log "Bundle stored as: $version"
  echo "$version"
}

# -----------------------------------------------------------------------------
# List all stored bundles
# -----------------------------------------------------------------------------
list_bundles() {
  echo -e "${CYAN}Available Bundles:${NC}"
  printf "%-40s %-12s %-10s %-10s %-10s %s\n" "VERSION" "CREATED" "DISTRO" "HYPERVISOR" "DEPLOYED" "SHA256"
  printf "%-40s %-12s %-10s %-10s %-10s %s\n" "----------------------------------------" "------------" "----------" "----------" "----------" "----------------------------------------"
  
  for meta in "$META_DIR"/*.json; do
    [[ -f "$meta" ]] || continue
    local version created distro hypervisor deployed sha256
    version=$(jq -r .version "$meta")
    created=$(jq -r .created "$meta" | cut -dT -f1)
    distro=$(jq -r .distro "$meta")
    hypervisor=$(jq -r .hypervisor "$meta")
    deployed=$(jq -r .deployed "$meta")
    sha256=$(jq -r .sha256 "$meta" | cut -c1-16)
    
    local deployed_str="no"
    [[ "$deployed" == "true" ]] && deployed_str="yes"
    
    if [[ -L "$CURRENT_SYMLINK" ]] && [[ "$(readlink -f "$CURRENT_SYMLINK")" == "$BUNDLE_STORE/$version" ]]; then
      printf "-> %-38s %-12s %-10s %-10s %-10s %s...\n" "$version" "$created" "$distro" "$hypervisor" "$deployed_str" "$sha256"
    else
      printf "   %-38s %-12s %-10s %-10s %-10s %s...\n" "$version" "$created" "$distro" "$hypervisor" "$deployed_str" "$sha256"
    fi
  done
}

# -----------------------------------------------------------------------------
# Set current bundle (symlink)
# -----------------------------------------------------------------------------
use_bundle() {
  local version="$1"
  [[ -d "$BUNDLE_STORE/$version" ]] || die "Bundle not found: $version"
  
  ln -sfn "$BUNDLE_STORE/$version" "$CURRENT_SYMLINK"
  
  # Update metadata
  local meta="$META_DIR/$version.json"
  local tmp
  tmp=$(mktemp)
  jq --arg deployed "true" --arg deployed_at "$(date -u +%FT%TZ)" --arg deployed_host "$(hostname)" \
    '.deployed = ($deployed | test("true")) | .deployed_at = $deployed_at | .deployed_host = $deployed_host' \
    "$meta" > "$tmp" && mv "$tmp" "$meta"
  
  log "Current bundle set to: $version"
  log "Bundle available at: $CURRENT_SYMLINK"
}

# -----------------------------------------------------------------------------
# Rollback to previous deployed bundle
# -----------------------------------------------------------------------------
rollback() {
  log "Finding previous deployed bundle..."
  
  local prev_version=""
  for meta in "$META_DIR"/*.json; do
    [[ -f "$meta" ]] || continue
    if jq -e '.deployed == true' "$meta" >/dev/null; then
      local v
      v=$(jq -r .version "$meta")
      [[ "$BUNDLE_STORE/$v" != "$(readlink -f "$CURRENT_SYMLINK" 2>/dev/null)" ]] && prev_version="$v"
    fi
  done
  
  [[ -n "$prev_version" ]] || die "No previous deployed bundle found"
  
  warn "Rolling back to: $prev_version"
  use_bundle "$prev_version"
}

# -----------------------------------------------------------------------------
# Verify bundle integrity
# -----------------------------------------------------------------------------
verify_bundle() {
  local version="${1:-current}"
  local bundle_dir
  
  if [[ "$version" == "current" ]]; then
    [[ -L "$CURRENT_SYMLINK" ]] || die "No current bundle set"
    bundle_dir=$(readlink -f "$CURRENT_SYMLINK")
    version=$(basename "$bundle_dir")
  else
    bundle_dir="$BUNDLE_STORE/$version"
  fi
  
  [[ -d "$bundle_dir" ]] || die "Bundle not found: $version"
  
  log "Verifying bundle: $version"
  cd "$bundle_dir"
  sha256sum -c bundle.tar.sha256 && log "Verification PASSED" || die "Verification FAILED"
}

# -----------------------------------------------------------------------------
# Delete old bundles (keep N latest)
# -----------------------------------------------------------------------------
prune_bundles() {
  local keep="${1:-5}"
  log "Pruning bundles, keeping latest $keep..."
  
  local versions=()
  for meta in "$META_DIR"/*.json; do
    [[ -f "$meta" ]] || continue
    versions+=("$(jq -r .version "$meta")")
  done
  
  # Sort by creation date (newest first)
  local sorted=()
  for v in "${versions[@]}"; do
    sorted+=("$(jq -r .created "$META_DIR/$v.json")|$v")
  done
  IFS=$'\n' sorted=($(sort -r <<<"${sorted[*]}"))
  
  local count=0
  for entry in "${sorted[@]}"; do
    local v="${entry#*|}"
    ((count++))
    if (( count > keep )); then
      # Don't delete currently deployed
      if [[ -L "$CURRENT_SYMLINK" ]] && [[ "$(readlink -f "$CURRENT_SYMLINK")" == "$BUNDLE_STORE/$v" ]]; then
        warn "Skipping deployed bundle: $v"
        continue
      fi
      log "Removing old bundle: $v"
      rm -rf "$BUNDLE_STORE/$v" "$META_DIR/$v.json"
    fi
  done
}

# -----------------------------------------------------------------------------
# Show bundle details
# -----------------------------------------------------------------------------
show_bundle() {
  local version="${1:-current}"
  local meta
  
  if [[ "$version" == "current" ]]; then
    [[ -L "$CURRENT_SYMLINK" ]] || die "No current bundle set"
    version=$(basename "$(readlink -f "$CURRENT_SYMLINK")")
  fi
  
  meta="$META_DIR/$version.json"
  [[ -f "$meta" ]] || die "Metadata not found for: $version"
  
  jq . "$meta"
}

# -----------------------------------------------------------------------------
# CLI
# -----------------------------------------------------------------------------
usage() {
  cat <<EOF
Usage: $0 <command> [args]

Commands:
  init                    Initialize bundle store
  add <tarball> <sha256>  Store a new bundle (after staging collect)
  list                    List all stored bundles
  use <version>           Set current bundle (symlink)
  rollback                Rollback to previous deployed bundle
  verify [version]        Verify bundle integrity (default: current)
  prune [N]               Delete old bundles, keep N latest (default: 5)
  show [version]          Show bundle metadata (default: current)

Examples:
  $0 init
  $0 add /srv/capev2-bundle.tar /srv/capev2-bundle.tar.sha256
  $0 list
  $0 use capev2-20241217-143000-abc123
  $0 rollback
EOF
}

main() {
  init_store
  case "${1:-}" in
    add)       add_bundle "$2" "$3" ;;
    list)      list_bundles ;;
    use)       use_bundle "$2" ;;
    rollback)  rollback ;;
    verify)    verify_bundle "$2" ;;
    prune)     prune_bundles "$2" ;;
    show)      show_bundle "$2" ;;
    *)         usage ;;
  esac
}

main "$@"