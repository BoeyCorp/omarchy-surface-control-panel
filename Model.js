.pragma library

// Pure helpers for the Surface panel. No QML types here, so test/model.test.mjs
// can run this file in Node.

var PEN_NAME = "Surface Pen"
var DIAL_NAME = "Surface Dial"

var ACTIONS = [
  { value: "none", label: "Nothing" },
  { value: "screenshot", label: "Screenshot" },
  { value: "region-screenshot", label: "Screenshot of a region" },
  { value: "omarchy-menu", label: "Omarchy menu" },
  { value: "media-play-pause", label: "Play / pause media" },
  { value: "command", label: "Custom command" }
]

var ORIENTATIONS = [
  { value: "0", label: "0°" },
  { value: "1", label: "90°" },
  { value: "2", label: "180°" },
  { value: "3", label: "270°" }
]

// The three top button gestures: config key and label.
var BUTTONS = [
  { key: "click", label: "Click" },
  { key: "double_click", label: "Double click" },
  { key: "hold", label: "Hold" }
]

function actionOptions() {
  return ACTIONS.slice()
}

function orientationOptions() {
  return ORIENTATIONS.slice()
}

function buttons() {
  return BUTTONS.slice()
}

// Dropdown options for `pen.output`. A configured monitor that is not
// connected stays in the list, so the dropdown never shows a blank value.
// `emptyLabel` names the empty value: "All monitors" for the pen. For touch,
// the empty value lets Hyprland pick the monitor of the touchscreen.
function monitorOptions(monitors, current, emptyLabel) {
  var options = [{ value: "", label: emptyLabel || "All monitors" }]
  var list = monitors || []
  var found = current === "" || current === undefined || current === null
  for (var i = 0; i < list.length; i++) {
    var m = list[i]
    if (!m || !m.name) continue
    if (m.name === current) found = true
    var size = m.width && m.height ? " (" + m.width + "×" + m.height + ")" : ""
    options.push({ value: m.name, label: m.name + size })
  }
  if (!found) options.push({ value: String(current), label: current + " (not connected)" })
  return options
}

// Combine the daemon's input devices (the accessory is awake and its HID
// device exists) with BlueZ data (paired, battery). `btDevices` holds plain
// objects or Quickshell BluetoothDevice objects.
function accessoryState(kind, inputDevices, btDevices) {
  var name = kind === "dial" ? DIAL_NAME : PEN_NAME
  var awake = false
  var inputs = inputDevices || []
  for (var i = 0; i < inputs.length; i++)
    if (inputs[i] && inputs[i].kind === kind) awake = true

  var bt = null
  var list = btDevices || []
  for (var j = 0; j < list.length; j++) {
    var d = list[j]
    if (d && String(d.name || "").indexOf(name) === 0 && (d.paired || d.bonded)) {
      bt = d
      break
    }
  }
  var battery = bt && bt.batteryAvailable ? Math.round(Number(bt.battery) * 100) : -1
  return {
    kind: kind,
    name: name,
    paired: bt !== null,
    awake: awake || !!(bt && bt.connected),
    battery: battery
  }
}

function stateText(state) {
  if (!state.paired && !state.awake) return "Not paired"
  var text = state.awake ? "Connected" : "Asleep"
  if (state.battery >= 0) text += " · " + state.battery + "%"
  return text
}

function isLow(state, threshold) {
  return state.battery >= 0 && state.battery <= threshold
}

function heroMeta(daemonReady, pen, dial) {
  if (!daemonReady) return "surfaced is not running"
  return "Pen " + shortState(pen) + " · Dial " + shortState(dial)
}

function shortState(state) {
  if (!state.paired && !state.awake) return "not paired"
  if (state.battery >= 0) return state.battery + "%"
  return state.awake ? "connected" : "asleep"
}

function tooltip(daemonReady, pen, dial) {
  return "Surface — " + heroMeta(daemonReady, pen, dial)
}

// The value to show for a top button: a gesture whose action the user just
// set to "command" shows "command" before the command text is saved.
function buttonValue(config, key, editingCommand) {
  if (editingCommand) return "command"
  var pen = config && config.pen ? config.pen : null
  var button = pen && pen.top_button ? pen.top_button[key] : null
  return button ? String(button.action) : "none"
}

function buttonCommand(config, key) {
  var pen = config && config.pen ? config.pen : null
  var button = pen && pen.top_button ? pen.top_button[key] : null
  return button ? String(button.command || "") : ""
}

// Center of item `index` on the Dial menu ring, relative to the ring center.
// Item 0 is at the top, and the items go clockwise, as the Dial turns.
function menuPoint(index, count, radius) {
  var n = Math.max(1, count)
  var angle = (index / n) * 2 * Math.PI - Math.PI / 2
  return { x: radius * Math.cos(angle), y: radius * Math.sin(angle) }
}

// Top-left corner of the ring, so that its center is at the pointer but all
// of the ring stays on the screen. Without a pointer, center it.
function ringOrigin(pointer, size, screenWidth, screenHeight, margin) {
  function place(center, span) {
    var low = margin
    var high = span - size - margin
    if (high < low) return Math.round((span - size) / 2)
    return Math.round(Math.max(low, Math.min(high, center - size / 2)))
  }
  if (!pointer) return { x: place(screenWidth / 2, screenWidth), y: place(screenHeight / 2, screenHeight) }
  return { x: place(Number(pointer.x), screenWidth), y: place(Number(pointer.y), screenHeight) }
}

// The Dial modes, in the same order as DialMode::ALL in the daemon. The
// labels and icons match DialMode::label and DialMode::icon.
var DIAL_MODES = [
  { id: "volume", label: "Volume", icon: "\u{f057e}", hint: "Turn: volume. Press: mute." },
  { id: "brightness", label: "Brightness", icon: "\u{f00e0}", hint: "Turn: brightness of the focused monitor." },
  { id: "scroll", label: "Scroll", icon: "\u{f037d}", hint: "Turn: scroll. Clockwise scrolls down." },
  { id: "zoom", label: "Zoom", icon: "\u{f0349}", hint: "Turn: screen zoom. Press: reset." },
  { id: "workspace", label: "Workspace", icon: "\u{f056e}", hint: "Turn: next or previous workspace." },
  { id: "media", label: "Media", icon: "\u{f075a}", hint: "Turn: next or previous track. Press: play / pause." },
  { id: "undo-redo", label: "Undo / redo", icon: "\u{f054c}", hint: "Clockwise: redo. Counterclockwise: undo." },
  { id: "custom", label: "Custom", icon: "\u{f0493}", hint: "Your commands (see below)." }
]

var HOLD_TIMES = [
  { value: "0", label: "Off" },
  { value: "300", label: "0.3 s" },
  { value: "400", label: "0.4 s" },
  { value: "500", label: "0.5 s" },
  { value: "700", label: "0.7 s" },
  { value: "1000", label: "1 s" }
]

function dialModeInfo(id) {
  for (var i = 0; i < DIAL_MODES.length; i++)
    if (DIAL_MODES[i].id === id) return DIAL_MODES[i]
  return { id: String(id), label: String(id), icon: "", hint: "" }
}

// One row for each mode: the modes in use first, in their order, then the
// other modes in the default order.
function dialModeRows(modes) {
  var list = modes || []
  var rows = []
  for (var i = 0; i < list.length; i++) {
    var info = dialModeInfo(list[i])
    rows.push({ id: info.id, label: info.label, icon: info.icon, hint: info.hint, enabled: true, position: i, count: list.length })
  }
  for (var j = 0; j < DIAL_MODES.length; j++) {
    if (list.indexOf(DIAL_MODES[j].id) !== -1) continue
    var m = DIAL_MODES[j]
    rows.push({ id: m.id, label: m.label, icon: m.icon, hint: m.hint, enabled: false, position: -1, count: list.length })
  }
  return rows
}

// Turn a mode on (append it) or off. The last mode cannot go off: the
// daemon needs at least one. Returns null if nothing changes.
function toggleDialMode(modes, id) {
  var list = (modes || []).slice()
  var index = list.indexOf(id)
  if (index === -1) {
    list.push(id)
    return list
  }
  if (list.length <= 1) return null
  list.splice(index, 1)
  return list
}

// Move a mode one place up (-1) or down (+1). Returns null at an end.
function moveDialMode(modes, id, delta) {
  var list = (modes || []).slice()
  var index = list.indexOf(id)
  var target = index + delta
  if (index === -1 || target < 0 || target >= list.length) return null
  list.splice(index, 1)
  list.splice(target, 0, id)
  return list
}

function dialModeOptions(modes) {
  return (modes || []).map(function(id) { return { value: id, label: dialModeInfo(id).label } })
}

// The custom mode needs at least one command before it can go on.
function customHasCommand(config) {
  var custom = config && config.dial && config.dial.custom ? config.dial.custom : null
  if (!custom) return false
  return [custom.clockwise, custom.counterclockwise, custom.press].some(function(c) {
    return String(c || "").trim() !== ""
  })
}

function dialStateText(dial) {
  if (!dial) return "Unknown"
  if (dial.error) return String(dial.error)
  if (!dial.connected) return "Asleep. Turn the Dial to wake it."
  return dial.haptics_available ? "Connected" : "Connected, no haptics (check the udev rule)"
}

// Hold time options. A value from a hand edit stays in the list.
function holdOptions(current) {
  var options = HOLD_TIMES.slice()
  var value = String(current)
  if (!options.some(function(o) { return o.value === value }))
    options.push({ value: value, label: value + " ms" })
  return options
}

function allDialModeOptions() {
  return DIAL_MODES.map(function(m) { return { value: m.id, label: m.label } })
}

function hasAppRule(rules, cls) {
  var key = String(cls || "").trim().toLowerCase()
  return (rules || []).some(function(r) { return String(r.class).trim().toLowerCase() === key })
}

// Add a rule. Returns null if the class is empty or already has a rule.
function addAppRule(rules, cls, mode) {
  var name = String(cls || "").trim()
  if (name === "" || hasAppRule(rules, name)) return null
  return (rules || []).concat([{ class: name, mode: mode }])
}

function removeAppRule(rules, index) {
  var list = (rules || []).slice()
  if (index < 0 || index >= list.length) return null
  list.splice(index, 1)
  return list
}

function setAppRuleMode(rules, index, mode) {
  var list = (rules || []).map(function(r) { return { class: r.class, mode: r.mode } })
  if (index < 0 || index >= list.length || list[index].mode === mode) return null
  list[index].mode = mode
  return list
}

// The status line for app modes, for example "Scroll, from the rule for firefox".
function appModeText(dial) {
  if (!dial || !dial.app_mode) return ""
  return dialModeInfo(dial.app_mode).label + ", from the rule for " + dial.window_class
}

var TOUCH_HELPER = "/usr/lib/omarchy-surface/surface-iptsd-helper"

// The pkexec command that applies `settings` with one key flipped. The
// arguments match helper_args in surface-core/src/touch.rs.
function touchCommand(settings, key) {
  var next = {
    touchscreen: settings.touchscreen !== false,
    disable_on_palm: settings.disable_on_palm === true,
    disable_on_stylus: settings.disable_on_stylus === true
  }
  next[key] = !next[key]
  function on(b) { return b ? "on" : "off" }
  return ["pkexec", TOUCH_HELPER, "set",
    "--touchscreen", on(next.touchscreen),
    "--palm", on(next.disable_on_palm),
    "--stylus", on(next.disable_on_stylus)]
}

// Why the touch toggles cannot work, or "" if they can.
function touchProblem(touch) {
  if (!touch) return "Reading the touchscreen state…"
  if (!touch.iptsd_installed) return "iptsd is not installed, so these settings have no effect. Install it from the linux-surface repository."
  if (!touch.helper_installed) return "The helper " + touch.helper + " is not installed. Install the omarchy-surface package."
  if (!touch.iptsd_running) return "iptsd is not running. The settings start when iptsd starts."
  return ""
}

// pkexec exit codes: 126 = the password dialog was canceled, 127 = not authorized.
function touchExitText(code) {
  if (code === 0) return ""
  if (code === 126 || code === 127) return "Not changed: the password dialog was canceled or the password was wrong."
  return "The helper failed (exit code " + code + "). Run `omarchy-surface touch` in a terminal for details."
}

// Item spacing in the arc layout, as in the Windows on-screen Dial menu. If
// the items do not fit, they move closer, down to ARC_MIN_STEP.
var ARC_STEP = 34
var ARC_MIN_STEP = 24

// The largest part of a circle (radius `r` around cx, cy) that stays at least
// `m` inside the screen. Sampled at each degree. Returns {start, length} in
// degrees, or length 360 if all of the circle is inside.
function visibleArc(cx, cy, r, w, h, m) {
  var inside = []
  var all = true
  for (var d = 0; d < 360; d++) {
    var a = d * Math.PI / 180
    var x = cx + r * Math.cos(a)
    var y = cy + r * Math.sin(a)
    var ok = x >= m && x <= w - m && y >= m && y <= h - m
    inside.push(ok)
    if (!ok) all = false
  }
  if (all) return { start: -90, length: 360 }
  // Start the scan after a point that is outside, so a run never wraps.
  var first = inside.indexOf(false)
  var best = { start: 0, length: -1 }
  var runStart = -1
  for (var k = 1; k <= 360; k++) {
    var deg = (first + k) % 360
    if (inside[deg]) {
      if (runStart < 0) runStart = first + k
    } else if (runStart >= 0) {
      // The run covers runStart .. first+k-1: its span is the count - 1.
      var length = first + k - 1 - runStart
      if (length > best.length) best = { start: runStart, length: length }
      runStart = -1
    }
  }
  return best
}

// Where and how to draw the Dial menu. If the full ring fits at the
// pointer, the items fill the ring. If not (the pointer is near an edge),
// the disc stays centered on the pointer and the items sit on an arc that
// faces the center of the screen. If the arc does not fit, the disc moves
// toward the screen center until it does. Angles are in degrees: 0 is to the
// right, and they increase clockwise (screen coordinates).
// `iconRadius` is the radius of the icon circle, and `iconMargin` the space
// that an icon needs from the screen edge.
// Returns {cx, cy, arc, start, step, facing}: the disc center, the layout,
// the angle of item 0, the angle between items, and the direction of the
// visible side (the middle of the items).
function menuLayout(pointer, ringSize, screenWidth, screenHeight, margin, count, iconRadius, iconMargin) {
  var n = Math.max(1, count)
  var origin = ringOrigin(pointer, ringSize, screenWidth, screenHeight, margin)
  var cx = origin.x + ringSize / 2
  var cy = origin.y + ringSize / 2
  var fits = !pointer || (Math.abs(cx - Number(pointer.x)) < 1 && Math.abs(cy - Number(pointer.y)) < 1)
  if (fits) return { cx: cx, cy: cy, arc: false, start: -90, step: 360 / n, facing: -90 }

  var r = iconRadius || ringSize / 3
  var m = iconMargin || 0
  var px = Math.max(0, Math.min(screenWidth, Number(pointer.x)))
  var py = Math.max(0, Math.min(screenHeight, Number(pointer.y)))
  var need = (n - 1) * ARC_MIN_STEP
  cx = px
  cy = py
  var visible = visibleArc(cx, cy, r, screenWidth, screenHeight, m)
  // Move toward the screen center in small steps until the items fit.
  var dx = screenWidth / 2 - px
  var dy = screenHeight / 2 - py
  var distance = Math.sqrt(dx * dx + dy * dy)
  var moved = 0
  while (visible.length < need && moved < distance) {
    moved = Math.min(distance, moved + 4)
    cx = px + dx * moved / distance
    cy = py + dy * moved / distance
    visible = visibleArc(cx, cy, r, screenWidth, screenHeight, m)
  }
  if (visible.length >= 360) return { cx: cx, cy: cy, arc: false, start: -90, step: 360 / n, facing: -90 }

  var step = n > 1 ? Math.min(ARC_STEP, visible.length / (n - 1)) : 0
  var start = visible.start + (visible.length - (n - 1) * step) / 2
  return { cx: cx, cy: cy, arc: true, start: start, step: step, facing: start + (n - 1) * step / 2 }
}

function layoutAngle(layout, index) {
  return layout.start + index * layout.step
}

// Center of item `index` relative to the disc center.
function layoutPoint(layout, index, radius) {
  var a = layoutAngle(layout, index) * Math.PI / 180
  return { x: radius * Math.cos(a), y: radius * Math.sin(a) }
}

// The daemon is missing or stopped. `installed`: the surfaced binary exists.
function daemonProblem(installed) {
  return installed
    ? "surfaced is not running. Start it here, or run: systemctl --user enable --now surfaced"
    : "The surfaced daemon is not installed. Install the AUR package omarchy-surface."
}

function daemonFixCommand(installed) {
  return installed
    ? ["systemctl", "--user", "enable", "--now", "surfaced.service"]
    : ["omarchy-launch-floating-terminal-with-presentation", "omarchy-pkg-aur-add", "omarchy-surface"]
}
