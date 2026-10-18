-- Omarchy Surface Control Panel (boeycorp.surface-panel)
-- Pins the full-screen Surface Control Panel window to Workspace 10 on eDP-1 by default.
-- Loaded via: require("default.hypr.require_optional").module("hypr.surface-panel")

o.window({
  class = "^org\\.quickshell$",
  title = "^Omarchy Surface Control Panel$"
}, {
  monitor = "eDP-1",
  workspace = "10 silent",
  fullscreen = true,
  decorate = false,
  rounding = 0
})
