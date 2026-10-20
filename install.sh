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

chmod +x "$REPO_DIR"/scripts/*.py

# The Studio tab (Surface Pen, Dial, touchscreen) needs the surfaced daemon
# from the omarchy-surface package, built from packaging/PKGBUILD.
if ! command -v surfaced >/dev/null 2>&1; then
  echo "[!!] surfaced is not installed. For the Surface Pen, Dial and touch settings, build the package:"
  echo "     cd $REPO_DIR/packaging && makepkg -si   (or install omarchy-surface from the AUR)"
  echo "     then: systemctl --user enable --now surfaced && omarchy-surface apply"
elif ! systemctl --user is-active --quiet surfaced 2>/dev/null; then
  echo "[!!] surfaced is installed but not running: systemctl --user enable --now surfaced"
fi

# boeycorp.surface is deprecated: this plugin replaces it.
if command -v omarchy-shell >/dev/null 2>&1 && [ -e "$PLUGINS_DIR/boeycorp.surface" ]; then
  omarchy-shell shell setPluginEnabled boeycorp.surface false >/dev/null 2>&1 || true
  echo "[ok] Disabled the deprecated boeycorp.surface plugin (remove it with: omarchy plugin remove boeycorp.surface)"
fi

# Trigger inotifywait on $PLUGINS_DIR so omarchy-shell clears its QML component cache & hot-reloads
touch "$PLUGINS_DIR/.surface-panel-reload" && rm -f "$PLUGINS_DIR/.surface-panel-reload"

if command -v omarchy-shell >/dev/null 2>&1; then
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  echo "[ok] Rescanned and hot-reloaded Omarchy shell plugins"
fi

echo "Done! Enable with: omarchy-shell shell setPluginEnabled $PLUGIN_ID true"
