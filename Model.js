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
function monitorOptions(monitors, current) {
  var options = [{ value: "", label: "All monitors" }]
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
