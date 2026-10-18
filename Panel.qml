import QtQuick 6.11
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Surface accessories: a bar icon with a popup for the Surface Pen settings.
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
  readonly property bool lowWarning: Model.isLow(pen, lowBattery) || Model.isLow(dial, lowBattery)

  // Gestures whose action is "command" in the dropdown, before the command
  // text is saved. surfaced refuses action "command" with an empty command.
  property var editingCommand: ({})

  // Keyboard cursor over the setting rows.
  readonly property var rows: ["output", "orientation", "leftHanded", "click", "double_click", "hold"]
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
    if (dx !== 0 && rows[rowIndex] === "orientation") {
      var value = (Number(config.pen.transform) + dx + 4) % 4
      setPen("transform", value)
    }
  }

  function activateRow() {
    if (!cursorActive || !configReady) return
    var row = rows[rowIndex]
    if (row === "output") outputDropdown.open()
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
    daemon.refresh()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  DaemonClient {
    id: daemon
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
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
      onTextKey: function(t) { if (t === "r" || t === "R") daemon.refresh() }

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
          Message {
            visible: !daemon.connected
            text: "surfaced is not running. Start it with: systemctl --user start surfaced"
            color: root.urgent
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

          Column {
            id: settingsColumn
            visible: root.configReady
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
}
