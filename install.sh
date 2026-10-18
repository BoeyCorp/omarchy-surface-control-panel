#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="boeycorp.surface-panel"
PLUGINS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
HYPR_MAIN="$HYPR_DIR/hyprland.lua"
HYPR_RULE_DST="$HYPR_DIR/surface-panel.lua"

mkdir -p "$PLUGINS_DIR"
ln -sfn "$REPO_DIR" "$PLUGINS_DIR/$PLUGIN_ID"
echo "[ok] Linked $PLUGINS_DIR/$PLUGIN_ID -> $REPO_DIR"

if [ -d "$HYPR_DIR" ]; then
  cp "$REPO_DIR/config/surface-panel.lua" "$HYPR_RULE_DST"
  echo "[ok] Installed Hyprland Workspace 10 rule at $HYPR_RULE_DST"
  if [ -f "$HYPR_MAIN" ] && ! grep -q 'hypr.surface-panel' "$HYPR_MAIN"; then
    printf '\n-- Surface Touch Control Panel (boeycorp.surface-panel)\nrequire("default.hypr.require_optional").module("hypr.surface-panel")\n' >> "$HYPR_MAIN"
    echo "[ok] Added require_optional('hypr.surface-panel') to $HYPR_MAIN"
  fi
  if command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null 2>&1 || true
    echo "[ok] Reloaded Hyprland configuration"
  fi
fi

chmod +x "$REPO_DIR/scripts/m365_calendar.py"

# Trigger inotifywait on $PLUGINS_DIR so omarchy-shell clears its QML component cache & hot-reloads
touch "$PLUGINS_DIR/.surface-panel-reload" && rm -f "$PLUGINS_DIR/.surface-panel-reload"

if command -v omarchy-shell >/dev/null 2>&1; then
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  echo "[ok] Rescanned and hot-reloaded Omarchy shell plugins"
fi

echo "Done! Enable with: omarchy-shell shell setPluginEnabled $PLUGIN_ID true"
