#!/usr/bin/env bash
# =============================================================================
# bundle.sh - Bundle operations (verify, checksums, meta I/O)
# Distro-agnostic; depends only on core.sh
# =============================================================================
# shellcheck source=./core.sh
source "$(dirname "${BASH_SOURCE[0]}")/core.sh"

# -----------------------------------------------------------------------------
# Bundle directory structure:
# $BUNDLE_DIR/
#   debs/              # .deb files (debian) or rpms/ for RHEL
#   rpms/              # .rpm files (RHEL)
#   wheels/            # Python wheels (platform-independent + manylinux)
#   wheels-poetry/     # Poetry wheels (if poetry pkg manager)
#   tools/             # uv binary, etc.
#   guest/
#     windows/         # python installer, win32 wheels, agent.py, guest-prep.ps1
#     linux/           # agent.py, guest-prep-linux.sh, debs/, rpms/
#   meta/
#     packages.txt     # newline-separated: pkg=version
#     accounts.json    # users/groups created
#     overlay.list     # files in overlay.tar.gz
#     overlay.tar.gz   # filesystem overlay
#     cape-tree.tar.gz # CAPE source tree (no venv, no caches)
#     cape-commit      # git commit hash
#     built-at         # ISO8601 UTC timestamp
#     python-version   # e.g., "3.11"
#     pkg-manager      # "poetry" or "uv"
#     requirements.freeze # pip freeze output
#     wheel-failures.txt # packages that failed wheel build
#     execstart-binaries.txt # ExecStart paths from systemd units
#     kvm-qemu.log
#     cape.log
#   scripts/           # stage-online.sh, install-offline.sh, guest-prep*, config
#   SHA256SUMS         # checksums of all files except .staging-state/
#   .staging-state/    # internal: dpkg.before/after, marker, etc.
# -----------------------------------------------------------------------------

# Bundle metadata paths
BUNDLE_META() { echo "${BUNDLE_DIR}/meta"; }
BUNDLE_DEBS() { echo "${BUNDLE_DIR}/debs"; }
BUNDLE_RPMS() { echo "${BUNDLE_DIR}/rpms"; }
BUNDLE_WHEELS() { echo "${BUNDLE_DIR}/wheels"; }
BUNDLE_GUEST() { echo "${BUNDLE_DIR}/guest"; }

require_bundle() {
  [[ -d $(BUNDLE_META) ]] || die "Bundle not found at $BUNDLE_DIR (use -b or set BUNDLE_DIR)"
}

# -----------------------------------------------------------------------------
# Checksum verification
# -----------------------------------------------------------------------------
verify_bundle_checksums() {
  log "Verifying bundle checksums"
  ( cd "$BUNDLE_DIR" && sha256sum -c --quiet SHA256SUMS ) \
    || die "Checksum mismatch - bundle corrupted or altered"
  log "Bundle OK (CAPE commit $(cat "$(BUNDLE_META)/cape-commit" 2>/dev/null || echo unknown), built $(cat "$(BUNDLE_META)/built-at" 2>/dev/null))"
}

# -----------------------------------------------------------------------------
# Generate SHA256SUMS for entire bundle (excluding .staging-state)
# -----------------------------------------------------------------------------
generate_bundle_checksums() {
  log "Generating bundle checksums"
  ( cd "$BUNDLE_DIR" && find . -type f ! -name SHA256SUMS ! -path './.staging-state/*' -print0 \
      | sort -z | xargs -0 sha256sum > SHA256SUMS )
}

# -----------------------------------------------------------------------------
# Create transfer tarball
# -----------------------------------------------------------------------------
create_transfer_tarball() {
  local tarball="${BUNDLE_DIR%/}.tar"
  log "Creating transfer archive $tarball"
  tar -cf "$tarball" --exclude='.staging-state' -C "$(dirname "$BUNDLE_DIR")" "$(basename "$BUNDLE_DIR")"
  sha256sum "$tarball" > "$tarball.sha256"
  log "Bundle ready: $tarball ($(du -h "$tarball" | cut -f1))"
}

# -----------------------------------------------------------------------------
# Meta file helpers
# -----------------------------------------------------------------------------
write_meta() {
  local key=$1 value=$2
  echo "$value" > "$(BUNDLE_META)/$key"
}

read_meta() {
  local key=$1
  [[ -f $(BUNDLE_META)/$key ]] && cat "$(BUNDLE_META)/$key" || return 1
}

# -----------------------------------------------------------------------------
# Package list management
# -----------------------------------------------------------------------------
write_packages_list() {
  # Input: newline-separated "pkg=version" on stdin
  sort -u > "$(BUNDLE_META)/packages.txt"
}

read_packages_list() {
  cat "$(BUNDLE_META)/packages.txt"
}

# -----------------------------------------------------------------------------
# Overlay tarball
# -----------------------------------------------------------------------------
create_overlay_tarball() {
  local file_list=$1  # path to file with relative paths (one per line, no leading /)
  log "Creating overlay tarball ($(wc -l < "$file_list") files)"
  sed 's#^/##' "$file_list" | tar --xattrs --xattrs-include='*' --acls -cpzf "$BUNDLE_DIR/overlay.tar.gz" -C / -T -
}

extract_overlay_tarball() {
  log "Applying filesystem overlay"
  tar --xattrs --xattrs-include='*' --acls -xpzf "$BUNDLE_DIR/overlay.tar.gz" -C /
  ldconfig
  systemctl daemon-reload
  systemctl reload apparmor 2>/dev/null || true
}

# -----------------------------------------------------------------------------
# CAPE tree tarball
# -----------------------------------------------------------------------------
create_cape_tree_tarball() {
  local cape_dir="${CAPE_DIR:-/opt/CAPEv2}"
  log "Archiving $cape_dir (without virtualenv/caches)"
  tar -cpzf "$BUNDLE_DIR/cape-tree.tar.gz" -C "$(dirname "$cape_dir")" \
    --exclude='.venv' --exclude='__pycache__' --exclude='*.pyc' \
    --exclude="$(basename "$cape_dir")/storage/analyses/*" \
    "$(basename "$cape_dir")"
}

extract_cape_tree_tarball() {
  local cape_dir="${CAPE_DIR:-/opt/CAPEv2}"
  log "Installing CAPE tree into $cape_dir"
  mkdir -p "$(dirname "$cape_dir")"
  tar -xpzf "$BUNDLE_DIR/cape-tree.tar.gz" -C "$(dirname "$cape_dir")"
  chown -R "${CAPE_USER:-cape}:${CAPE_USER:-cape}" "$cape_dir"
}

# -----------------------------------------------------------------------------
# Bundle Signing (Integrity)
# -----------------------------------------------------------------------------
sign_bundle() {
  local key_id=$1
  log "Signing bundle with GPG key: $key_id"
  gpg --batch --yes --local-user "$key_id" --detach-sign --armor "$BUNDLE_DIR/SHA256SUMS"
  log "  Signature created: SHA256SUMS.asc"
}

verify_bundle_signature() {
  local pub_key=$1
  log "Verifying GPG signature"
  if [[ -f $pub_key ]]; then
    gpg --import "$pub_key" >/dev/null 2>&1
  fi
  gpg --batch --verify "$BUNDLE_DIR/SHA256SUMS.asc" "$BUNDLE_DIR/SHA256SUMS" \
    || die "GPG Signature verification failed! The bundle may have been tampered with."
}

export -f sign_bundle verify_bundle_signature

generate_sbom() {
  log "Generating SBOM (CycloneDX)"
  # Simplified SBOM: listing all installed packages
  # In enterprise: use syft or cyclonedx-cli
  local sbom_file="$META/sbom.json"
  if command -v syft >/dev/null; then
    syft / -o cyclonedx-json > "$sbom_file"
  else
    # Fallback to simple package list
    pkg_list_installed | jq -R . | jq -s '{format: "simple", packages: .}' > "$sbom_file"
  fi
  log "  SBOM generated at $sbom_file"
}

export -f generate_sbom

STATE_DIR() { echo "${BUNDLE_DIR}/.staging-state"; }

init_staging_state() {
  mkdir -p "$(STATE_DIR)" "$(BUNDLE_META)"
  case "$BUNDLE_DIR/" in
    /usr/*|/etc/*|/opt/*) die "BUNDLE_DIR must not live under an overlay path (/usr, /etc, /opt)";;
  esac
}

record_dpkg_snapshot() {
  local outfile=$1
  dpkg-query -W -f='${binary:Package}=${Version}\n' | sort -u > "$outfile"
}

record_rpm_snapshot() {
  local outfile=$1
  rpm -qa --qf '%{NAME}=%{VERSION}-%{RELEASE}\n' | sort -u > "$outfile"
}

record_accounts_snapshot() {
  local passwd_before=$1 passwd_after=$2 group_before=$3 group_after=$4 outfile=$5
  python3 - "$passwd_before" "$passwd_after" "$group_before" "$group_after" "$outfile" <<'PY'
import sys, json
pb, pa, gb, ga, out = sys.argv[1:]
rd = lambda p: {l.split(':')[0]: l.rstrip('\n').split(':') for l in open(p) if l.strip()}
PB, PA, GB, GA = map(rd, (pb, pa, gb, ga))
gid2name = {int(f[2]): n for n, f in GA.items()}
users = [{'name': n, 'uid': int(f[2]), 'home': f[5], 'shell': f[6],
          'primary_group': gid2name.get(int(f[3]), '')} for n, f in PA.items() if n not in PB]
groups = [{'name': n, 'gid': int(f[2])} for n, f in GA.items() if n not in GB]
members = []
for n, f in GA.items():
    after = set(filter(None, f[3].split(',')))
    before = set(filter(None, GB[n][3].split(','))) if n in GB else set()
    members += [[n, m] for m in sorted(after - before)]
json.dump({'users': users, 'groups': groups, 'members': members}, open(out, 'w'), indent=2)
PY
}

# -----------------------------------------------------------------------------
# Export functions
# -----------------------------------------------------------------------------
export -f verify_bundle_checksums generate_bundle_checksums create_transfer_tarball
export -f write_meta read_meta write_packages_list read_packages_list
export -f create_overlay_tarball extract_overlay_tarball
export -f create_cape_tree_tarball extract_cape_tree_tarball
export -f STATE_DIR init_staging_state record_dpkg_snapshot record_rpm_snapshot record_accounts_snapshot