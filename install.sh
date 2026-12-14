#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="boeycorp.surface-panel"
PLUGINS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
HYPR_MAIN="$HYPR_DIR/hyprland.lua"
HYPR_RULE_DST="$HYPR_DIR/surface-panel.lua"

mkdir -p "$PLUGINS_DIR"
PLUGIN_DST="$PLUGINS_DIR/$PLUGIN_ID"
if [ "$(realpath -m "$PLUGIN_DST")" = "$REPO_DIR" ]; then
  # Installed with `omarchy plugin add`, or already linked: nothing to link.
  echo "[ok] Plugin is at $PLUGIN_DST"
elif [ -e "$PLUGIN_DST" ] && [ ! -L "$PLUGIN_DST" ]; then
  echo "[!!] $PLUGIN_DST is a real folder (from omarchy plugin add). Remove it first:"
  echo "     omarchy plugin remove $PLUGIN_ID"
  exit 1
else
  ln -sfn "$REPO_DIR" "$PLUGIN_DST"
  echo "[ok] Linked $PLUGIN_DST -> $REPO_DIR"
fi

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
# from the omarchy-surface package. packaging/install-local.sh builds it
# from this checkout. Pass --with-daemon to do that now.
chmod +x "$REPO_DIR/packaging/install-local.sh"
PANEL_VERSION="$(sed -n 's/^pkgver=//p' "$REPO_DIR/packaging/PKGBUILD")"
DAEMON_VERSION="$(pacman -Q omarchy-surface 2>/dev/null | awk '{print $2}' | sed 's/-[0-9]*$//')"
if [ "${1:-}" = "--with-daemon" ]; then
  "$REPO_DIR/packaging/install-local.sh"
elif ! command -v surfaced >/dev/null 2>&1; then
  echo "[!!] surfaced is not installed. For the Surface Pen, Dial and touch settings, run:"
  echo "     $REPO_DIR/packaging/install-local.sh"
elif [ -n "$DAEMON_VERSION" ] && [ "$DAEMON_VERSION" != "$PANEL_VERSION" ]; then
  echo "[!!] omarchy-surface $DAEMON_VERSION is installed, and this panel is $PANEL_VERSION. To update it, run:"
  echo "     $REPO_DIR/packaging/install-local.sh"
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
