#!/usr/bin/env bash
# =============================================================================
# stage-online.sh - Run on an INTERNET-CONNECTED staging host that matches
# the air-gapped target (same distro, same architecture, fresh install).
#
# It runs CAPE's official installers, records everything they changed, and
# produces a self-contained bundle in $BUNDLE_DIR.
#
# Phases (run in order, as root):
#   prepare       baseline snapshot of packages/users + keep downloaded packages
#   install-kvm   install hypervisor (KVM/ESXi/VirtualBox)
#   install-cape  run cape2.sh, python deps, community data
#   collect       build the bundle (packages, overlay, wheels, guest files, hashes)
#
# Usage: sudo ./stage-online.sh [-c config] <phase>
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${SCRIPT_DIR}/../config/capev2-airgap.conf"

# -----------------------------------------------------------------------------
# Load libraries
# -----------------------------------------------------------------------------
source "${SCRIPT_DIR}/../lib/core.sh"
source "${SCRIPT_DIR}/../lib/bundle.sh"
source "${SCRIPT_DIR}/../intel/intel-driver.sh"

# -----------------------------------------------------------------------------
# Logging & utilities
# -----------------------------------------------------------------------------
log()  { printf '\e[1;32m[+]\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33m[!]\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31m[x]\e[0m %s\n' "$*" >&2; exit 1; }
trap 'die "Failed at line $LINENO: $BASH_COMMAND"' ERR

usage() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

# -----------------------------------------------------------------------------
# Load configuration and drivers
# -----------------------------------------------------------------------------
load_all_configs() {
  [[ -f $CONFIG ]] || die "Config not found: $CONFIG"
  source "$CONFIG"

  # Load distro-specific config
  local distro_conf="${SCRIPT_DIR}/../distro/${DISTRO}.conf"
  [[ -f $distro_conf ]] || die "Distro config not found: $distro_conf"
  source "$distro_conf"

  # Load hypervisor config
  local hv_conf="${SCRIPT_DIR}/../hypervisor/${HYPERVISOR}.conf"
  [[ -f $hv_conf ]] || die "Hypervisor config not found: $hv_conf"
  source "$hv_conf"

  # Source driver implementations
  source "$DISTRO_CONF"
  source "$HYPERVISOR_CONF"
  source "$NETSIM_CONF"
  source "$DATABASE_CONF"

  # Staging state directories
  STATE_DIR="$BUNDLE_DIR/.staging-state"
  META="$BUNDLE_DIR/meta"
  KVM_USER="${KVM_USER:-${SUDO_USER:-root}}"
}

require_root() { [[ $EUID -eq 0 ]] || die "Run as root (sudo)."; }

# Run a command as the CAPE user with poetry/uv on PATH
cape_run() {
  sudo -u "$CAPE_USER" -H bash -c \
    "export PATH=\"\$PATH:/etc/poetry/bin:\$HOME/.local/bin:/usr/local/bin\"; cd '$CAPE_DIR' && $*"
}

detect_pkg_manager() {
  if [[ -f $CAPE_DIR/uv.lock ]]; then PKG_MGR="uv"
  elif [[ -f $CAPE_DIR/poetry.lock ]]; then PKG_MGR="poetry"
  else die "Neither uv.lock nor poetry.lock found in $CAPE_DIR"; fi
  log "Python dependency manager: $PKG_MGR"
}

# -----------------------------------------------------------------------------
# Phase: prepare
# -----------------------------------------------------------------------------
phase_prepare() {
  init_staging_state
  staging_keep_debs
  staging_install_helpers

  log "Recording baseline"
  pkg_update
  pkg_list_installed > "$STATE_DIR/packages.before"
  cp /etc/passwd "$STATE_DIR/passwd.before"
  cp /etc/group  "$STATE_DIR/group.before"
  sleep 1; touch "$STATE_DIR/marker"; sleep 1
  log "Baseline recorded. Next: $0 install-kvm"
}

# -----------------------------------------------------------------------------
# Phase: install-kvm (hypervisor)
# -----------------------------------------------------------------------------
phase_install_kvm() {
  [[ -f $STATE_DIR/marker ]] || die "Run 'prepare' first."

  hv_check_requirements

  if [[ $HYPERVISOR == "kvm" ]]; then
    # Install KVM/QEMU/libvirt packages
    log "Installing KVM/QEMU/libvirt packages"
    pkg_install $LIBVIRT_PKGS
    if [[ $RUN_VIRTMANAGER == yes ]]; then
      pkg_install $VIRT_MANAGER_PKGS
    fi

    # Configure libvirt
    sys_configure_libvirt "$KVM_USER"

    # Install inetsim if needed
    if [[ $NETSIM == "inetsim" ]]; then
      pkg_install $INETSIM_PKG
    fi

    log "KVM installation complete. REBOOT now, then run: $0 install-cape"
  elif [[ $HYPERVISOR == "esxi" ]]; then
    # ESXi doesn't need packages on staging host (govc runs from staging)
    log "ESXi hypervisor - no local packages needed. govc will connect remotely."
    log "Ensure govc is installed and GOVC_URL is set. Next: $0 install-cape"
  elif [[ $HYPERVISOR == "virtualbox" ]]; then
    log "VirtualBox hypervisor - install VirtualBox on staging host manually."
    log "Next: $0 install-cape"
  fi
}

# -----------------------------------------------------------------------------
# Phase: install-cape
# -----------------------------------------------------------------------------
phase_install_cape() {
  [[ -d $CAPE_DIR/installer ]] || die "CAPE not cloned. Run 'install-kvm' first (or clone manually)."
  cd "$CAPE_DIR/installer"

  log "Running cape2.sh $CAPE2_ARGS"
  # shellcheck disable=SC2086
  ./cape2.sh $CAPE2_ARGS 2>&1 | tee "$META/cape.log"

  # Install extra packages
  if [[ -n ${EXTRA_DEBS// } && $DISTRO_FAMILY == "debian" ]]; then
    log "Installing extra packages: $EXTRA_DEBS"
    pkg_install $EXTRA_DEBS
  elif [[ -n ${EXTRA_RPMS// } && $DISTRO_FAMILY == "rhel" ]]; then
    log "Installing extra packages: $EXTRA_RPMS"
    pkg_install $EXTRA_RPMS
  fi

  id "$CAPE_USER" &>/dev/null || die "User $CAPE_USER was not created by cape2.sh"
  chown -R "$CAPE_USER:$CAPE_USER" "$CAPE_DIR"
  detect_pkg_manager

  log "Installing Python dependencies"
  if [[ $PKG_MGR == poetry ]]; then
    cape_run "poetry install"
    [[ $INSTALL_OPTIONAL_DEPS == yes ]] && cape_run "poetry run pip install -r extra/optional_dependencies.txt"
    log "Downloading community content"
    # shellcheck disable=SC2086
    cape_run "poetry run python3 utils/community.py $COMMUNITY_ARGS"
  else
    cape_run "uv sync"
    [[ $INSTALL_OPTIONAL_DEPS == yes ]] && cape_run "uv pip install -r extra/optional_dependencies.txt"
    log "Downloading community content"
    cape_run "uv run python3 utils/community.py $COMMUNITY_ARGS"
  fi

  if [[ $RUN_SURICATA_UPDATE == yes ]] && command -v suricata-update >/dev/null; then
    log "Updating Suricata rules"
    suricata-update || warn "suricata-update failed; rules will not be bundled"
  fi
  log "Done. REBOOT, ideally test CAPE with a guest, then run: $0 collect"
}

# -----------------------------------------------------------------------------
# Collection functions
# -----------------------------------------------------------------------------
collect_packages() {
  log "Collecting packages"
  local after="$STATE_DIR/packages.after"
  pkg_list_installed > "$after"

  # Compute diff
  comm -13 "$STATE_DIR/packages.before" "$after" > "$META/packages.txt"
  log "  $(wc -l < "$META/packages.txt") new/changed packages"

  # Collect package files
  local pkg_dir
  if [[ $DISTRO_FAMILY == "debian" ]]; then
    pkg_dir="$BUNDLE_DIR/debs"
    rm -rf "$pkg_dir"; mkdir -p "$pkg_dir"
    find /var/cache/apt/archives -maxdepth 1 -name '*.deb' -exec cp {} "$pkg_dir/" \;

    # Repack any missing
    declare -A have=()
    local f p v
    for f in "$pkg_dir"/*.deb; do
      [[ -e $f ]] || continue
      p=$(dpkg-deb -f "$f" Package); v=$(dpkg-deb -f "$f" Version)
      have["$p=$v"]=1
    done

    local line name ver missing=0
    while IFS= read -r line; do
      name=${line%%=*}; ver=${line#*=}
      [[ -n ${have["${name%%:*}=$ver"]:-} ]] && continue
      warn "  no cached .deb for $line - rebuilding with dpkg-repack"
      ( cd "$pkg_dir" && dpkg-repack "$name" >/dev/null ) || { warn "  dpkg-repack failed: $name"; missing=$((missing+1)); }
    done < "$META/packages.txt"
    (( missing == 0 )) || warn "$missing package(s) could not be captured"

    pkg_create_repo "$pkg_dir"
  else
    pkg_dir="$BUNDLE_DIR/rpms"
    rm -rf "$pkg_dir"; mkdir -p "$pkg_dir"
    find /var/cache/dnf -name '*.rpm' -exec cp {} "$pkg_dir/" \; 2>/dev/null || true
    find /var/cache/yum -name '*.rpm' -exec cp {} "$pkg_dir/" \; 2>/dev/null || true
    pkg_create_repo "$pkg_dir"
  fi
}

collect_accounts() {
  log "Recording users/groups created by the installers"
  record_accounts_snapshot \
    "$STATE_DIR/passwd.before" /etc/passwd \
    "$STATE_DIR/group.before"  /etc/group \
    "$META/accounts.json"
}

collect_overlay() {
  log "Building filesystem overlay of non-packaged files"
  local owned="$STATE_DIR/dpkg-owned" changed="$STATE_DIR/changed" list="$META/overlay.list"

  # Get package-owned paths (normalized for usr-merge)
  if [[ $DISTRO_FAMILY == "debian" ]]; then
    cat /var/lib/dpkg/info/*.list \
      | sed -E 'p; s#^/(bin|sbin|lib|lib32|lib64|libx32)/#/usr/\1/#' | sort -u > "$owned"
  else
    rpm -qal | sed -E 'p; s#^/(bin|sbin|lib|lib32|lib64|libx32)/#/usr/\1/#' | sort -u > "$owned"
  fi

  # Find changed files (excluding CAPE_DIR)
  # shellcheck disable=SC2086
  find $OVERLAY_PATHS -xdev \( -type f -o -type l \) -cnewer "$STATE_DIR/marker" 2>/dev/null \
    | grep -v "^${CAPE_DIR}/" | sort -u > "$changed" || true

  {
    grep '^/etc/' "$changed" || true
    grep -v '^/etc/' "$changed" | comm -23 - "$owned" || true
  } | grep -Ev "$(overlay_exclude_regex)" | sort -u > "$list" || true

  log "  $(wc -l < "$list") files in overlay"
  create_overlay_tarball "$list"

  # Record ExecStart binaries from systemd units
  grep -ho '^ExecStart=[^ ]*' /lib/systemd/system/cape*.service 2>/dev/null \
    | cut -d= -f2 | sort -u > "$META/execstart-binaries.txt" || true
}

collect_cape_tree() {
  log "Archiving $CAPE_DIR (without virtualenv/caches)"
  create_cape_tree_tarball
}

collect_python() {
  log "Building Python wheelhouse from the working CAPE environment"
  detect_pkg_manager
  write_meta pkg-manager "$PKG_MGR"

  local venv_py
  if [[ $PKG_MGR == poetry ]]; then
    venv_py=$(cape_run "poetry run python -c 'import sys;print(sys.executable)'" | tail -1)
  else
    venv_py=$(cape_run "uv run --no-sync python -c 'import sys;print(sys.executable)'" | tail -1)
  fi
  [[ -x $venv_py ]] || die "Could not locate the CAPE virtualenv python ($venv_py)"

  export VENV_PY="$venv_py"
  "$venv_py" -c 'import sys;print(f"{sys.version_info[0]}.{sys.version_info[1]}")' > "$META/python-version"
  "$venv_py" -m pip --version >/dev/null 2>&1 || "$venv_py" -m ensurepip >/dev/null

  "$venv_py" -m pip freeze --all --exclude-editable > "$META/requirements.freeze"
  grep -v '@ file://' "$META/requirements.freeze" > "$STATE_DIR/requirements.build" || true
  grep '@ file://' "$META/requirements.freeze" | sed 's/^/  local path dependency skipped: /' >&2 || true

  local wh="$BUNDLE_DIR/wheels"; rm -rf "$wh"; mkdir -p "$wh"
  if ! "$venv_py" -m pip wheel --no-deps -w "$wh" -r "$STATE_DIR/requirements.build"; then
    warn "Bulk wheel build failed; retrying package by package"
    : > "$META/wheel-failures.txt"
    while IFS= read -r req; do
      [[ -z $req || $req == \#* ]] && continue
      "$venv_py" -m pip wheel --no-deps -w "$wh" "$req" >/dev/null 2>&1 || echo "$req" >> "$META/wheel-failures.txt"
    done < "$STATE_DIR/requirements.build"
    [[ -s $META/wheel-failures.txt ]] && warn "Wheels that failed: $(tr '\n' ' ' < "$META/wheel-failures.txt")"
  fi

  mkdir -p "$BUNDLE_DIR/tools"
  if [[ $PKG_MGR == poetry ]]; then
    local pver
    pver=$(cape_run "poetry --version" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
    log "  bundling poetry $pver"
    rm -rf "$BUNDLE_DIR/wheels-poetry"
    "$venv_py" -m pip wheel -w "$BUNDLE_DIR/wheels-poetry" "poetry==$pver" pip setuptools wheel
  else
    local uvbin
    uvbin=$(cape_run "command -v uv" | tail -1)
    [[ -x $uvbin ]] && cp "$uvbin" "$BUNDLE_DIR/tools/uv" || warn "uv binary not found"
  fi
  
  # Bundle TUI dependencies (textual, rich) for offline cape-tui install
  log "  bundling TUI dependencies (textual, rich)"
  "$venv_py" -m pip wheel -w "$wh" textual rich
}

collect_guest() {
  log "Collecting guest files (Windows + Linux)"
  local g="$BUNDLE_DIR/guest"; rm -rf "$g"
  local gw="$g/windows" gl="$g/linux"
  mkdir -p "$gw/wheels" "$gl/debs" "$gl/rpms"

  # Windows: Python installer, win32 wheels, agent, prep scripts
  curl -fL --retry 3 -o "$gw/$(basename "$GUEST_PYTHON_URL")" "$GUEST_PYTHON_URL"
  # shellcheck disable=SC2086
  "$VENV_PY" -m pip download --only-binary=:all: --platform win32 --implementation cp \
      --python-version "$GUEST_PYTHON_VERSION" -d "$gw/wheels" $GUEST_PIP_PACKAGES \
    || warn "Could not download win32 wheels for: $GUEST_PIP_PACKAGES"

  # Also download 64-bit wheels for modern agent
  "$VENV_PY" -m pip download --only-binary=:all: --platform win_amd64 --implementation cp \
      --python-version "$GUEST_PYTHON_VERSION" -d "$gw/wheels" $GUEST_PIP_PACKAGES \
    || warn "Could not download win64 wheels for: $GUEST_PIP_PACKAGES"

  cp "$CAPE_DIR/agent/agent.py" "$gw/agent.py"
  cp "${SCRIPT_DIR}/../guest-prep/windows/prep.ps1" "$gw/prep.ps1"
  cp "${SCRIPT_DIR}/../guest-prep/windows/prep-64bit.ps1" "$gw/prep-64bit.ps1"

  # Linux: agent, prep script, optional debs/rpms
  cp "$CAPE_DIR/agent/agent.py" "$gl/agent.py"
  cp "${SCRIPT_DIR}/../guest-prep/linux/prep-generic.sh" "$gl/prep-generic.sh"
  chmod +x "$gl/prep-generic.sh"

  if [[ -n ${GUEST_UBUNTU_DEBS// } ]]; then
    # shellcheck disable=SC2086
    ( cd "$gl/debs" && apt-get download $GUEST_UBUNTU_DEBS ) \
      || warn "Could not download Ubuntu guest debs: $GUEST_UBUNTU_DEBS"
  fi
  if [[ -n ${GUEST_RPM_PACKAGES// } ]]; then
    # shellcheck disable=SC2086
    ( cd "$gl/rpms" && dnf download $GUEST_RPM_PACKAGES ) 2>/dev/null \
      || warn "Could not download RPM packages: $GUEST_RPM_PACKAGES"
  fi
}

finalize_bundle() {
  log "Copying scripts and writing checksums"
  mkdir -p "$BUNDLE_DIR/scripts"
  cp "${SCRIPT_DIR}/stage-online.sh" "$BUNDLE_DIR/scripts/"
  cp "${SCRIPT_DIR}/../install-offline.sh" "$BUNDLE_DIR/scripts/"
  cp "${SCRIPT_DIR}/../guest-prep/windows/prep.ps1" "$BUNDLE_DIR/scripts/"
  cp "${SCRIPT_DIR}/../guest-prep/windows/prep-64bit.ps1" "$BUNDLE_DIR/scripts/"
  cp "${SCRIPT_DIR}/../guest-prep/linux/prep-generic.sh" "$BUNDLE_DIR/scripts/"
  cp "${SCRIPT_DIR}/../guest-prep/matrix.yaml" "$BUNDLE_DIR/scripts/"
  cp "$CONFIG" "$BUNDLE_DIR/scripts/capev2-airgap.conf"
  [[ -f ${SCRIPT_DIR}/../README.md ]] && cp "${SCRIPT_DIR}/../README.md" "$BUNDLE_DIR/scripts/"

  date -u +%FT%TZ > "$META/built-at"
  generate_sbom
  generate_bundle_checksums
  create_transfer_tarball
}

phase_collect() {
  [[ -f $STATE_DIR/marker ]] || die "Run 'prepare' first."
  mkdir -p "$META"
  collect_packages
  collect_accounts
  collect_overlay
  collect_cape_tree
  collect_python
  collect_guest
  intel_sync_all || warn "Threat intelligence sync failed; bundle will proceed without intel"
  finalize_bundle
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
while getopts ":c:h" opt; do
  case $opt in c) CONFIG="$OPTARG";; *) usage;; esac
done
shift $((OPTIND-1))
[[ $# -eq 1 ]] || usage

require_root
load_all_configs
detect_distro
case "$1" in
  prepare)      phase_prepare ;;
  install-kvm)  phase_install_kvm ;;
  install-cape) phase_install_cape ;;
  collect)      phase_collect ;;
  *) usage ;;
esac