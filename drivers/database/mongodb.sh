#!/usr/bin/env bash
# =============================================================================
# mongodb.sh - MongoDB database driver
# =============================================================================
# shellcheck source=../../lib/core.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

# -----------------------------------------------------------------------------
# MongoDB
# -----------------------------------------------------------------------------
db_mongodb_setup() {
  log "Setting up MongoDB"
  db_mongodb_start
  # MongoDB doesn't require explicit DB creation for CAPE (created on first use)
  # But we can create the cape user if auth is enabled
  if grep -q "authorization: enabled" /etc/mongod.conf 2>/dev/null; then
    warn "MongoDB auth enabled - ensure cape user exists"
  fi
}

db_mongodb_start() {
  local svc
  for svc in mongod mongodb; do
    if systemctl list-unit-files "$svc.service" --no-legend 2>/dev/null | grep -q .; then
      systemctl enable --now "$svc" >/dev/null 2>&1 && return 0
    fi
  done
  warn "MongoDB service not found"
  return 1
}

db_mongodb_stop() {
  for svc in mongod mongodb; do
    systemctl disable --now "$svc" 2>/dev/null && return 0
  done
  return 1
}

db_mongodb_status() {
  for svc in mongod mongodb; do
    systemctl is-active --quiet "$svc" && return 0
  done
  return 1
}

# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
export -f db_mongodb_setup db_mongodb_start db_mongodb_stop db_mongodb_status