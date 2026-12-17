#!/usr/bin/env bash
# =============================================================================
# postgresql.sh - PostgreSQL database driver
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# PostgreSQL
# -----------------------------------------------------------------------------
db_postgresql_setup() {
  local user=$1 pass=$2 db_name=$3
  log "Setting up PostgreSQL: user=$user, db=$db_name"

  # Start service
  db_postgresql_start

  # Create role and database
  sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$user'" | grep -q 1 \
    || sudo -u postgres psql -c "CREATE ROLE \"$user\" LOGIN PASSWORD '$pass';"
  sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$db_name'" | grep -q 1 \
    || sudo -u postgres createdb -O "$user" "$db_name"

  # Configure authentication for local connections (trust for cape user)
  local pg_version pg_hba
  pg_version=$(sudo -u postgres psql -tAc "SHOW server_version_num" | head -1)
  pg_hba="/etc/postgresql/${pg_version::2}/main/pg_hba.conf"
  [[ -f $pg_hba ]] || pg_hba="/var/lib/pgsql/data/pg_hba.conf"

  if [[ -f $pg_hba ]]; then
    # Ensure local connections for cape user use peer/md5
    grep -q "^local.*$user" "$pg_hba" || \
      sed -i "/^# TYPE/a local   $db_name    $user                                md5" "$pg_hba"
    systemctl reload postgresql 2>/dev/null || true
  fi
}

db_postgresql_start() {
  local svc
  for svc in postgresql postgresql-16 postgresql-15 postgresql-14 postgresql-13; do
    if systemctl list-unit-files "$svc.service" --no-legend 2>/dev/null | grep -q .; then
      systemctl enable --now "$svc" >/dev/null 2>&1 && return 0
    fi
  done
  warn "PostgreSQL service not found"
  return 1
}

db_postgresql_stop() {
  for svc in postgresql postgresql-16 postgresql-15 postgresql-14 postgresql-13; do
    systemctl disable --now "$svc" 2>/dev/null && return 0
  done
  return 1
}

db_postgresql_status() {
  for svc in postgresql postgresql-16 postgresql-15 postgresql-14 postgresql-13; do
    systemctl is-active --quiet "$svc" && return 0
  done
  return 1
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f db_postgresql_setup db_postgresql_start db_postgresql_stop db_postgresql_status