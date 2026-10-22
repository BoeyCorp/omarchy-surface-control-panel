-- Omarchy Surface Control Panel (boeycorp.surface-panel)
-- Pins the Surface Control Panel window to Workspace 10 on eDP-1 as a regular managed app window.
-- This rule places the window when it first opens. With another "targetWorkspace"
-- setting, the panel moves its window to that workspace each time it opens.
-- The panel is drawn fully opaque, like the shell's own panels, instead of
-- using Omarchy's default 0.985 / 0.96 window opacity.
-- Loaded via: require("default.hypr.require_optional").module("hypr.surface-panel")

o.window({
  class = "^org\\.quickshell$",
  title = "^Omarchy Surface Control Panel$"
}, {
  monitor = "eDP-1",
  workspace = "10 silent",
  tag = "-default-opacity",
  opacity = "1.0 override 1.0 override"
})
