.pragma library

// Pure helpers for the Surface panel. No QML types here, so test/model.test.mjs
// can run this file in Node.

// The text functions take an optional last argument `t`: the panel's
// Translations.t(key, english). Without it, the text stays English (the tests).
// %1, %2, ... in the text take the extra arguments.
function tr(t, key, english) {
  var text = typeof t === "function" ? t(key, english) : english
  for (var i = 3; i < arguments.length; i++)
    text = String(text).split("%" + (i - 2)).join(String(arguments[i]))
  return text
}

// A copy of a list of options with each label translated. `keyOf` gives the
// catalog key of an option.
function trList(t, list, keyOf) {
  return list.map(function(o) {
    var copy = {}
    for (var k in o) copy[k] = o[k]
    copy.label = tr(t, keyOf(o), o.label)
    return copy
  })
}

var PEN_NAME = "Surface Pen"
var DIAL_NAME = "Surface Dial"
// Bluetooth names: "Surface Pen", "Surface Slim Pen", "Surface Slim Pen 2",
// "Surface Dial".
var PEN_RE = /^surface (slim )?pen\b/i
var DIAL_RE = /^surface dial\b/i
// Third-party pens for the Surface (Microsoft Pen Protocol): the tip draws
// through the touchscreen as the Surface Pen does, and the top button
// connects over Bluetooth with names such as "Pen for Surface".
var COMPATIBLE_PEN_RE = /^(?=.*\b(stylus|pen)\b)(?=.*\bsurface\b)/i

// "pen", "dial", or "" for a Bluetooth device name.
function accessoryKind(name) {
  var text = String(name || "")
  if (PEN_RE.test(text) || COMPATIBLE_PEN_RE.test(text)) return "pen"
  if (DIAL_RE.test(text)) return "dial"
  return ""
}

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

function actionOptions(t) {
  return trList(t, ACTIONS, function(o) { return "surface.action." + o.value })
}

function orientationOptions() {
  return ORIENTATIONS.slice()
}

function buttons(t) {
  return trList(t, BUTTONS, function(o) { return "surface.button." + o.key })
}

// Dropdown options for `pen.output`. A configured monitor that is not
// connected stays in the list, so the dropdown never shows a blank value.
// `emptyLabel` names the empty value: "All monitors" for the pen. For touch,
// the empty value lets Hyprland pick the monitor of the touchscreen.
function monitorOptions(monitors, current, emptyLabel, t) {
  var options = [{ value: "", label: emptyLabel || tr(t, "surface.allMonitors", "All monitors") }]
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
  // An accessory's input device stays after its Bluetooth link sleeps, so
  // surfaced's input devices do not show if it is awake: an accessory is
  // awake while BlueZ has it connected. `inputDevices` is not used.

  // With more than one paired pen, the connected one wins; else the first.
  var bt = null
  var list = btDevices || []
  for (var j = 0; j < list.length; j++) {
    var d = list[j]
    if (!d || accessoryKind(d.name) !== kind || !(d.paired || d.bonded)) continue
    if (d.connected) { bt = d; break }
    if (!bt) bt = d
  }
  var level = bt && bt.connected && bt.batteryAvailable ? Math.round(Number(bt.battery) * 100) : -1
  var battery = level > 0 ? level : -1
  return {
    kind: kind,
    name: bt && bt.name ? String(bt.name) : name,
    paired: bt !== null,
    awake: !!(bt && bt.connected),
    battery: battery
  }
}

function stateText(state, t) {
  if (!state.paired && !state.awake) return tr(t, "surface.notPaired", "Not paired")
  var text = state.awake ? tr(t, "surface.connected", "Connected") : tr(t, "surface.asleep", "Asleep")
  if (state.battery >= 0) text += " · " + state.battery + "%"
  return text
}

function isLow(state, threshold) {
  return state.battery >= 0 && state.battery <= threshold
}

function heroMeta(daemonReady, pen, dial, t) {
  if (!daemonReady) return tr(t, "surface.daemonNotRunning", "surfaced is not running")
  return tr(t, "surface.heroMeta", "Pen %1 · Dial %2", shortState(pen, t), shortState(dial, t))
}

function shortState(state, t) {
  if (!state.paired && !state.awake) return tr(t, "surface.short.notPaired", "not paired")
  if (state.battery >= 0) return state.battery + "%"
  return state.awake ? tr(t, "surface.short.connected", "connected") : tr(t, "surface.short.asleep", "asleep")
}

function tooltip(daemonReady, pen, dial, t) {
  return tr(t, "surface.tooltip", "Surface — %1", heroMeta(daemonReady, pen, dial, t))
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

function dialModeInfo(id, t) {
  for (var i = 0; i < DIAL_MODES.length; i++) {
    var m = DIAL_MODES[i]
    if (m.id === id)
      return { id: m.id, icon: m.icon,
               label: tr(t, "surface.dialMode." + m.id, m.label),
               hint: tr(t, "surface.dialMode." + m.id + ".hint", m.hint) }
  }
  return { id: String(id), label: String(id), icon: "", hint: "" }
}

// One row for each mode: the modes in use first, in their order, then the
// other modes in the default order.
function dialModeRows(modes, t) {
  var list = modes || []
  var rows = []
  for (var i = 0; i < list.length; i++) {
    var info = dialModeInfo(list[i], t)
    rows.push({ id: info.id, label: info.label, icon: info.icon, hint: info.hint, enabled: true, position: i, count: list.length })
  }
  for (var j = 0; j < DIAL_MODES.length; j++) {
    if (list.indexOf(DIAL_MODES[j].id) !== -1) continue
    var m = dialModeInfo(DIAL_MODES[j].id, t)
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

function dialModeOptions(modes, t) {
  return (modes || []).map(function(id) { return { value: id, label: dialModeInfo(id, t).label } })
}

// The custom mode needs at least one command before it can go on.
function customHasCommand(config) {
  var custom = config && config.dial && config.dial.custom ? config.dial.custom : null
  if (!custom) return false
  return [custom.clockwise, custom.counterclockwise, custom.press].some(function(c) {
    return String(c || "").trim() !== ""
  })
}

function dialStateText(dial, t) {
  if (!dial) return tr(t, "surface.unknown", "Unknown")
  if (dial.error) return String(dial.error)
  if (!dial.connected) return tr(t, "surface.dialAsleep", "Asleep. Turn the Dial to wake it.")
  return dial.haptics_available ? tr(t, "surface.connected", "Connected")
    : tr(t, "surface.dialNoHaptics", "Connected, no haptics (check the udev rule)")
}

// Hold time options. A value from a hand edit stays in the list.
function holdOptions(current, t) {
  var options = trList(t, HOLD_TIMES, function(o) { return o.value === "0" ? "surface.off" : "" })
  var value = String(current)
  if (!options.some(function(o) { return o.value === value }))
    options.push({ value: value, label: value + " ms" })
  return options
}

function allDialModeOptions(t) {
  return DIAL_MODES.map(function(m) { return { value: m.id, label: dialModeInfo(m.id, t).label } })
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
function appModeText(dial, t) {
  if (!dial || !dial.app_mode) return ""
  return tr(t, "surface.appModeText", "%1, from the rule for %2", dialModeInfo(dial.app_mode, t).label, dial.window_class)
}

var TOUCH_HELPER = "/usr/lib/omarchy-surface/surface-iptsd-helper"

// The pkexec command that applies `settings` with one key flipped (or set to
// `value` when provided). The arguments match helper_args in
// surface-core/src/touch.rs. Returns null if `settings` or `key` is invalid.
function touchCommand(settings, key, value) {
  if (!settings || typeof settings !== "object") return null
  if (key !== "touchscreen" && key !== "disable_on_palm" && key !== "disable_on_stylus") return null
  var next = {
    touchscreen: settings.touchscreen !== false,
    disable_on_palm: settings.disable_on_palm === true,
    disable_on_stylus: settings.disable_on_stylus === true
  }
  next[key] = value === undefined ? !next[key] : Boolean(value)
  function on(b) { return b ? "on" : "off" }
  return ["pkexec", TOUCH_HELPER, "set",
    "--touchscreen", on(next.touchscreen),
    "--palm", on(next.disable_on_palm),
    "--stylus", on(next.disable_on_stylus)]
}

// Why the touch toggles cannot work, or "" if they can.
function touchProblem(touch, t) {
  if (!touch) return tr(t, "surface.touchReading", "Reading the touchscreen state…")
  if (!touch.iptsd_installed) return tr(t, "surface.iptsdMissing", "iptsd is not installed, so these settings have no effect. Install it from the linux-surface repository.")
  if (!touch.helper_installed) return tr(t, "surface.helperMissing", "The helper %1 is not installed. Install the omarchy-surface package.", touch.helper)
  if (!touch.iptsd_running) return tr(t, "surface.iptsdStopped", "iptsd is not running. The settings start when iptsd starts.")
  return ""
}

// pkexec exit codes: 126 = the password dialog was canceled, 127 = not authorized.
function touchExitText(code, t) {
  if (code === 0) return ""
  if (code === 126 || code === 127) return tr(t, "surface.passwordCanceled", "Not changed: the password dialog was canceled or the password was wrong.")
  return tr(t, "surface.helperFailed", "The helper failed (exit code %1). Run `omarchy-surface touch` in a terminal for details.", code)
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
  if (best.length < 0) return { start: -90, length: 0 }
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
  if (visible.length >= 360 || visible.length <= 0)
    return { cx: cx, cy: cy, arc: false, start: -90, step: 360 / n, facing: -90 }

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
function daemonProblem(installed, t) {
  return installed
    ? tr(t, "surface.daemonStopped", "surfaced is not running. Start it here, or run: systemctl --user enable --now surfaced")
    : tr(t, "surface.daemonMissing", "The surfaced daemon is not installed. Install it here: the panel builds the omarchy-surface package from its own packaging/ folder.")
}

// `installScript`: packaging/install-local.sh in this plugin. It builds the
// package from the plugin's own files and asks for a password in a terminal.
function daemonFixCommand(installed, installScript) {
  return installed
    ? ["systemctl", "--user", "enable", "--now", "surfaced.service"]
    : ["omarchy-launch-floating-terminal-with-presentation", String(installScript)]
}

// ---------------------------------------------------------------------------
// Surface Control Panel additions (Studio tab)
// ---------------------------------------------------------------------------

// Pen button presets that are commands: shown as extra choices next to the
// daemon actions. `command` is stored with action "command".
var SCRATCHPAD_COMMAND = "omarchy-shell boeycorp.surface-panel openStudio scratchpad"
var BUTTON_PRESETS = [
  { value: "preset-scratchpad", label: "Open scratchpad", command: SCRATCHPAD_COMMAND }
]

// The choices for one top-button gesture: the daemon actions, then presets.
// The current value is the preset id when the stored command matches one.
function buttonChoices(t) {
  return trList(t, ACTIONS.concat(BUTTON_PRESETS.map(function(p) { return { value: p.value, label: p.label } })),
                function(o) { return "surface.action." + o.value })
}

function buttonChoiceValue(config, key, editingCommand) {
  var action = buttonValue(config, key, editingCommand)
  if (action !== "command" || editingCommand) return action
  var command = buttonCommand(config, key)
  for (var i = 0; i < BUTTON_PRESETS.length; i++)
    if (BUTTON_PRESETS[i].command === command) return BUTTON_PRESETS[i].value
  return action
}

function presetCommand(value) {
  for (var i = 0; i < BUTTON_PRESETS.length; i++)
    if (BUTTON_PRESETS[i].value === value) return BUTTON_PRESETS[i].command
  return ""
}

// Battery-powered accessories for the Device page: UPower devices that are
// not the laptop battery or the charger, plus paired BlueZ devices that
// report a battery. A BlueZ device with the same name as a UPower device is
// shown once. `seen` maps a key to the time (ms) its level last changed.
// Accessories use the BlueZ state only: their input devices stay after the
// Bluetooth link sleeps. `awake` is not used.
// UPower device types 1 (line power) and 2 (laptop battery) are skipped.
// The drawing (ui/components/AccessoryArt.qml) and the model label for an
// accessory. The Bluetooth product ID decides when it is known (BlueZ
// Modalias, from scripts/accessory_models.py); else the name decides.
var ACCESSORY_IDS = {
  "045E:0921": { art: "pen", model: "Model 1776" },
  "045E:091B": { art: "dial", model: "Model 1866" }
}
var ACCESSORY_NAMES = [
  { match: /slim pen 2/i, art: "slim-pen-2", model: "" },
  { match: /slim pen/i, art: "slim-pen", model: "" },
  { match: /surface pen/i, art: "pen", model: "" },
  { match: COMPATIBLE_PEN_RE, art: "pen", model: "Third-party pen", modelKey: "surface.thirdPartyPen" },
  { match: /dial/i, art: "dial", model: "" },
  { match: /mouse/i, art: "mouse", model: "" },
  { match: /headphones?/i, art: "headphones", model: "" },
  { match: /earbuds?|buds/i, art: "earbuds", model: "" },
  { match: /keyboard/i, art: "keyboard", model: "" }
]

function accessoryArt(name, ids) {
  if (ids && ids.vendor && ids.product) {
    var known = ACCESSORY_IDS[String(ids.vendor).toUpperCase() + ":" + String(ids.product).toUpperCase()]
    if (known) return { art: known.art, model: known.model }
  }
  var text = String(name || "")
  for (var i = 0; i < ACCESSORY_NAMES.length; i++)
    if (ACCESSORY_NAMES[i].match.test(text))
      return { art: ACCESSORY_NAMES[i].art, model: ACCESSORY_NAMES[i].model, modelKey: ACCESSORY_NAMES[i].modelKey || "" }
  return { art: "generic", model: "" }
}

// The drawing for the computer itself, from the DMI product name.
function deviceArt(product) {
  return /laptop studio/i.test(String(product || "")) ? "laptop-studio" : "laptop"
}

// The Studio page with the settings of an accessory drawing ("" for none).
function accessoryPage(art) {
  if (art === "pen" || art === "slim-pen" || art === "slim-pen-2") return "pen"
  if (art === "dial") return "dial"
  return ""
}

// True for a Microsoft Surface accessory: a known Surface product ID, or a
// name that starts with "Surface". The Accessories list shows only these.
function isSurfaceAccessory(name, ids) {
  if (ids && ids.vendor && ids.product
      && ACCESSORY_IDS[String(ids.vendor).toUpperCase() + ":" + String(ids.product).toUpperCase()])
    return true
  return /^surface\b/i.test(String(name || "")) || COMPATIBLE_PEN_RE.test(String(name || ""))
}

// Bluetooth addresses that have no product IDs in `ids` and no try in `tried`.
function accessoryAddressesToQuery(btDevices, ids, tried) {
  var out = []
  var bt = btDevices || []
  for (var i = 0; i < bt.length; i++) {
    var b = bt[i]
    if (!b || !(b.paired || b.bonded) || !b.address) continue
    var address = String(b.address)
    if ((ids && ids[address]) || (tried && tried[address])) continue
    out.push(address)
  }
  return out
}

function _seenBattery(seen, name) {
  if (!seen) return -1
  var raw = seen["battery:" + String(name || "").toLowerCase()]
  return (typeof raw === "number" && isFinite(raw) && raw >= 0) ? raw : -1
}

function accessoryList(upowerDevices, btDevices, seen, awake, ids) {
  var out = []
  var names = {}
  var up = upowerDevices || []
  for (var i = 0; i < up.length; i++) {
    var d = up[i]
    if (!d || d.isLaptopBattery || d.type === 1 || d.type === 2 || d.isPresent === false) continue
    var name = String(d.model || d.nativePath || "Accessory")
    if (!isSurfaceAccessory(name, null)) continue
    var key = "upower:" + String(d.nativePath || name)
    names[name.toLowerCase()] = true
    var upArt = accessoryArt(name, null)
    out.push({ key: key, name: name, source: "UPower", connected: true, address: "",
               art: upArt.art, model: upArt.model, modelKey: upArt.modelKey || "",
               battery: Math.round(Number(d.percentage || 0) * 100), updated: (seen && seen[key]) || 0,
               lastBattery: _seenBattery(seen, name) })
  }
  var bt = btDevices || []
  for (var j = 0; j < bt.length; j++) {
    var b = bt[j]
    if (!b || !(b.paired || b.bonded)) continue
    var btName = String(b.name || b.deviceName || b.address || "Bluetooth device")
    if (names[btName.toLowerCase()]) continue
    var btIds = ids && b.address ? ids[String(b.address)] : null
    if (!isSurfaceAccessory(btName, btIds)) continue
    var btKey = "bt:" + String(b.address || btName)
    var level = b.batteryAvailable ? Math.round(Number(b.battery) * 100) : -1
    var btArt = accessoryArt(btName, btIds)
    // A pen's Bluetooth link (top button, battery) sleeps when idle; the
    // `seen` map keeps the last level, by name.
    out.push({ key: btKey, name: btName, source: "Bluetooth", connected: !!b.connected,
               address: String(b.address || ""), art: btArt.art, model: btArt.model, modelKey: btArt.modelKey || "",
               battery: b.connected && level > 0 ? level : -1, updated: (seen && seen[btKey]) || 0,
               lastBattery: _seenBattery(seen, btName) })
  }
  out.sort(function(a, c) {
    if (a.connected !== c.connected) return a.connected ? -1 : 1
    return a.name.localeCompare(c.name)
  })
  return out
}

// The state on the right of an accessory row: the battery level, else
// "Connected" or "Asleep" (paired, the Bluetooth link is off; a press of a
// button wakes it).
function accessoryStatus(item, t) {
  if (item.battery >= 0) return item.battery + "%"
  return item.connected ? tr(t, "surface.connected", "Connected") : tr(t, "surface.asleep", "Asleep")
}

// "Updated 2 min ago" for an accessory, from the time of the last change.
function updatedText(updatedMs, nowMs, t) {
  if (!updatedMs) return ""
  var minutes = Math.floor((Number(nowMs) - Number(updatedMs)) / 60000)
  if (minutes < 1) return tr(t, "surface.updatedNow", "Updated just now")
  if (minutes < 60) return tr(t, "surface.updatedMinutes", "Updated %1 min ago", minutes)
  var hours = Math.floor(minutes / 60)
  return tr(t, "surface.updatedHours", "Updated %1 h ago", hours)
}

// Strip ASCII control characters and escape markup metacharacters for safe
// passing to external notification or tooltip sinks.
function sanitizeText(text) {
  return String(text === undefined || text === null ? "" : text)
    .replace(/[\x00-\x1f\x7f]/g, "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
}

// Pen pressure curve for the scratchpad. `pressure` is 0..1, `firmness`
// is 0.5 (soft: light pressure draws thick) .. 2.0 (firm). The width stays
// between `minRatio` (default 10%) and 100% of `baseWidth`.
function pressureWidth(baseWidth, pressure, firmness, minRatio) {
  var rawP = (pressure === undefined || pressure === null || pressure === "") ? NaN : Number(pressure)
  var p = isFinite(rawP) ? Math.max(0, Math.min(1, rawP)) : 0.5
  var k = Math.max(0.25, Math.min(4, Number(firmness) || 1))
  var rawLo = (minRatio === undefined || minRatio === null || minRatio === "") ? NaN : Number(minRatio)
  var lo = isFinite(rawLo) ? Math.max(0.02, Math.min(1, rawLo)) : 0.1
  var curved = Math.pow(p, k)
  return (Number(baseWidth) || 0) * (lo + (1 - lo) * curved)
}

// How far the pen leans from upright, in degrees (0 = upright), from the
// tilt on the two axes.
function tiltAngle(tiltX, tiltY) {
  var x = Number(tiltX) || 0
  var y = Number(tiltY) || 0
  return Math.min(90, Math.sqrt(x * x + y * y))
}

// The line width with tilt, as a pencil that shades on its side. Up to
// `startAngle` (default 40 degrees, about the lean of a normal writing grip)
// the width does not change; from there it grows smoothly, and at
// `fullAngle` (default 70) or more the line is `1 + shade` times as wide.
// `shade` 0 turns tilt off.
function tiltWidth(width, tiltDeg, shade, fullAngle, startAngle) {
  var start = startAngle === undefined ? 40 : Math.max(0, Math.min(80, Number(startAngle) || 0))
  var full = Math.max(start + 5, Math.min(90, Number(fullAngle) || 70))
  var t = Math.max(0, Math.min(1, ((Number(tiltDeg) || 0) - start) / (full - start)))
  var s = Math.max(0, Number(shade) || 0)
  // Smoothstep: no sudden jump at either end.
  return Number(width) * (1 + s * t * t * (3 - 2 * t))
}

// Battery health from the full and the design capacity, for example
// {percent: 80, text: "80% of design capacity"}.
function batteryHealth(full, design, t) {
  var f = Number(full)
  var d = Number(design)
  if (!(f > 0) || !(d > 0)) return { percent: -1, text: tr(t, "surface.unknown", "Unknown") }
  var percent = Math.round(f * 100 / d)
  return { percent: percent, text: tr(t, "surface.ofDesignCapacity", "%1% of design capacity", percent) }
}

var POWER_PROFILES = [
  { value: "power-saver", label: "Power saver" },
  { value: "balanced", label: "Balanced" },
  { value: "performance", label: "Performance" }
]

function powerProfiles(t) {
  return trList(t, POWER_PROFILES, function(o) { return "surface.power." + o.value })
}

// TLP reports "performance/AC"; the platform profile may be
// "balanced-performance" or "low-power". Map both to the three choices.
function powerProfileValue(raw) {
  var v = String(raw || "").split("/")[0].trim().toLowerCase()
  if (v === "low-power" || v === "power-saver" || v === "quiet") return "power-saver"
  if (v === "performance") return "performance"
  if (v === "balanced" || v === "balanced-performance") return "balanced"
  return ""
}

// Refresh rate choices from Hyprland's availableModes for the current
// resolution, for example ["2400x1600@120.00Hz", "2400x1600@60.00Hz"] ->
// [{value: "120.00", label: "120 Hz"}, {value: "60.00", label: "60 Hz"}].
function refreshOptions(availableModes, width, height) {
  var out = []
  var seen = {}
  var list = availableModes || []
  for (var i = 0; i < list.length; i++) {
    var m = String(list[i]).match(/^(\d+)x(\d+)@([\d.]+)Hz$/)
    if (!m || Number(m[1]) !== Number(width) || Number(m[2]) !== Number(height)) continue
    if (seen[m[3]]) continue
    seen[m[3]] = true
    out.push({ value: m[3], label: Math.round(Number(m[3])) + " Hz" })
  }
  out.sort(function(a, b) { return Number(b.value) - Number(a.value) })
  return out
}
