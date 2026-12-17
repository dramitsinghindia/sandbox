#!/usr/bin/env bash
# =============================================================================
# core.sh - Core library functions for capev2-airgap
# Sourced by all stages and drivers. No side effects on source.
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C

# -----------------------------------------------------------------------------
# Logging
# -----------------------------------------------------------------------------
log()  { printf '\e[1;32m[+]\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33m[!]\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31m[x]\e[0m %s\n' "$*" >&2; exit 1; }
debug() { [[ -n ${DEBUG:-} ]] && printf '\e[1;36m[dbg]\e[0m %s\n' "$*" >&2; }

trap 'die "Failed at line $LINENO: $BASH_COMMAND"' ERR

# -----------------------------------------------------------------------------
# Config loading
# -----------------------------------------------------------------------------
load_main_config() {
  local config_file="${1:-${CONFIG:-}}"
  [[ -f $config_file ]] || die "Config not found: $config_file"
  # shellcheck source=/dev/null
  source "$config_file"
  export CONFIG_FILE="$config_file"
  export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
}

load_driver_configs() {
  local distro_conf="${DISTRO_CONF:-}"
  local hypervisor_conf="${HYPERVISOR_CONF:-}"
  local netsim_conf="${NETSIM_CONF:-}"
  local database_conf="${DATABASE_CONF:-}"

  [[ -n $distro_conf && -f $distro_conf ]] && source "$distro_conf"
  [[ -n $hypervisor_conf && -f $hypervisor_conf ]] && source "$hypervisor_conf"
  [[ -n $netsim_conf && -f $netsim_conf ]] && source "$netsim_conf"
  [[ -n $database_conf && -f $database_conf ]] && source "$database_conf"
}

# -----------------------------------------------------------------------------
# INI file manipulation (preserves comments)
# -----------------------------------------------------------------------------
set_ini() {
  python3 - "$@" <<'PY'
import sys, re, os
f, sec, key, val = sys.argv[1:5]
lines = open(f).read().splitlines() if os.path.exists(f) else []
hdr = re.compile(r'^\s*\[([^\]]+)\]\s*$')
kre = re.compile(r'^\s*' + re.escape(key) + r'\s*=')
out, in_sec, done, found = [], False, False, False
for l in lines:
    m = hdr.match(l)
    if m:
        if in_sec and not done:
            out.append(f'{key} = {val}'); done = True
        in_sec = m.group(1).strip() == sec
        found = found or in_sec
        out.append(l); continue
    if in_sec and not done and kre.match(l):
        out.append(f'{key} = {val}'); done = True; continue
    out.append(l)
if in_sec and not done:
    out.append(f'{key} = {val}'); done = True
if not found:
    out += ['', f'[{sec}]', f'{key} = {val}']
open(f, 'w').write('\n'.join(out) + '\n')
PY
}

ensure_conf() {
  local name=$1
  local conf_dir="${CAPE_DIR:-/opt/CAPEv2}/conf"
  local c="$conf_dir/$name.conf"
  local d="$conf_dir/default/$name.conf.default"
  [[ -f $c ]] || [[ -f $d ]] && cp "$d" "$c" 2>/dev/null || true
  [[ -f $c ]] || touch "$c"
  echo "$c"
}

# -----------------------------------------------------------------------------
# VM field parsing (from VMS array in main config)
# -----------------------------------------------------------------------------
vm_fields() {
  local want="$1" line found=""
  for line in "${VMS[@]}"; do
    set -- $line
    if [[ -z $want || $1 == "$want" ]]; then found="$line"; break; fi
  done
  [[ -n "$found" ]] || die "VM '$want' not found in VMS (config)"
  set -- $found
  export V_NAME=$1 V_PLATFORM=$2 V_IP=$3 V_ISO=$4 V_RAM=$5 V_VCPUS=$6 V_DISK=$7 V_OSVARIANT=$8 V_ARCH=$9 V_TAGS=${10:--}
  [[ ${V_TAGS} == "-" ]] && V_TAGS="" || true
}

vm_names() {
  local l
  for l in "${VMS[@]}"; do
    set -- $l
    echo "$1"
  done
}

# -----------------------------------------------------------------------------
# CAPE user command runner
# -----------------------------------------------------------------------------
cape_run() {
  local cape_user="${CAPE_USER:-cape}"
  local cape_dir="${CAPE_DIR:-/opt/CAPEv2}"
  sudo -u "$cape_user" -H bash -c \
    "export PATH=\"/usr/local/bin:\$PATH:\$HOME/.local/bin:/etc/poetry/bin\"; cd '$cape_dir' && $*"
}

# -----------------------------------------------------------------------------
# Systemd helpers
# -----------------------------------------------------------------------------
unit_exists() {
  systemctl list-unit-files "$1.service" --no-legend 2>/dev/null | grep -q .
}

service_enable_now() {
  local unit=$1
  unit_exists "$unit" || return 0
  systemctl enable --now "$unit" >/dev/null 2>&1 || warn "Failed to enable/start $unit"
}

service_disable_now() {
  local unit=$1
  unit_exists "$unit" && systemctl disable --now "$unit" 2>/dev/null || true
}

# -----------------------------------------------------------------------------
# Version comparison
# -----------------------------------------------------------------------------
version_ge() {  # $1 >= $2
  [[ $1 == "$2" ]] && return 0
  local IFS=.
  local i a=($1) b=($2)
  for ((i=0; i<${#a[@]}; i++)); do
    [[ ${a[i]:-0} -gt ${b[i]:-0} ]] && return 0
    [[ ${a[i]:-0} -lt ${b[i]:-0} ]] && return 1
  done
  return 0
}

# -----------------------------------------------------------------------------
# Retry with backoff
# -----------------------------------------------------------------------------
retry() {
  local max="${1:-3}" delay="${2:-5}" timeout="${3:-30}" shift 3
  local i=1
  until "$@"; do
    (( i == max )) && return 1
    warn "Command failed (attempt $i/$max): $* - retrying in ${delay}s"
    sleep "$delay"
    ((i++))
  done
}

# -----------------------------------------------------------------------------
# Distro detection (for staging host)
# -----------------------------------------------------------------------------
detect_distro() {
  # shellcheck source=/dev/null
  . /etc/os-release
  export DETECTED_ID="${ID:-}"
  export DETECTED_VERSION_ID="${VERSION_ID:-}"
  export DETECTED_PRETTY_NAME="${PRETTY_NAME:-}"
  debug "Detected distro: $DETECTED_ID $DETECTED_VERSION_ID ($DETECTED_PRETTY_NAME)"
}

# -----------------------------------------------------------------------------
# Export all functions for subshells
# -----------------------------------------------------------------------------
export -f log warn die debug load_main_config load_driver_configs set_ini ensure_conf
export -f vm_fields vm_names cape_run unit_exists service_enable_now service_disable_now
export -f version_ge retry detect_distro