import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import qs.Commons
import "theme"
import "../model/CalendarModel.js" as CalendarModel

Rectangle {
  id: root

  property var systemService: null
  property var surfaceService: null
  // The panel's workspace (the targetWorkspace setting).
  property int targetWorkspace: 10
  signal closeAppRequested()

  readonly property bool compact: width < Style.space(980)

  Translations { id: strings; directory: Qt.resolvedUrl("../i18n") }
  readonly property var formatLocale: Qt.locale(typeof I18n !== "undefined" && I18n && I18n.formatLocale ? I18n.formatLocale : "en-US")

  function switchWorkspaceDirect(wsNum) {
    var n = Math.max(1, Math.round(Number(wsNum) || 1))
    if (root.systemService && typeof root.systemService.switchWorkspace === "function") {
      root.systemService.switchWorkspace(n)
    } else {
      Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "' + String(n) + '" })'])
    }
  }

  function focusSurfaceWorkspace() {
    switchWorkspaceDirect(root.targetWorkspace)
  }

  property string timeText: ""
  property string dateText: ""
  property string compactDateText: ""

  function refreshClock() {
    var now = new Date()
    root.timeText = now.toLocaleTimeString(root.formatLocale, "h:mm AP")
    var wk = CalendarModel.isoWeek(now.getFullYear(), now.getMonth() + 1, now.getDate())
    var d = now.toLocaleDateString(root.formatLocale, "ddd d MMM")
    root.compactDateText = d
    root.dateText = d + " \u2022 W" + CalendarModel.pad2(wk)
  }

  onFormatLocaleChanged: refreshClock()
  onVisibleChanged: if (visible) refreshClock()
  Component.onCompleted: refreshClock()

  Timer {
    interval: 10000
    running: root.visible
    repeat: true
    onTriggered: root.refreshClock()
  }

  implicitHeight: Style.space(56)
  radius: Math.max(Style.space(10), Style.cornerRadius)
  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
  border.width: 1
  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)
  clip: true

  RowLayout {
    anchors.fill: parent
    anchors.leftMargin: root.compact ? Style.space(10) : Style.space(16)
    anchors.rightMargin: root.compact ? Style.space(10) : Style.space(16)
    spacing: root.compact ? Style.space(6) : Style.space(10)

    // Clock - tap to show the panel's workspace
    Rectangle {
      Layout.preferredHeight: Style.space(40)
      Layout.preferredWidth: clockText.implicitWidth + Style.space(root.compact ? 8 : 12)
      radius: Style.space(6)
      color: "transparent"

      Text {
        id: clockText
        anchors.centerIn: parent
        text: root.timeText
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: root.compact ? Style.font.subtitle : Style.font.title
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.focusSurfaceWorkspace()
      }
    }

    // Date & ISO Week Pill - tap to show the panel's workspace
    Rectangle {
      visible: root.width >= Style.space(760)
      Layout.preferredHeight: Style.space(38)
      Layout.preferredWidth: dateLbl.implicitWidth + Style.space(root.compact ? 12 : 20)
      radius: Style.space(6)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.07)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      Text {
        id: dateLbl
        anchors.centerIn: parent
        text: root.compact ? root.compactDateText : root.dateText
        textFormat: Text.PlainText
        color: Color.foreground
        opacity: 0.85
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.focusSurfaceWorkspace()
      }
    }

    // Cross-Monitor Workspace Strip (Ultrawide 1-6 + Surface S9 and the
    // panel's workspace)
    Row {
      Layout.alignment: Qt.AlignVCenter
      spacing: root.compact ? Style.space(4) : Style.space(5)

      Repeater {
        model: {
          var list = []
          for (var n = 1; n <= 6; n++) list.push({ ws: n, label: String(n), surface: false })
          if (root.targetWorkspace !== 9) list.push({ ws: 9, label: "S9", surface: true })
          if (root.targetWorkspace > 6)
            list.push({ ws: root.targetWorkspace, label: "S" + root.targetWorkspace, surface: true })
          return list
        }
        delegate: Rectangle {
          id: wsBtn
          width: root.compact ? Style.space(34) : Style.space(38)
          height: Style.space(38)
          radius: Style.space(6)
          readonly property bool isCurrent: modelData.surface
            ? ((root.systemService ? root.systemService.activeWorkspaceSurface : root.targetWorkspace) === modelData.ws)
            : ((root.systemService ? root.systemService.activeWorkspaceUltrawide : 1) === modelData.ws)

          color: wsTouch.pressed
            ? Color.accent
            : (isCurrent
                ? (modelData.surface
                    ? Qt.rgba(ThemeColors.green.r, ThemeColors.green.g, ThemeColors.green.b, 0.28)
                    : Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.28))
                : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.07))
          border.width: isCurrent ? 2 : 1
          border.color: isCurrent
            ? (modelData.surface ? ThemeColors.green : Color.accent)
            : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)

          Text {
            anchors.centerIn: parent
            text: modelData.label
            textFormat: Text.PlainText
            color: wsTouch.pressed ? Color.background : Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: parent.isCurrent || wsTouch.pressed
          }

          MouseArea {
            id: wsTouch
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.switchWorkspaceDirect(modelData.ws)
          }
        }
      }
    }

    Item { Layout.fillWidth: true }

    // Surface Pen Status Chip
    Rectangle {
      id: penChip
      // Shown only when the battery level is known.
      visible: !!(root.surfaceService && root.surfaceService.penBattery > 0) && root.width >= Style.space(820)
      Layout.preferredHeight: Style.space(38)
      Layout.preferredWidth: penText.implicitWidth + Style.space(root.compact ? 12 : 18)
      radius: Style.space(6)
      color: Qt.rgba(ThemeColors.green.r, ThemeColors.green.g, ThemeColors.green.b, penArea.pressed ? 0.3 : 0.16)
      border.width: 1
      border.color: Qt.rgba(ThemeColors.green.r, ThemeColors.green.g, ThemeColors.green.b, 0.45)

      Text {
        id: penText
        anchors.centerIn: parent
        text: {
          if (!root.surfaceService) return strings.t("header.pen")
          return strings.t("header.penBattery").arg(I18n.formatNumber(root.surfaceService.penBattery))
        }
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        id: penArea
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: if (root.surfaceService) root.surfaceService.showStudio("pen")
      }
    }

    // Surface Dial Status Chip
    Rectangle {
      id: dialChip
      // Shown only when the battery level is known.
      visible: !!(root.surfaceService && root.surfaceService.dialBattery > 0) && root.width >= Style.space(880)
      Layout.preferredHeight: Style.space(38)
      Layout.preferredWidth: dialText.implicitWidth + Style.space(root.compact ? 12 : 18)
      radius: Style.space(6)
      color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, dialArea.pressed ? 0.3 : 0.16)
      border.width: 1
      border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.45)

      Text {
        id: dialText
        anchors.centerIn: parent
        text: {
          if (!root.surfaceService) return strings.t("header.dial")
          return strings.t("header.dialBattery").arg(I18n.formatNumber(root.surfaceService.dialBattery))
        }
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        id: dialArea
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: if (root.surfaceService) root.surfaceService.showStudio("dial")
      }
    }

    // Battery Chip (UPower); hidden on a machine without a battery
    Rectangle {
      visible: !!(root.systemService && root.systemService.batteryPercent >= 0)
      Layout.preferredHeight: Style.space(38)
      Layout.preferredWidth: batText.implicitWidth + Style.space(root.compact ? 12 : 20)
      radius: Style.space(6)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.07)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      Text {
        id: batText
        anchors.centerIn: parent
        text: strings.t(root.systemService && root.systemService.batteryCharging ? "header.batteryCharging" : "header.battery")
          .arg(I18n.formatNumber(root.systemService ? root.systemService.batteryPercent : 0))
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }

    // Close button (always visible in regular app header)
    Rectangle {
      Layout.preferredWidth: Style.space(40)
      Layout.preferredHeight: Style.space(38)
      radius: Style.space(6)
      color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, closeArea.pressed ? 0.36 : 0.2)
      border.width: 1
      border.color: Color.urgent

      Text {
        anchors.centerIn: parent
        text: "\u2715"
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }

      MouseArea {
        id: closeArea
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.closeAppRequested()
      }
    }
  }
}
