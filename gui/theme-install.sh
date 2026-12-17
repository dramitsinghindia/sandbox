#!/usr/bin/env bash
# =============================================================================
# theme-install.sh - CAPEv2 GUI Theme Installer
# Injects the custom enterprise theme into CAPEv2's web interface.
# =============================================================================
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/core.sh"

CAPE_WEB_DIR="${CAPE_WEB_DIR:-/opt/CAPEv2/web}"
THEME_SRC="gui/themes/default/cape-theme.css"
THEME_DEST="$CAPE_WEB_DIR/static/css/cape-theme.css"

install_theme() {
  log "Installing CAPEv2 GUI theme..."

  if [[ ! -f "$THEME_SRC" ]]; then
    die "Theme source not found: $THEME_SRC"
  fi

  mkdir -p "$(dirname "$THEME_DEST")"
  cp "$THEME_SRC" "$THEME_DEST"

  # Inject theme link into CAPE base template (best effort)
  local base_template
  base_template=$(find "$CAPE_WEB_DIR" -name "base.html" -o -name "layout.html" 2>/dev/null | head -1)

  if [[ -n "$base_template" ]] && ! grep -q "cape-theme.css" "$base_template"; then
    # Insert before </head>
    sed -i 's|</head>|<link rel="stylesheet" href="{{ url_for('\''static'\'', filename='\''css/cape-theme.css'\'') }}">\n</head>|' "$base_template"
    log "Theme linked in $base_template"
  else
    warn "Could not auto-link theme. Manually add <link> to CAPE base template:"
    log "  <link rel=\"stylesheet\" href=\"{{ url_for('static', filename='css/cape-theme.css') }}\">"
  fi

  log "CAPEv2 theme installed at $THEME_DEST"
}

export -f install_theme