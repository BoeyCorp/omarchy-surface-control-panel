import QtQuick 6.11
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import "../model/SurfaceModel.js" as Model

// The Dial mode menu. surfaced owns the menu state: press and hold the Dial
// to open it, turn to select, press to confirm. This service only draws the
// `dial-menu` events, at the pointer position when the menu opens. The
// SurfaceService client subscribes with `overlay: true`, so surfaced knows
// that a menu is drawn.
//
// The style follows the Windows Surface Dial menu: a solid disc, a lighter
// center with the name of the selected mode, icons on the outer band, and an
// accent arc on the edge of the selected sector. Near a screen edge the disc
// stays at the pointer and the items sit on an arc that faces the screen
// center, like the Windows menu for a Dial on the screen.
Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../i18n") }

  // services/SurfaceDaemon.qml, shared with the rest of the panel.
  property var client: null

  readonly property var menu: client ? client.dialMenu : null
  readonly property bool menuOpen: menu !== null && menu.open === true
  readonly property var modes: menu && menu.modes ? menu.modes : []
  readonly property int selected: menu ? Number(menu.selected) : 0
  // The pointer when the menu opened: {monitor, x, y} in logical pixels, or null.
  readonly property var pointer: menu && menu.pointer ? menu.pointer : null

  // Set the screen before the window shows, so it never opens on the old one.
  property var targetScreen: null
  property bool shown: false

  readonly property int outerRadius: Style.space(150)
  // {cx, cy, arc, start, step}: see Model.menuLayout.
  // The arc layout has a larger center, as the Dial covers it on Windows.
  readonly property real arcInnerScale: 0.66
  readonly property int iconSize: Math.round(outerRadius * 0.2)
  // {cx, cy, arc, start, step, facing}: see Model.menuLayout. It gets the
  // arc icon radius directly, so it does not depend on `innerRadius`.
  readonly property var layout: Model.menuLayout(root.pointer, root.ringSize, win.width, win.height, Style.space(12),
    root.modes.length, Math.round(outerRadius * (1 + arcInnerScale) / 2), Math.round(iconSize * 0.7))
  readonly property int innerRadius: Math.round(outerRadius * (layout.arc ? arcInnerScale : 0.56))
  readonly property int iconRadius: Math.round((outerRadius + innerRadius) / 2)
  readonly property int ringSize: 2 * outerRadius
  readonly property int arcWidth: Math.max(3, Style.space(5))
  readonly property real step: layout.step

  // Alpha-blended surfaces over Color.background so pure #000000 themes still
  // keep distinct contrast between wallpaper, disc, and center hub.
  readonly property color discColor: Qt.tint(Color.background, Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.06))
  readonly property color centerColor: Qt.tint(Color.background, Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14))
  readonly property color sectorColor: Util.alpha(Color.popups.text, 0.08)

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

  PanelWindow {
    id: win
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
      width: root.ringSize
      height: root.ringSize
      radius: width / 2
      x: root.layout.cx - root.outerRadius
      y: root.layout.cy - root.outerRadius
      color: root.discColor
      // A faint edge, so the disc also shows on a dark wallpaper.
      border.color: Util.alpha(Color.popups.text, 0.1)
      border.width: 1

      // The selected sector: a lighter wedge of the band and the accent arc
      // on its edge. Drawn at the top, then turned to the selected item, so
      // a move animates along the ring.
      Item {
        anchors.fill: parent
        rotation: Model.layoutAngle(root.layout, root.selected) + 90

        Behavior on rotation {
          enabled: root.shown
          RotationAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic; direction: RotationAnimation.Shortest }
        }

        Shape {
          anchors.fill: parent
          preferredRendererType: Shape.CurveRenderer

          ShapePath {
            fillColor: root.sectorColor
            strokeColor: "transparent"
            PathAngleArc {
              centerX: root.outerRadius
              centerY: root.outerRadius
              radiusX: root.outerRadius
              radiusY: root.outerRadius
              startAngle: -90 - root.step / 2
              sweepAngle: root.step
              moveToStart: true
            }
            PathAngleArc {
              centerX: root.outerRadius
              centerY: root.outerRadius
              radiusX: root.innerRadius
              radiusY: root.innerRadius
              startAngle: -90 + root.step / 2
              sweepAngle: -root.step
              moveToStart: false
            }
          }

          ShapePath {
            fillColor: "transparent"
            strokeColor: Color.accent
            strokeWidth: root.arcWidth
            capStyle: ShapePath.FlatCap
            PathAngleArc {
              centerX: root.outerRadius
              centerY: root.outerRadius
              radiusX: root.outerRadius - root.arcWidth / 2
              radiusY: root.outerRadius - root.arcWidth / 2
              startAngle: -90 - root.step / 2
              sweepAngle: root.step
              moveToStart: true
            }
          }
        }
      }

      Repeater {
        model: root.modes

        Text {
          id: item
          required property var modelData
          required property int index
          readonly property var point: Model.layoutPoint(root.layout, index, root.iconRadius)

          x: ring.width / 2 + point.x - width / 2
          y: ring.height / 2 + point.y - height / 2
          textFormat: Text.PlainText
          text: modelData.icon
          font.family: Style.font.family
          font.pixelSize: root.iconSize
          color: Color.popups.text
          opacity: index === root.selected ? 1 : 0.8
        }
      }

      Rectangle {
        anchors.centerIn: parent
        width: 2 * root.innerRadius
        height: width
        radius: width / 2
        color: root.centerColor

        // In the arc layout part of the disc can be off the screen, so move
        // the name toward the visible side.
        Text {
          readonly property real shift: root.layout.arc ? root.innerRadius * 0.42 : 0
          readonly property real facing: root.layout.facing * Math.PI / 180
          x: (parent.width - width) / 2 + shift * Math.cos(facing)
          y: (parent.height - height) / 2 + shift * Math.sin(facing)
          width: root.layout.arc ? root.innerRadius : parent.width - Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          // The daemon sends English labels; the catalog has one for each mode id.
          text: root.modes.length > root.selected
            ? strings.t("surface.dialMode." + root.modes[root.selected].id, root.modes[root.selected].label) : ""
          font.family: Style.font.family
          font.pixelSize: Style.font.title
          color: Color.popups.text
          wrapMode: Text.WordWrap
        }
      }
    }
  }
}
