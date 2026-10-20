import QtQuick 6.11
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Surface accessories: a bar icon with a popup that has Pen, Dial, and Touch tabs.
// The surfaced daemon owns the config; this panel reads and changes it over
// the socket API (DaemonClient.qml). Battery levels come from BlueZ.
Panel {
  id: root
  moduleName: "boeycorp.surface"
  ipcTarget: "boeycorp.surface"
  manageIpc: false

  readonly property int lowBattery: Number(setting("lowBattery", 20)) || 20

  readonly property var btDevices: Bluetooth.devices ? Bluetooth.devices.values : []
  readonly property var pen: Model.accessoryState("pen", daemon.devices, btDevices)
  readonly property var dial: Model.accessoryState("dial", daemon.devices, btDevices)
  readonly property var config: daemon.config
  readonly property bool configReady: daemon.ready && config !== null && config.pen !== undefined
  readonly property bool dialReady: configReady && config.dial !== undefined
  readonly property bool lowWarning: Model.isLow(pen, lowBattery) || Model.isLow(dial, lowBattery)

  // Gestures whose action is "command" in the dropdown, before the command
  // text is saved. surfaced refuses action "command" with an empty command.
  property var editingCommand: ({})

  property string tab: "pen"
  readonly property var tabOptions: [{ value: "pen", label: "Pen" }, { value: "dial", label: "Dial" }, { value: "touch", label: "Touch" }]
  readonly property var tabIds: ["pen", "dial", "touch"]

  // False if the surfaced binary is missing (the AUR package is not installed).
  property bool daemonInstalled: true

  // The `touch` answer from surfaced. Changes go through pkexec and the helper.
  property var touch: null
  property bool touchBusy: false
  property string touchError: ""
  readonly property string touchProblem: Model.touchProblem(touch)
  readonly property bool touchUsable: touch !== null && touch.iptsd_installed === true && touch.helper_installed === true
  // The custom Dial mode was switched on with no command. Show a hint.
  property bool customNeedsCommand: false

  // Keyboard cursor over the setting rows of the current tab.
  readonly property var rows: tab === "dial"
    ? ["tab", "dialMode", "dialEnabled", "dialMenu", "dialHaptics", "dialHold"]
    : tab === "touch"
      ? ["tab", "touchOutput", "touchscreen", "disable_on_palm", "disable_on_stylus"]
      : ["tab", "output", "orientation", "leftHanded", "click", "double_click", "hold"]
  property int rowIndex: 0
  property bool cursorActive: false

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function setPen(key, value) {
    daemon.set("pen." + key, value)
  }

  function setDial(key, value) {
    daemon.set("dial." + key, value)
  }

  function switchTab(next) {
    tab = next
    rowIndex = 0
    customNeedsCommand = false
    if (next === "touch") refreshTouch()
  }

  function refreshTouch() {
    daemon.call("touch", {}, function(result, error) {
      if (!error) root.touch = result
    })
  }

  function setTouch(key) {
    if (touchBusy || !touchUsable) return
    touchError = ""
    touchBusy = true
    touchProc.command = Model.touchCommand(touch.settings, key)
    touchProc.running = true
  }

  function toggleDialMode(id) {
    if (!dialReady) return
    var enabling = config.dial.modes.indexOf(id) === -1
    if (enabling && id === "custom" && !Model.customHasCommand(config)) {
      customNeedsCommand = true
      return
    }
    var next = Model.toggleDialMode(config.dial.modes, id)
    if (next) setDial("modes", next)
  }

  function moveDialMode(id, delta) {
    if (!dialReady) return
    var next = Model.moveDialMode(config.dial.modes, id, delta)
    if (next) setDial("modes", next)
  }

  function setAppRules(next) {
    if (next) setDial("app_rules", next)
  }

  function addAppRule(cls) {
    if (!dialReady) return
    var mode = daemon.dial ? String(daemon.dial.mode) : config.dial.modes[0]
    setAppRules(Model.addAppRule(config.dial.app_rules, cls, mode))
  }

  function setCustomCommand(key, text) {
    daemon.set("dial.custom." + key, String(text || "").trim(), function(result, error) {
      if (error || !root.customNeedsCommand || !Model.customHasCommand(root.config)) return
      root.customNeedsCommand = false
      root.toggleDialMode("custom")
    })
  }

  function setButtonAction(key, action) {
    if (action === "command" && Model.buttonCommand(config, key).trim() === "") {
      var next = Object.assign({}, editingCommand)
      next[key] = true
      editingCommand = next
      return
    }
    clearEditing(key)
    daemon.set("pen.top_button." + key + ".action", action)
  }

  function setButtonCommand(key, command) {
    var text = String(command || "").trim()
    if (text === "") return
    daemon.set("pen.top_button." + key + ".command", text, function(result, error) {
      if (error) return
      if (Model.buttonValue(root.config, key, root.editingCommand[key]) === "command")
        daemon.set("pen.top_button." + key + ".action", "command")
      root.clearEditing(key)
    })
  }

  function clearEditing(key) {
    if (!editingCommand[key]) return
    var next = Object.assign({}, editingCommand)
    delete next[key]
    editingCommand = next
  }

  function hasCursor(row) {
    return cursorActive && rows[rowIndex] === row
  }

  function moveCursor(dx, dy) {
    if (!configReady) return
    if (!cursorActive) {
      cursorActive = true
      return
    }
    if (dy !== 0) rowIndex = Math.max(0, Math.min(rows.length - 1, rowIndex + dy))
    if (dx !== 0 && rows[rowIndex] === "tab") {
      var at = tabIds.indexOf(tab)
      switchTab(tabIds[Math.max(0, Math.min(tabIds.length - 1, at + dx))])
      return
    }
    if (dx !== 0 && rows[rowIndex] === "orientation") {
      var value = (Number(config.pen.transform) + dx + 4) % 4
      setPen("transform", value)
    }
  }

  function activateRow() {
    if (!cursorActive || !configReady) return
    var row = rows[rowIndex]
    if (row === "tab") switchTab(tabIds[(tabIds.indexOf(tab) + 1) % tabIds.length])
    else if (row === "touchscreen" || row === "disable_on_palm" || row === "disable_on_stylus") setTouch(row)
    else if (row === "dialMode") dialModeDropdown.open()
    else if (row === "dialHold") holdDropdown.open()
    else if (row === "dialEnabled") setDial("enabled", !config.dial.enabled)
    else if (row === "dialMenu") setDial("menu", !config.dial.menu)
    else if (row === "dialHaptics") setDial("haptics", !config.dial.haptics)
    else if (row === "output") outputDropdown.open()
    else if (row === "touchOutput") touchOutputDropdown.open()
    else if (row === "leftHanded") setPen("left_handed", !config.pen.left_handed)
    else if (row === "orientation") setPen("transform", (Number(config.pen.transform) + 1) % 4)
    else {
      var item = buttonRepeater.itemAt(Model.buttons().findIndex(function(b) { return b.key === row }))
      if (item) item.openDropdown()
    }
  }

  onOpenedChanged: if (opened) {
    cursorActive = false
    rowIndex = 0
    editingCommand = ({})
    customNeedsCommand = false
    touchError = ""
    daemon.refresh()
    if (!daemon.connected) installCheck.running = true
    if (tab === "touch") refreshTouch()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  DaemonClient {
    id: daemon
    onReadyChanged: if (ready && root.tab === "touch") root.refreshTouch()
  }

  Process {
    id: installCheck
    command: ["sh", "-c", "command -v surfaced"]
    onExited: function(exitCode) { root.daemonInstalled = exitCode === 0 }
  }

  // Install the package in a terminal (it asks for a password), or start the
  // installed service. The plugin itself never runs sudo.
  function fixDaemon() {
    var command = Model.daemonFixCommand(daemonInstalled)
    if (!daemonInstalled && bar) bar.run(command.join(" "))
    else Quickshell.execDetached(command)
  }

  Process {
    id: touchProc
    onExited: function(exitCode) {
      root.touchBusy = false
      root.touchError = Model.touchExitText(exitCode)
      root.refreshTouch()
    }
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function pen(): void { root.switchTab("pen"); root.open() }
    function dial(): void { root.switchTab("dial"); root.open() }
    function touch(): void { root.switchTab("touch"); root.open() }
    function status(): string { return Model.tooltip(daemon.ready, root.pen, root.dial) }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰏪"
    tooltipText: Model.tooltip(daemon.ready, root.pen, root.dial)
    onPressed: function(buttonCode) { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(420))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) { root.moveCursor(dx, dy) }
      onActivateRequested: root.activateRow()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r" || t === "R") daemon.refresh()
        else if (t === "1") root.switchTab("pen")
        else if (t === "2") root.switchTab("dial")
        else if (t === "3") root.switchTab("touch")
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          PanelHero {
            id: hero
            width: parent.width
            title: "Surface"
            meta: Model.heroMeta(daemon.ready, root.pen, root.dial)
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                text: "󰏪"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              PanelActionButton {
                iconText: "󰑓"
                tooltipText: "Refresh (R)"
                foreground: hero.foreground
                fontFamily: hero.fontFamily
                onClicked: daemon.refresh()
              }
            }
          }

          // Daemon problems first: nothing below works without surfaced.
          RowLayout {
            visible: !daemon.connected
            width: parent.width
            spacing: Style.space(8)
            Message {
              Layout.fillWidth: true
              text: Model.daemonProblem(root.daemonInstalled)
              color: root.urgent
            }
            PanelActionButton {
              iconText: root.daemonInstalled ? "󰐊" : "󰇚"
              tooltipText: root.daemonInstalled ? "Start surfaced" : "Install omarchy-surface"
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              onClicked: root.fixDaemon()
            }
          }
          Message {
            visible: daemon.apiError !== ""
            text: daemon.apiError
            color: root.urgent
          }
          Message {
            visible: daemon.lastError !== ""
            text: daemon.lastError
            color: root.urgent
          }
          Message {
            visible: daemon.warnings.length > 0
            text: daemon.warnings.join("\n")
            color: root.dim
          }

          RowLayout {
            visible: daemon.ready && daemon.status !== null && daemon.status.hook_installed === false
            width: parent.width
            spacing: Style.space(8)
            Message {
              Layout.fillWidth: true
              text: "Hyprland does not load surface.lua yet, so the settings have no effect."
              color: root.urgent
            }
            PanelActionButton {
              iconText: "󰄬"
              tooltipText: "Add the hook to hyprland.lua"
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              onClicked: daemon.apply()
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(4)
            AccessoryRow { accessory: root.pen; icon: "󰏪" }
            AccessoryRow { accessory: root.dial; icon: "󰐾" }
          }

          PanelSeparator { foreground: root.foreground; visible: root.configReady }

          ButtonGroup {
            visible: root.configReady
            options: root.tabOptions
            value: root.tab
            foreground: root.foreground
            fontFamily: root.fontFamily
            focusable: false
            cursorIndex: root.hasCursor("tab") ? root.tabIds.indexOf(root.tab) : -1
            onChanged: function(v) { root.switchTab(v) }
          }

          Column {
            id: touchColumn
            visible: root.configReady && root.tab === "touch"
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: "TOUCH · DISPLAY"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Dropdown {
              id: touchOutputDropdown
              width: parent.width
              label: "Map touch to"
              fontFamily: root.fontFamily
              foreground: root.foreground
              options: Model.monitorOptions(daemon.monitors, root.configReady ? root.config.touch.output : "", "Automatic")
              value: root.configReady ? String(root.config.touch.output) : ""
              hasCursor: root.hasCursor("touchOutput")
              onHovered: function(h) { if (h) root.cursorActive = false }
              onChanged: function(v) { daemon.set("touch.output", v) }
            }

            PanelSectionHeader {
              text: "TOUCH · TOUCHSCREEN (iptsd)"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Message {
              visible: text !== ""
              text: root.touchProblem
              color: root.touchUsable ? root.dim : root.urgent
            }

            Message {
              visible: text !== ""
              text: root.touchError
              color: root.urgent
            }

            Toggle {
              width: parent.width
              enabled: root.touchUsable && !root.touchBusy
              opacity: enabled ? 1 : 0.5
              label: "Touchscreen"
              description: "Off: the screen ignores all touch. The pen still works."
              checked: root.touch !== null && root.touch.settings.touchscreen === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("touchscreen")
              onClicked: root.setTouch("touchscreen")
            }

            Toggle {
              width: parent.width
              enabled: root.touchUsable && !root.touchBusy
              opacity: enabled ? 1 : 0.5
              label: "Palm rejection"
              description: "Ignore all touch while a palm is on the screen"
              checked: root.touch !== null && root.touch.settings.disable_on_palm === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("disable_on_palm")
              onClicked: root.setTouch("disable_on_palm")
            }

            Toggle {
              width: parent.width
              enabled: root.touchUsable && !root.touchBusy
              opacity: enabled ? 1 : 0.5
              label: "Off near the pen"
              description: "Ignore all touch while the pen is near the screen"
              checked: root.touch !== null && root.touch.settings.disable_on_stylus === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("disable_on_stylus")
              onClicked: root.setTouch("disable_on_stylus")
            }

            Message {
              text: root.touchBusy
                ? "Waiting for the password dialog…"
                : "Each change asks for your password, then restarts iptsd. The settings apply to all users of this computer."
              color: root.dim
            }
          }

          Column {
            id: dialColumn
            visible: root.dialReady && root.tab === "dial"
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: "DIAL · STATUS"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            RowLayout {
              width: parent.width
              spacing: Style.space(8)
              Message {
                Layout.fillWidth: true
                text: Model.dialStateText(daemon.dial)
                color: daemon.dial && daemon.dial.error ? root.urgent : root.dim
              }
              PanelActionButton {
                iconText: "󰐹"
                tooltipText: "Test haptic"
                foreground: root.foreground
                fontFamily: root.fontFamily
                bordered: true
                visible: daemon.dial !== null && daemon.dial.connected === true
                onClicked: daemon.call("test-haptic", {}, function(r, e) { if (e) daemon.lastError = e })
              }
            }

            Message {
              visible: text !== ""
              text: Model.appModeText(daemon.dial)
              color: root.dim
            }

            Dropdown {
              id: dialModeDropdown
              width: parent.width
              label: "Current mode"
              fontFamily: root.fontFamily
              foreground: root.foreground
              options: Model.dialModeOptions(root.dialReady ? root.config.dial.modes : [])
              value: daemon.dial ? String(daemon.dial.mode) : ""
              hasCursor: root.hasCursor("dialMode")
              onHovered: function(h) { if (h) root.cursorActive = false }
              onChanged: function(v) {
                daemon.call("dial-mode", { mode: v }, function(r, e) {
                  if (e) daemon.lastError = e
                  else daemon.dial = r
                })
              }
            }

            PanelSectionHeader {
              text: "DIAL · MODES (hold the Dial to choose)"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Column {
              width: parent.width
              spacing: Style.space(2)
              Repeater {
                model: Model.dialModeRows(root.dialReady ? root.config.dial.modes : [])
                DialModeRow {
                  required property var modelData
                  row: modelData
                  width: dialColumn.width
                }
              }
            }

            PanelSectionHeader {
              text: "DIAL · FEEL"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Toggle {
              width: parent.width
              label: "Use the Dial"
              description: "surfaced reads the Dial and runs the modes"
              checked: root.dialReady && root.config.dial.enabled === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("dialEnabled")
              onClicked: root.setDial("enabled", !checked)
            }

            Toggle {
              width: parent.width
              label: "Radial menu"
              description: "Hold to open a ring of modes. Off: hold goes to the next mode."
              checked: root.dialReady && root.config.dial.menu === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("dialMenu")
              onClicked: root.setDial("menu", !checked)
            }

            Toggle {
              width: parent.width
              label: "Haptics"
              description: "A click at each detent, and a buzz when the mode changes"
              checked: root.dialReady && root.config.dial.haptics === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("dialHaptics")
              onClicked: root.setDial("haptics", !checked)
            }

            Dropdown {
              id: holdDropdown
              width: parent.width
              label: "Hold time"
              fontFamily: root.fontFamily
              foreground: root.foreground
              options: Model.holdOptions(root.dialReady ? root.config.dial.hold_ms : 500)
              value: root.dialReady ? String(root.config.dial.hold_ms) : "500"
              hasCursor: root.hasCursor("dialHold")
              onHovered: function(h) { if (h) root.cursorActive = false }
              onChanged: function(v) { root.setDial("hold_ms", Number(v)) }
            }

            GridLayout {
              width: parent.width
              columns: 2
              columnSpacing: Style.space(12)
              rowSpacing: Style.space(8)
              DialNumber { label: "Clicks per turn"; key: "detents"; from: 6; to: 360; stepSize: 6 }
              DialNumber { label: "Volume step (%)"; key: "volume_step"; from: 1; to: 25 }
              DialNumber { label: "Brightness step (%)"; key: "brightness_step"; from: 1; to: 25 }
              DialNumber { label: "Scroll lines per click"; key: "scroll_lines"; from: 1; to: 10 }
            }

            PanelSectionHeader {
              text: "DIAL · APP MODES"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Toggle {
              width: parent.width
              label: "Modes for each app"
              description: "Off: the same modes in all apps. On: an app with a rule starts in its own mode."
              checked: root.dialReady && root.config.dial.app_modes === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.setDial("app_modes", !checked)
            }

            Column {
              id: appRulesColumn
              visible: root.dialReady && root.config.dial.app_modes === true
              width: parent.width
              spacing: Style.space(8)

              Repeater {
                model: root.dialReady ? root.config.dial.app_rules : []
                AppRuleRow {
                  required property var modelData
                  required property int index
                  rule: modelData
                  ruleIndex: index
                  width: appRulesColumn.width
                }
              }

              Message {
                visible: root.dialReady && root.config.dial.app_rules.length === 0
                text: "No rules yet. Add the app that had focus before you opened this panel, or type a window class."
                color: root.dim
              }

              RowLayout {
                width: parent.width
                spacing: Style.space(8)
                readonly property string focused: daemon.dial ? String(daemon.dial.window_class || "") : ""

                TextField {
                  id: newRuleField
                  Layout.fillWidth: true
                  placeholderText: "Window class, for example firefox"
                  foreground: root.foreground
                  font.family: root.fontFamily
                  onAccepted: {
                    root.addAppRule(text)
                    text = ""
                    keyCatcher.forceActiveFocus()
                  }
                  Keys.onEscapePressed: {
                    text = ""
                    keyCatcher.forceActiveFocus()
                  }
                }
                PanelActionButton {
                  iconText: "󰐕"
                  tooltipText: parent.focused === "" ? "No app has focus" : "Add the focused app: " + parent.focused
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  enabled: parent.focused !== "" && root.dialReady && !Model.hasAppRule(root.config.dial.app_rules, parent.focused)
                  opacity: enabled ? 1 : 0.4
                  onClicked: root.addAppRule(parent.focused)
                }
              }
            }

            PanelSectionHeader {
              text: "DIAL · CUSTOM MODE"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Message {
              visible: root.customNeedsCommand
              text: "Enter at least one command, then press Enter. The custom mode then goes on."
              color: root.urgent
            }

            CustomCommand { key: "clockwise"; label: "Turn clockwise" }
            CustomCommand { key: "counterclockwise"; label: "Turn counterclockwise" }
            CustomCommand { key: "press"; label: "Press" }
          }

          Column {
            id: settingsColumn
            visible: root.configReady && root.tab === "pen"
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: "PEN · DISPLAY"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Dropdown {
              id: outputDropdown
              width: parent.width
              label: "Map pen to"
              fontFamily: root.fontFamily
              foreground: root.foreground
              options: Model.monitorOptions(daemon.monitors, root.configReady ? root.config.pen.output : "")
              value: root.configReady ? String(root.config.pen.output) : ""
              hasCursor: root.hasCursor("output")
              onHovered: function(h) { if (h) root.cursorActive = false }
              onChanged: function(v) { root.setPen("output", v) }
            }

            Column {
              width: parent.width
              spacing: Style.space(6)
              FieldLabel { text: "Orientation" }
              ButtonGroup {
                options: Model.orientationOptions()
                value: root.configReady ? String(root.config.pen.transform) : "0"
                foreground: root.foreground
                fontFamily: root.fontFamily
                focusable: false
                cursorIndex: root.hasCursor("orientation") && root.configReady ? Number(root.config.pen.transform) : -1
                onChanged: function(v) { root.setPen("transform", Number(v)) }
              }
            }

            Toggle {
              width: parent.width
              label: "Left-handed"
              description: "Turn the pen input 180° for use with the left hand"
              checked: root.configReady && root.config.pen.left_handed === true
              foreground: root.foreground
              fontFamily: root.fontFamily
              hasCursor: root.hasCursor("leftHanded")
              onClicked: root.setPen("left_handed", !checked)
            }

            PanelSectionHeader {
              text: "PEN · TOP BUTTON"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              id: buttonRepeater
              model: Model.buttons()
              ButtonSetting {
                required property var modelData
                width: settingsColumn.width
                key: modelData.key
                label: modelData.label
              }
            }

            PanelSectionHeader {
              text: "PEN · ACTIVE AREA (mm, 0 = full area)"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            GridLayout {
              width: parent.width
              columns: 2
              columnSpacing: Style.space(12)
              rowSpacing: Style.space(8)
              AreaField { label: "Width"; setting: "active_area_size"; axis: 0 }
              AreaField { label: "Height"; setting: "active_area_size"; axis: 1 }
              AreaField { label: "Left offset"; setting: "active_area_position"; axis: 0 }
              AreaField { label: "Top offset"; setting: "active_area_position"; axis: 1 }
            }
          }

          Text {
            visible: daemon.daemonVersion !== ""
            width: parent.width
            text: "surfaced " + daemon.daemonVersion
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignRight
          }
        }
      }
    }
  }

  component Message: Text {
    textFormat: Text.PlainText
    width: parent ? parent.width : 0
    wrapMode: Text.WordWrap
    font.family: root.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  // Same look as the label of qs.Ui Dropdown.
  component FieldLabel: Text {
    textFormat: Text.PlainText
    color: Qt.darker(root.foreground, 1.4)
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
  }

  component AccessoryRow: RowLayout {
    property var accessory: null
    property string icon: ""
    width: parent ? parent.width : 0
    spacing: Style.space(10)

    Text {
      text: parent.icon
      color: parent.accessory && parent.accessory.awake ? root.foreground : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.icon
      Layout.preferredWidth: Style.space(22)
    }
    Text {
      textFormat: Text.PlainText
      Layout.fillWidth: true
      text: parent.accessory ? parent.accessory.name : ""
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }
    Text {
      textFormat: Text.PlainText
      text: parent.accessory ? Model.stateText(parent.accessory) : ""
      color: parent.accessory && Model.isLow(parent.accessory, root.lowBattery) ? root.urgent : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  component ButtonSetting: Column {
    id: buttonSetting
    property string key: ""
    property string label: ""
    readonly property string action: Model.buttonValue(root.config, key, root.editingCommand[key] === true)
    spacing: Style.space(6)

    function openDropdown() { actionDropdown.open() }

    Dropdown {
      id: actionDropdown
      width: parent.width
      label: buttonSetting.label
      fontFamily: root.fontFamily
      foreground: root.foreground
      options: Model.actionOptions()
      value: buttonSetting.action
      hasCursor: root.hasCursor(buttonSetting.key)
      onHovered: function(h) { if (h) root.cursorActive = false }
      onChanged: function(v) { root.setButtonAction(buttonSetting.key, v) }
    }

    TextField {
      id: commandField
      visible: buttonSetting.action === "command"
      width: parent.width
      placeholderText: "Command, for example: rnote"
      text: Model.buttonCommand(root.config, buttonSetting.key)
      foreground: root.foreground
      font.family: root.fontFamily
      onVisibleChanged: if (visible && text === "") Qt.callLater(function() { commandField.forceActiveFocus() })
      onAccepted: {
        root.setButtonCommand(buttonSetting.key, text)
        keyCatcher.forceActiveFocus()
      }
      Keys.onEscapePressed: {
        text = Model.buttonCommand(root.config, buttonSetting.key)
        root.clearEditing(buttonSetting.key)
        keyCatcher.forceActiveFocus()
      }
    }
  }

  component AreaField: NumberField {
    property string setting: ""
    property int axis: 0
    Layout.fillWidth: true
    from: 0
    to: 1000
    stepSize: 1
    foreground: root.foreground
    fontFamily: root.fontFamily
    value: root.configReady ? Math.round(Number(root.config.pen[setting][axis])) : 0
    onModified: function(v) {
      if (!root.configReady) return
      var pair = root.config.pen[setting].slice()
      pair[axis] = v
      root.setPen(setting, pair)
    }
  }

  component DialModeRow: RowLayout {
    id: modeRow
    property var row: null
    spacing: Style.space(8)
    opacity: row && row.enabled ? 1 : 0.55

    Text {
      text: modeRow.row ? modeRow.row.icon : ""
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.icon
      Layout.preferredWidth: Style.space(22)
    }
    Column {
      Layout.fillWidth: true
      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: modeRow.row ? modeRow.row.label : ""
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }
      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: modeRow.row ? modeRow.row.hint : ""
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }
    PanelActionButton {
      iconText: "󰁝"
      tooltipText: "Move up"
      foreground: root.foreground
      fontFamily: root.fontFamily
      enabled: modeRow.row !== null && modeRow.row.position > 0
      opacity: enabled ? 1 : 0
      onClicked: root.moveDialMode(modeRow.row.id, -1)
    }
    PanelActionButton {
      iconText: "󰁅"
      tooltipText: "Move down"
      foreground: root.foreground
      fontFamily: root.fontFamily
      enabled: modeRow.row !== null && modeRow.row.position >= 0 && modeRow.row.position < modeRow.row.count - 1
      opacity: enabled ? 1 : 0
      onClicked: root.moveDialMode(modeRow.row.id, 1)
    }
    ToggleSwitch {
      checked: modeRow.row !== null && modeRow.row.enabled
      foreground: root.foreground
      // The last mode cannot go off.
      interactive: !(modeRow.row && modeRow.row.enabled && modeRow.row.count <= 1)
      onToggled: root.toggleDialMode(modeRow.row.id)
    }
  }

  component DialNumber: NumberField {
    property string key: ""
    Layout.fillWidth: true
    foreground: root.foreground
    fontFamily: root.fontFamily
    value: root.dialReady ? Number(root.config.dial[key]) : from
    onModified: function(v) { root.setDial(key, v) }
  }

  component CustomCommand: TextField {
    id: customField
    property string key: ""
    property string label: ""
    width: parent ? parent.width : 0
    placeholderText: label + ": command, for example wtype -k Right"
    text: root.dialReady ? String(root.config.dial.custom[key] || "") : ""
    foreground: root.foreground
    font.family: root.fontFamily
    onAccepted: {
      root.setCustomCommand(key, text)
      keyCatcher.forceActiveFocus()
    }
    Keys.onEscapePressed: {
      text = root.dialReady ? String(root.config.dial.custom[key] || "") : ""
      keyCatcher.forceActiveFocus()
    }
  }

  component AppRuleRow: RowLayout {
    id: ruleRow
    property var rule: null
    property int ruleIndex: -1
    spacing: Style.space(8)

    Text {
      textFormat: Text.PlainText
      Layout.preferredWidth: Math.round(ruleRow.width * 0.4)
      text: ruleRow.rule ? ruleRow.rule.class : ""
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }
    Dropdown {
      Layout.fillWidth: true
      fontFamily: root.fontFamily
      foreground: root.foreground
      options: Model.allDialModeOptions()
      value: ruleRow.rule ? String(ruleRow.rule.mode) : ""
      onHovered: function(h) { if (h) root.cursorActive = false }
      onChanged: function(v) { root.setAppRules(Model.setAppRuleMode(root.config.dial.app_rules, ruleRow.ruleIndex, v)) }
    }
    PanelActionButton {
      iconText: "󰆴"
      tooltipText: "Delete the rule"
      foreground: root.foreground
      fontFamily: root.fontFamily
      onClicked: root.setAppRules(Model.removeAppRule(root.config.dial.app_rules, ruleRow.ruleIndex))
    }
  }
}
