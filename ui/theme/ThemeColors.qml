pragma Singleton
import QtQuick 6.11
import Quickshell
import Quickshell.Io
import qs.Commons

// The named colours of the current Omarchy theme (green, yellow, magenta,
// cyan, orange) for status colours: Teams, tentative, reminders, battery.
// qs.Commons.Color gives only foreground, background, accent, urgent and
// muted. Colours come from theme/colors.toml ("green = ..."), else from the
// terminal palette (color2, color3, color5, color6), else from the fixed
// fallbacks below. A theme switch changes Color.accent or Color.background;
// then this file reads colors.toml again.
Singleton {
  id: root

  property color green: "#9ece6a"
  property color yellow: "#e0af68"
  property color magenta: "#bb9af7"
  property color cyan: "#2ac3de"
  property color orange: "#ff9e64"

  function load(raw) {
    var found = {}
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*(\w+)\s*=\s*\W?(#[0-9a-fA-F]{6,8})/)
      if (m) found[m[1]] = m[2]
    }
    function pick(names, fallback) {
      for (var n = 0; n < names.length; n++)
        if (found[names[n]]) return found[names[n]]
      return fallback
    }
    root.green = pick(["green", "color2"], "#9ece6a")
    root.yellow = pick(["yellow", "color3"], "#e0af68")
    root.magenta = pick(["magenta", "purple", "color5"], "#bb9af7")
    root.cyan = pick(["cyan", "bright_cyan", "color6"], "#2ac3de")
    root.orange = pick(["orange", "bright_yellow", "color11"], "#ff9e64")
  }

  FileView {
    id: colorsFile
    path: Color.currentThemePath + "/colors.toml"
    printErrors: false
    onLoaded: root.load(text())
  }

  Connections {
    target: Color
    function onAccentChanged() { colorsFile.reload() }
    function onBackgroundChanged() { colorsFile.reload() }
  }
}
