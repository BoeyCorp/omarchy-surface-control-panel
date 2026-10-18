import QtQuick 6.11
import Quickshell
import qs.Commons
import qs.Ui

BarWidget {
  id: root

  moduleName: "boeycorp.surface-panel"

  readonly property var panelService: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor("boeycorp.surface-panel") : null
  readonly property color foreground: bar ? bar.barForeground : Color.foreground
  readonly property bool showNextEvent: setting("showNextEventInBar", true) !== false
  readonly property var nextEvent: (panelService && panelService.calendarService)
    ? panelService.calendarService.nextUpEvent : null
  readonly property string countdown: (panelService && panelService.calendarService)
    ? panelService.calendarService.nextUpCountdown : ""

  function pushSettings() {
    if (panelService && typeof panelService.applySettings === "function") {
      panelService.applySettings(settings)
    }
  }

  onSettingsChanged: pushSettings()
  onPanelServiceChanged: pushSettings()
  Component.onCompleted: pushSettings()

  implicitWidth: row.implicitWidth
  implicitHeight: row.implicitHeight

  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(4)

    BarIconButton {
      id: iconBtn
      bar: root.bar
      text: "󰍹"
      tooltipText: root.nextEvent
        ? ("Surface Panel (WS 10) • Next: " + root.nextEvent.title + " (" + root.countdown + ")")
        : "Surface Touch Control Panel (Left: Focus WS 10, Middle: Toggle Overlay)"

      onPressed: function(buttonCode) {
        if (!root.panelService) return
        if (buttonCode === Qt.LeftButton) root.panelService.focusSurfaceWorkspace()
        else if (buttonCode === Qt.MiddleButton) root.panelService.toggleOverlay()
        else if (buttonCode === Qt.RightButton) root.panelService.toggleWindowMode()
      }
    }

    Text {
      visible: root.showNextEvent && root.nextEvent !== null && !vertical
      anchors.verticalCenter: parent.verticalCenter
      text: root.countdown
      color: root.foreground
      font.family: root.bar ? root.bar.fontFamily : Style.font.family
      font.pixelSize: Style.font.body
      rightPadding: Style.space(6)
    }
  }
}
