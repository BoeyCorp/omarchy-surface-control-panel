import QtQuick 6.11
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import "Model.js" as Model

// The Dial mode menu. surfaced owns the menu state: press and hold the Dial
// to open it, turn to select, press to confirm. This service only draws the
// `dial-menu` events, at the pointer position when the menu opens.
Item {
  id: root

  property var shell: null

  readonly property var menu: client.dialMenu
  readonly property bool menuOpen: menu !== null && menu.open === true
  readonly property var modes: menu && menu.modes ? menu.modes : []
  readonly property int selected: menu ? Number(menu.selected) : 0
  readonly property string currentMode: menu ? String(menu.mode) : ""
  // The pointer when the menu opened: {monitor, x, y} in logical pixels, or null.
  readonly property var pointer: menu && menu.pointer ? menu.pointer : null

  // Set the screen before the window shows, so it never opens on the old one.
  property var targetScreen: null
  property bool shown: false

  readonly property int radius: Style.space(128)
  readonly property int bubble: Style.space(66)
  readonly property int ringSize: 2 * radius + bubble + Style.space(28)

  onMenuOpenChanged: {
    if (menuOpen) {
      targetScreen = screenNamed(pointer ? String(pointer.monitor) : "") || focusedScreen()
      shown = targetScreen !== null
    } else {
      shown = false
    }
  }

  function screenNamed(name) {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (name !== "" && screens[i].name === name) return screens[i]
    return null
  }

  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    var screen = screenNamed(monitor ? String(monitor.name || "") : "")
    if (screen) return screen
    return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
  }

  DaemonClient {
    id: client
    overlay: true
    loadState: false
  }

  PanelWindow {
    screen: root.targetScreen
    visible: root.shown
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-surface-dial"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    // Visual only: the Dial drives the menu, so let clicks pass through.
    mask: Region {}

    Rectangle {
      id: ring
      readonly property var origin: Model.ringOrigin(root.pointer, root.ringSize, parent.width, parent.height, Style.space(12))
      width: root.ringSize
      height: root.ringSize
      radius: width / 2
      x: origin.x
      y: origin.y
      color: Util.alpha(Color.background, 0.97)
      border.color: Color.popups.border
      border.width: Math.max(1, Style.space(2))

      Repeater {
        model: root.modes

        Rectangle {
          id: item
          required property var modelData
          required property int index
          readonly property bool isSelected: index === root.selected
          readonly property var point: Model.menuPoint(index, root.modes.length, root.radius)

          width: root.bubble
          height: root.bubble
          radius: width / 2
          x: ring.width / 2 + point.x - width / 2
          y: ring.height / 2 + point.y - height / 2
          scale: isSelected ? 1.15 : 1
          color: isSelected ? Color.accent : Util.alpha(Color.popups.text, 0.08)

          Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: 120 } }

          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: item.modelData.icon
            font.family: Style.font.family
            font.pixelSize: Math.round(root.bubble * 0.45)
            color: item.isSelected ? Color.background : Color.popups.text
          }

          // A dot marks the mode that is active now.
          Rectangle {
            visible: item.modelData.id === root.currentMode
            width: Style.space(8)
            height: width
            radius: width / 2
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.bottom
            anchors.topMargin: Style.space(4)
            color: Color.accent
          }
        }
      }

      Column {
        anchors.centerIn: parent
        spacing: Style.space(4)

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          textFormat: Text.PlainText
          text: root.modes.length > root.selected ? root.modes[root.selected].label : ""
          font.family: Style.font.family
          font.bold: true
          font.pixelSize: Style.font.title
          color: Color.popups.text
          bottomPadding: Style.space(4)
        }

        Repeater {
          model: ["Turn to choose", "Press to select"]

          Text {
            required property string modelData
            anchors.horizontalCenter: parent.horizontalCenter
            textFormat: Text.PlainText
            text: modelData
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: Util.alpha(Color.popups.text, 0.6)
          }
        }
      }
    }
  }
}
