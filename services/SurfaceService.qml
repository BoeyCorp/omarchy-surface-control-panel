import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import qs.Commons
import "../model/SurfaceModel.js" as Model

// Surface accessories for the whole panel: the surfaced client (one socket,
// live events, no polling), Pen and Dial state from BlueZ, every setting that
// the Studio tab changes, the accessory list, device information, and the
// low-battery warnings. Replaces the boeycorp.surface plugin.
Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../i18n") }

  // Warn (once per drop) when the Pen or the Dial is at or below this level.
  property int lowBattery: 20
  readonly property string scriptDir: decodeURIComponent(String(Qt.resolvedUrl("../scripts")).replace(/^file:\/\//, ""))
  // Builds and installs the daemon package from this plugin's own files.
  readonly property string installScript: decodeURIComponent(String(Qt.resolvedUrl("../packaging/install-local.sh")).replace(/^file:\/\//, ""))

  // The Studio page to show (device | pen | dial | touch | scratchpad).
  property string studioPage: "device"
  signal studioRequested(string page)

  function showStudio(page) {
    if (page) root.studioPage = String(page)
    root.studioRequested(root.studioPage)
  }

  // ---------------------------------------------------------------- daemon
  readonly property alias daemon: client

  SurfaceDaemon {
    id: client
    // This client also feeds the on-screen Dial menu (ui/DialOverlay.qml).
    overlay: true
    onReadyChanged: if (ready) root.refreshTouch()
  }

  readonly property var config: client.config
  readonly property bool configReady: client.ready && config !== null && config.pen !== undefined
  readonly property bool dialReady: configReady && config.dial !== undefined

  // False if the surfaced binary is missing (the omarchy-surface package).
  property bool daemonInstalled: true

  Process {
    id: installCheck
    command: ["sh", "-c", "command -v surfaced"]
    onExited: function(exitCode) { root.daemonInstalled = exitCode === 0 }
  }

  onConfigReadyChanged: if (!client.connected) installCheck.running = true
  Component.onCompleted: installCheck.running = true

  // Install the package in a terminal (it asks for a password), or start the
  // installed user service. The panel itself never runs sudo.
  function fixDaemon() {
    Quickshell.execDetached(Model.daemonFixCommand(root.daemonInstalled, root.installScript))
    installRecheck.restart()
  }

  Timer {
    id: installRecheck
    interval: 3000
    onTriggered: installCheck.running = true
  }

  // ------------------------------------------------------- Pen and Dial
  readonly property var btDevices: Bluetooth.devices ? Bluetooth.devices.values : []
  readonly property var pen: Model.accessoryState("pen", null, btDevices)
  readonly property var dial: Model.accessoryState("dial", null, btDevices)

  readonly property bool penConnected: pen.awake
  readonly property int penBattery: pen.battery > 0 ? pen.battery : -1
  // BlueZ only: surfaced keeps the Dial's input device while its link sleeps.
  readonly property bool dialConnected: dial.awake
  readonly property int dialBattery: dial.battery > 0 ? dial.battery : -1
  readonly property bool lowWarning: Model.isLow(pen, lowBattery) || Model.isLow(dial, lowBattery)
  readonly property string statusText: Model.tooltip(client.ready, pen, dial, strings.t)

  // Low-battery notifications: once when a level drops to the threshold,
  // again only after it rose 5 points above it (charging).
  property var lowNotified: ({})

  function checkLow(state) {
    if (!state || state.battery < 0) return
    var key = String(state.kind || "") + ":" + String(state.name || "").toLowerCase()
    var notified = root.lowNotified[key] === true
    if (!notified && state.battery <= root.lowBattery) {
      Quickshell.execDetached(["notify-send", "-a", "Surface Control Panel", "-u", "critical",
        "--", strings.t("notify.batteryLow").arg(Model.sanitizeText(state.name)),
        strings.t("notify.batteryLowBody").arg(I18n.formatNumber(state.battery))])
      var next = Object.assign({}, root.lowNotified)
      next[key] = true
      root.lowNotified = next
    } else if (notified && state.battery > root.lowBattery + 5) {
      var cleared = Object.assign({}, root.lowNotified)
      delete cleared[key]
      root.lowNotified = cleared
    }
  }

  onPenChanged: {
    checkLow(pen)
    markAccessoriesDebounce.restart()
  }
  onDialChanged: {
    checkLow(dial)
    markAccessoriesDebounce.restart()
  }
  onBtDevicesChanged: markAccessoriesDebounce.restart()
  onUpowerDevicesChanged: markAccessoriesDebounce.restart()

  // ------------------------------------------------------------ settings
  function setPen(key, value) { client.set("pen." + key, value) }
  function setDial(key, value) { client.set("dial." + key, value) }
  function setTouchOutput(value) { client.set("touch.output", value) }
  function applyHook() { client.apply() }

  // Gestures whose choice is "command" before the command text is saved:
  // surfaced refuses action "command" with an empty command.
  property var editingCommand: ({})
  // The custom Dial mode was switched on with no command. Show a hint.
  property bool customNeedsCommand: false

  function clearEditing(key) {
    if (!root.editingCommand[key]) return
    var next = Object.assign({}, root.editingCommand)
    delete next[key]
    root.editingCommand = next
  }

  // `choice` is a daemon action or a preset id (Model.BUTTON_PRESETS).
  function setButtonChoice(key, choice) {
    var preset = Model.presetCommand(choice)
    if (preset !== "") {
      clearEditing(key)
      client.set("pen.top_button." + key + ".command", preset, function(result, error) {
        if (!error) client.set("pen.top_button." + key + ".action", "command")
      })
      return
    }
    if (choice === "command") {
      var next = Object.assign({}, root.editingCommand)
      next[key] = true
      root.editingCommand = next
      return
    }
    clearEditing(key)
    client.set("pen.top_button." + key + ".action", choice)
  }

  function setButtonCommand(key, command) {
    var text = String(command || "").trim()
    if (text === "") return
    client.set("pen.top_button." + key + ".command", text, function(result, error) {
      if (error) return
      client.set("pen.top_button." + key + ".action", "command")
      root.clearEditing(key)
    })
  }

  function setDialMode(id) {
    client.call("dial-mode", { mode: id }, function(result, error) {
      if (error) client.lastError = error
      else client.dial = result
    })
  }

  function testHaptic() {
    client.call("test-haptic", {}, function(result, error) { if (error) client.lastError = error })
  }

  function toggleDialMode(id) {
    if (!root.dialReady) return
    var enabling = config.dial.modes.indexOf(id) === -1
    if (enabling && id === "custom" && !Model.customHasCommand(config)) {
      root.customNeedsCommand = true
      return
    }
    var next = Model.toggleDialMode(config.dial.modes, id)
    if (next) setDial("modes", next)
  }

  function moveDialMode(id, delta) {
    if (!root.dialReady) return
    var next = Model.moveDialMode(config.dial.modes, id, delta)
    if (next) setDial("modes", next)
  }

  function setAppRules(next) {
    if (next) setDial("app_rules", next)
  }

  function addAppRule(cls) {
    if (!root.dialReady) return
    var mode = client.dial ? String(client.dial.mode) : config.dial.modes[0]
    setAppRules(Model.addAppRule(config.dial.app_rules, cls, mode))
  }

  function setCustomCommand(key, text) {
    client.set("dial.custom." + key, String(text || "").trim(), function(result, error) {
      if (error || !root.customNeedsCommand || !Model.customHasCommand(root.config)) return
      root.customNeedsCommand = false
      root.toggleDialMode("custom")
    })
  }

  // --------------------------------------------------------------- touch
  // The `touch` answer from surfaced. Changes go through pkexec and the helper.
  property var touch: null
  property bool touchBusy: false
  property string touchError: ""
  readonly property string touchProblem: Model.touchProblem(touch, strings.t)
  readonly property bool touchUsable: touch !== null && touch.iptsd_installed === true && touch.helper_installed === true

  function refreshTouch() {
    client.call("touch", {}, function(result, error) {
      if (!error) root.touch = result
    })
  }

  function setTouch(key) {
    if (root.touchBusy || !root.touchUsable) return
    var cmd = Model.touchCommand(root.touch && root.touch.settings, key)
    if (!cmd) return
    root.touchError = ""
    root.touchBusy = true
    touchProc.command = cmd
    touchProc.running = true
  }

  Process {
    id: touchProc
    onExited: function(exitCode) {
      root.touchBusy = false
      root.touchError = Model.touchExitText(exitCode, strings.t)
      root.refreshTouch()
    }
  }

  // --------------------------------------------------------- accessories
  // Time (ms) of the last battery change for each accessory key.
  property var accessorySeen: ({})
  property double nowMs: Date.now()

  readonly property var upowerDevices: UPower.devices ? UPower.devices.values : []
  readonly property var accessories: Model.accessoryList(upowerDevices, btDevices, accessorySeen, null, accessoryIds)

  // Bluetooth product IDs by address, for the exact model of each drawing.
  // BlueZ keeps them for paired devices, so each address needs one query.
  property var accessoryIds: ({})
  property var accessoryIdsTried: ({})

  function refreshAccessoryIds() {
    if (idsProc.running) return
    var addresses = Model.accessoryAddressesToQuery(root.btDevices, root.accessoryIds, root.accessoryIdsTried)
    if (addresses.length === 0) return
    idsProc.pendingAddresses = addresses.slice()
    idsProc.command = ["python3", root.scriptDir + "/accessory_models.py"].concat(addresses)
    idsProc.running = true
  }

  Process {
    id: idsProc
    property string buf: ""
    property var pendingAddresses: []
    stdout: SplitParser { splitMarker: ""; onRead: function(chunk) { idsProc.buf += chunk } }
    onStarted: buf = ""
    onExited: function(exitCode) {
      if (exitCode === 0) {
        try { root.accessoryIds = Object.assign({}, root.accessoryIds, JSON.parse(buf)) } catch (e) {}
        var tried = Object.assign({}, root.accessoryIdsTried)
        for (var i = 0; i < idsProc.pendingAddresses.length; i++) tried[idsProc.pendingAddresses[i]] = true
        root.accessoryIdsTried = tried
      }
      idsProc.pendingAddresses = []
      buf = ""
    }
  }

  Timer {
    id: markAccessoriesDebounce
    interval: 250
    repeat: false
    onTriggered: root.markAccessories()
  }

  // Record when each level changes; Model.accessoryList reads the map.
  function markAccessories() {
    var list = Model.accessoryList(root.upowerDevices, root.btDevices, null, null, root.accessoryIds)
    var next = Object.assign({}, root.accessorySeen)
    var changed = false
    for (var i = 0; i < list.length; i++) {
      var stamp = list[i].key + "@" + list[i].battery
      // The last level by name: a pen moves from UPower to BlueZ when its
      // link sleeps.
      if (list[i].battery >= 0) {
        var bKey = "battery:" + list[i].name.toLowerCase()
        if (next[bKey] !== list[i].battery) {
          next[bKey] = list[i].battery
          changed = true
        }
      }
      if (next["level:" + list[i].key] !== stamp) {
        next["level:" + list[i].key] = stamp
        next[list[i].key] = Date.now()
        changed = true
      }
    }
    if (changed) root.accessorySeen = next
    root.nowMs = Date.now()
    root.refreshAccessoryIds()
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.markAccessories()
  }

  // ------------------------------------------------ device and display
  // The laptop battery now, for example "80% · charging" or "62% · 3 h 10 min left".
  readonly property var laptopBattery: UPower.displayDevice
  readonly property string batteryText: {
    var d = root.laptopBattery
    if (!d || !d.isPresent) return ""
    var text = Math.round(Number(d.percentage || 0) * 100) + "%"
    if (!UPower.onBattery) return text + " · on AC power"
    var secs = Number(d.timeToEmpty || 0)
    if (secs > 0) {
      // Whole minutes first, so 3599 s is "1 h 0 min", not "0 h 60 min".
      var mins = Math.round(secs / 60)
      text += " · " + Math.floor(mins / 60) + " h " + (mins % 60) + " min left"
    }
    return text
  }

  property var deviceInfo: null
  property bool powerBusy: false
  property string powerError: ""
  readonly property string powerProfile: deviceInfo && deviceInfo.power ? Model.powerProfileValue(deviceInfo.power.profile) : ""

  function refreshDeviceInfo() {
    if (!deviceProc.running) deviceProc.running = true
    root.requestDisplayList()
  }

  Process {
    id: deviceProc
    property string buf: ""
    command: ["python3", root.scriptDir + "/device_info.py"]
    stdout: SplitParser { splitMarker: ""; onRead: function(chunk) { deviceProc.buf += chunk } }
    onStarted: buf = ""
    onExited: {
      try { root.deviceInfo = JSON.parse(buf) } catch (e) {}
      buf = ""
    }
  }

  // TLP needs root to change the profile, so ask through pkexec.
  function setPowerProfile(profile) {
    if (root.powerBusy || !root.deviceInfo || !root.deviceInfo.power || !root.deviceInfo.power.tlp) return
    root.powerBusy = true
    root.powerError = ""
    // Only the 3 profiles: pkexec runs tlp as root, and tlp has other
    // subcommands (setcharge, discharge, ...).
    var value = String(profile)
    if (!Model.POWER_PROFILES.some(function(p) { return p.value === value })) {
      root.powerBusy = false
      return
    }
    powerProc.command = ["pkexec", "tlp", value]
    powerProc.running = true
  }

  Process {
    id: powerProc
    onExited: function(exitCode) {
      root.powerBusy = false
      root.powerError = exitCode === 0 ? "" : (exitCode === 126 || exitCode === 127
        ? strings.t("surface.passwordCanceled")
        : strings.t("surface.tlpFailed").arg(exitCode))
      root.refreshDeviceInfo()
    }
  }

  // Refresh rate of the Surface screen (the panel's target monitor).
  property string displayMonitor: "eDP-1"
  property var displayInfo: null
  property bool displayBusy: false
  property bool displayRefreshQueued: false
  property string displayError: ""
  readonly property var refreshChoices: displayInfo
    ? Model.refreshOptions(displayInfo.availableModes, displayInfo.width, displayInfo.height) : []
  readonly property string refreshValue: displayInfo ? Number(displayInfo.refresh).toFixed(2) : ""

  function applyDisplayInfo(obj) {
    if (!obj || typeof obj !== "object") return false
    var info = (obj.monitor && typeof obj.monitor === "object") ? obj.monitor : obj
    if (info.width !== undefined && info.height !== undefined && info.refresh !== undefined) {
      root.displayInfo = info
      return true
    }
    return false
  }

  function requestDisplayList() {
    if (displayProc.running) {
      root.displayRefreshQueued = true
      return
    }
    root.displayRefreshQueued = false
    displayProc.command = ["python3", root.scriptDir + "/display_mode.py", "list", root.displayMonitor]
    displayProc.running = true
  }

  Process {
    id: displayProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(chunk) { displayProc.buf += chunk } }
    onStarted: buf = ""
    onExited: function(code) {
      try {
        var d = JSON.parse(buf)
        if (d && d.error) {
          root.displayError = String(d.error)
        } else if (d && !d.error) {
          root.displayInfo = d
          root.displayError = ""
        }
      } catch (e) {
        if (code !== 0) root.displayError = strings.t("surface.displayReadFailed")
      }
      buf = ""
      if (root.displayRefreshQueued) {
        root.requestDisplayList()
      } else {
        root.displayBusy = false
      }
    }
  }

  function setRefreshRate(hz) {
    if (root.displayBusy) return
    root.displayError = ""
    root.displayBusy = true
    setRefreshProc.command = ["python3", root.scriptDir + "/display_mode.py", "set", root.displayMonitor, String(hz)]
    setRefreshProc.running = true
  }

  Process {
    id: setRefreshProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(chunk) { setRefreshProc.buf += chunk } }
    onStarted: buf = ""
    onExited: function(code) {
      var msg = null
      try { msg = JSON.parse(buf) } catch (e) {}
      buf = ""
      if (code !== 0 || (msg && msg.error)) {
        root.displayError = String((msg && (msg.error || msg.result)) || strings.t("surface.refreshRateFailed"))
      } else {
        root.displayError = ""
      }
      if (root.applyDisplayInfo(msg)) {
        root.displayBusy = false
      } else {
        root.requestDisplayList()
      }
    }
  }

  // ------------------------------------------------ pen feel (calibration)
  // How the panel's Scratchpad turns pressure and tilt into a line width
  // (SurfaceModel.pressureWidth and tiltWidth). The Scratchpad curves set them;
  // pen-feel.json keeps them. They change only the panel's own drawing:
  // Hyprland has no pressure curve for other apps.
  property real penFirmness: 1.0       // 0.4 (soft) .. 4 (firm)
  property real penMinWidth: 0.1       // the lightest line, 0.02 .. 0.6 of the width
  property real penTiltShade: 2.0      // 0 = tilt off .. 5 (the flat pen draws 1 + shade wide)
  property real penTiltStartAngle: 40  // degrees of lean where the shading starts (a writing grip leans about 40-45)
  property real penTiltFullAngle: 70   // degrees of lean for the full shade

  function setPenFeel(key, value) {
    var v = Number(value)
    if (!isFinite(v)) return
    if (key === "firmness") root.penFirmness = Math.max(0.4, Math.min(4, v))
    else if (key === "minWidth") root.penMinWidth = Math.max(0.02, Math.min(0.6, v))
    else if (key === "tiltShade") root.penTiltShade = Math.max(0, Math.min(5, v))
    else if (key === "tiltStartAngle") root.penTiltStartAngle = Math.max(0, Math.min(75, v))
    else if (key === "tiltFullAngle") root.penTiltFullAngle = Math.max(20, Math.min(85, v))
    else return
    penFeelSave.restart()
  }

  function resetPenFeel() {
    root.penFirmness = 1.0
    root.penMinWidth = 0.1
    root.penTiltShade = 2.0
    root.penTiltStartAngle = 40
    root.penTiltFullAngle = 70
    penFeelSave.restart()
  }

  function savePenFeelNow() {
    penFeelFile.setText(JSON.stringify({
      firmness: root.penFirmness, minWidth: root.penMinWidth,
      tiltShade: root.penTiltShade, tiltStartAngle: root.penTiltStartAngle, tiltFullAngle: root.penTiltFullAngle
    }, null, 2) + "\n")
  }

  // A slider sends many values: write the file once it stops.
  Timer {
    id: penFeelSave
    interval: 600
    onTriggered: root.savePenFeelNow()
  }

  FileView {
    id: penFeelFile
    path: Quickshell.env("HOME") + "/.config/omarchy/surface-panel/pen-feel.json"
    printErrors: false
    atomicWrites: true
    onLoaded: {
      var d = {}
      try { d = JSON.parse(text()) || {} } catch (e) {}
      var v
      if (d.firmness !== undefined && isFinite(v = Number(d.firmness))) root.penFirmness = Math.max(0.4, Math.min(4, v))
      if (d.minWidth !== undefined && isFinite(v = Number(d.minWidth))) root.penMinWidth = Math.max(0.02, Math.min(0.6, v))
      if (d.tiltShade !== undefined && isFinite(v = Number(d.tiltShade))) root.penTiltShade = Math.max(0, Math.min(5, v))
      if (d.tiltStartAngle !== undefined && isFinite(v = Number(d.tiltStartAngle))) root.penTiltStartAngle = Math.max(0, Math.min(75, v))
      if (d.tiltFullAngle !== undefined && isFinite(v = Number(d.tiltFullAngle))) root.penTiltFullAngle = Math.max(20, Math.min(85, v))
    }
    onSaveFailed: function(error) { console.warn("SurfaceService: failed to save pen-feel.json:", error) }
  }

  // ------------------------------------------------ rotation lock
  // The screen rotation (0 = normal, 1 = 90°, 2 = 180°, 3 = 270°). The pen
  // and touch input turn with it. The chosen rotation is kept in
  // display.json: the panel applies it again when Hyprland reloads its
  // config (which sets the monitor back to normal) and when the shell starts.
  readonly property int rotationValue: displayInfo && displayInfo.transform !== undefined ? Number(displayInfo.transform) : 0
  property int lockedRotation: 0
  property string rotationError: ""
  property bool rotationPending: false

  function setRotation(n) {
    var t = Number(n)
    if (!Number.isInteger(t) || t < 0 || t > 3) return
    if (root.displayBusy && !rotateProc.running) return
    root.lockedRotation = t
    rotationFile.setText(JSON.stringify({ rotation: t }) + "\n")
    root.applyRotation()
  }

  function applyRotation() {
    if (rotateProc.running) {
      root.rotationPending = true
      return
    }
    root.rotationPending = false
    root.displayBusy = true
    rotateProc.command = ["python3", root.scriptDir + "/display_mode.py", "rotate", root.displayMonitor, String(root.lockedRotation)]
    rotateProc.running = true
  }

  Process {
    id: rotateProc
    stdout: StdioCollector { id: rotateOut }
    onExited: function(code) {
      var msg = {}
      try { msg = JSON.parse(rotateOut.text) || {} } catch (e) {}
      root.rotationError = code === 0 ? "" : String(msg.error || msg.result || strings.t("surface.rotationFailed"))
      if (root.rotationPending) {
        root.applyRotation()
        return
      }
      if (root.applyDisplayInfo(msg)) {
        root.displayBusy = false
      } else {
        root.requestDisplayList()
      }
    }
  }

  FileView {
    id: rotationFile
    path: Quickshell.env("HOME") + "/.config/omarchy/surface-panel/display.json"
    printErrors: false
    atomicWrites: true
    onLoaded: {
      var t = 0
      try { t = Number(JSON.parse(text()).rotation) } catch (e) { t = 0 }
      if (!Number.isInteger(t) || t < 0 || t > 3) t = 0
      root.lockedRotation = t
      if (root.lockedRotation !== 0) root.applyRotation()
    }
    onSaveFailed: function(error) { console.warn("SurfaceService: failed to save display.json:", error) }
  }

  Component.onDestruction: {
    if (penFeelSave.running) {
      penFeelSave.stop()
      root.savePenFeelNow()
    }
  }

  // A config reload sets the monitor and the input back to monitors.lua and
  // surface.lua: turn them again, after Hyprland has applied the config.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event.name === "configreloaded" && root.lockedRotation !== 0) rotateAgain.restart()
    }
  }

  Timer {
    id: rotateAgain
    interval: 600
    onTriggered: root.applyRotation()
  }
}
