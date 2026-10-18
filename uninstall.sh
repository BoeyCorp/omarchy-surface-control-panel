#!/usr/bin/env bash
set -euo pipefail

PLUGIN_ID="boeycorp.surface-panel"
PLUGINS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"
HYPR_RULE_DST="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/surface-panel.lua"

rm -f "$PLUGINS_DIR/$PLUGIN_ID"
rm -f "$HYPR_RULE_DST"

if command -v omarchy-shell >/dev/null 2>&1; then
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
fi

echo "[ok] Uninstalled $PLUGIN_ID"
