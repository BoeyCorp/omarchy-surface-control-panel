import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import "../model/CalendarModel.js" as CalendarModel

Rectangle {
  id: root

  property var systemService: null
  property var surfaceService: null
  signal closeAppRequested()
  signal closeOverlayRequested()
  signal focusWorkspaceRequested()

  function switchWorkspaceDirect(wsNum) {
    var n = Math.max(1, Math.round(Number(wsNum) || 1))
    if (root.systemService && typeof root.systemService.switchWorkspace === "function") {
      root.systemService.switchWorkspace(n)
    } else {
      Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "' + String(n) + '" })'])
    }
  }

  function focusSurfaceWorkspace() {
    root.focusWorkspaceRequested()
    switchWorkspaceDirect(10)
  }

  property string timeText: Qt.formatDateTime(new Date(), "h:mm AP")
  property string dateText: {
    var now = new Date()
    var wk = CalendarModel.isoWeek(now.getFullYear(), now.getMonth() + 1, now.getDate())
    return Qt.formatDateTime(now, "ddd d MMM") + " \u2022 W" + CalendarModel.pad2(wk)
  }

  Timer {
    interval: 10000
    running: true
    repeat: true
    onTriggered: {
      var now = new Date()
      root.timeText = Qt.formatDateTime(now, "h:mm AP")
      var wk = CalendarModel.isoWeek(now.getFullYear(), now.getMonth() + 1, now.getDate())
      root.dateText = Qt.formatDateTime(now, "ddd d MMM") + " \u2022 W" + CalendarModel.pad2(wk)
    }
  }

  implicitHeight: Style.space(56)
  radius: Math.max(Style.space(10), Style.cornerRadius)
  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
  border.width: 1
  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)

  RowLayout {
    anchors.fill: parent
    anchors.leftMargin: Style.space(16)
    anchors.rightMargin: Style.space(16)
    spacing: Style.space(10)

    // Clock - clickable to trigger quick Focus WS 10
    Rectangle {
      height: Style.space(36)
      width: clockText.implicitWidth + Style.space(12)
      radius: Style.space(6)
      color: "transparent"

      Text {
        id: clockText
        anchors.centerIn: parent
        text: root.timeText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.title
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: root.focusSurfaceWorkspace()
      }
    }

    // Date & ISO Week Pill - clickable to trigger quick Focus WS 10
    Rectangle {
      height: Style.space(32)
      width: dateLbl.implicitWidth + Style.space(20)
      radius: Style.space(6)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.07)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      Text {
        id: dateLbl
        anchors.centerIn: parent
        text: root.dateText
        color: Color.foreground
        opacity: 0.85
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: root.focusSurfaceWorkspace()
      }
    }

    // Cross-Monitor Workspace Strip (Ultrawide 1-6 + Surface S9/S10)
    Row {
      spacing: Style.space(5)

      Repeater {
        model: [
          { ws: 1, label: "1", surface: false },
          { ws: 2, label: "2", surface: false },
          { ws: 3, label: "3", surface: false },
          { ws: 4, label: "4", surface: false },
          { ws: 5, label: "5", surface: false },
          { ws: 6, label: "6", surface: false },
          { ws: 9, label: "S9", surface: true },
          { ws: 10, label: "S10", surface: true }
        ]
        delegate: Rectangle {
          id: wsBtn
          width: Style.space(38)
          height: Style.space(34)
          radius: Style.space(6)
          readonly property bool isCurrent: modelData.surface
            ? ((root.systemService ? root.systemService.activeWorkspaceSurface : 10) === modelData.ws)
            : ((root.systemService ? root.systemService.activeWorkspaceUltrawide : 1) === modelData.ws)

          color: wsTouch.pressed
            ? Color.accent
            : (isCurrent
                ? (modelData.surface ? Qt.rgba(0.62, 0.81, 0.42, 0.28) : Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.28))
                : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.07))
          border.width: isCurrent ? 2 : 1
          border.color: isCurrent
            ? (modelData.surface ? "#9ece6a" : Color.accent)
            : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)

          Text {
            anchors.centerIn: parent
            text: modelData.label
            color: wsTouch.pressed ? Color.background : Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: parent.isCurrent || wsTouch.pressed
          }

          MouseArea {
            id: wsTouch
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: root.switchWorkspaceDirect(modelData.ws)
          }
        }
      }
    }

    Item { Layout.fillWidth: true }

    // Surface Pen Status Chip
    Rectangle {
      id: penChip
      // Shown only when the battery level is known.
      visible: !!(root.surfaceService && root.surfaceService.penBattery > 0)
      height: Style.space(32)
      width: penText.implicitWidth + Style.space(18)
      radius: Style.space(6)
      color: Qt.rgba(0.62, 0.81, 0.42, 0.16)
      border.width: 1
      border.color: Qt.rgba(0.62, 0.81, 0.42, 0.45)

      Text {
        id: penText
        anchors.centerIn: parent
        text: {
          if (!root.surfaceService) return "Pen"
          var b = root.surfaceService.penBattery
          return "Pen " + b + "%"
        }
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        onPressed: if (root.surfaceService && typeof root.surfaceService.openSurfaceAccessoryPopup === "function") root.surfaceService.openSurfaceAccessoryPopup()
      }
    }

    // Surface Dial Status Chip
    Rectangle {
      id: dialChip
      // Shown only when the battery level is known.
      visible: !!(root.surfaceService && root.surfaceService.dialBattery > 0)
      height: Style.space(32)
      width: dialText.implicitWidth + Style.space(18)
      radius: Style.space(6)
      color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.16)
      border.width: 1
      border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.45)

      Text {
        id: dialText
        anchors.centerIn: parent
        text: {
          if (!root.surfaceService) return "Dial"
          var b = root.surfaceService.dialBattery
          return "Dial " + b + "%"
        }
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        onPressed: if (root.surfaceService && typeof root.surfaceService.openSurfaceAccessoryPopup === "function") root.surfaceService.openSurfaceAccessoryPopup()
      }
    }

    // Battery Chip (UPower); hidden on a machine without a battery
    Rectangle {
      visible: !!(root.systemService && root.systemService.batteryPercent >= 0)
      height: Style.space(32)
      width: batText.implicitWidth + Style.space(20)
      radius: Style.space(6)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.07)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      Text {
        id: batText
        anchors.centerIn: parent
        text: (root.systemService && root.systemService.batteryCharging ? "\u26a1 " : "Bat ")
          + (root.systemService ? root.systemService.batteryPercent : 0) + "%"
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }

    // Close button (always visible in regular app header)
    Rectangle {
      width: Style.space(34)
      height: Style.space(32)
      radius: Style.space(6)
      color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.2)
      border.width: 1
      border.color: Color.urgent

      Text {
        anchors.centerIn: parent
        text: "\u2715"
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: root.closeAppRequested()
      }
    }
  }
}
