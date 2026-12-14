#!/usr/bin/env bash
set -euo pipefail

PLUGIN_ID="boeycorp.surface-panel"
PLUGINS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
HYPR_MAIN="$HYPR_DIR/hyprland.lua"
HYPR_RULE_DST="$HYPR_DIR/surface-panel.lua"

# install.sh makes a symlink. A folder from `omarchy plugin add` is a git
# checkout: remove it with `omarchy plugin remove` instead.
if [ -L "$PLUGINS_DIR/$PLUGIN_ID" ]; then
  rm -f "$PLUGINS_DIR/$PLUGIN_ID"
elif [ -d "$PLUGINS_DIR/$PLUGIN_ID" ]; then
  echo "[!!] $PLUGINS_DIR/$PLUGIN_ID is a git plugin. Remove it with: omarchy plugin remove $PLUGIN_ID"
fi
rm -f "$HYPR_RULE_DST"

# Remove the two lines that install.sh added to hyprland.lua: the comment
# and the require_optional of hypr.surface-panel. The line of the surfaced
# daemon (hypr.surface) stays: `omarchy-surface` owns it.
if [ -f "$HYPR_MAIN" ] && grep -q 'module("hypr.surface-panel")' "$HYPR_MAIN"; then
  sed -i \
    -e '/^-- Surface Touch Control Panel (boeycorp\.surface-panel)$/d' \
    -e '/require("default\.hypr\.require_optional")\.module("hypr\.surface-panel")/d' \
    "$HYPR_MAIN"
  echo "[ok] Removed the hypr.surface-panel line from $HYPR_MAIN"
  if command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null 2>&1 || true
  fi
fi

if command -v omarchy-shell >/dev/null 2>&1; then
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
fi

echo "[ok] Uninstalled $PLUGIN_ID"
