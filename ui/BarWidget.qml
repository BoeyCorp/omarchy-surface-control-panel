import QtQuick 6.11
import Quickshell
import qs.Commons
import qs.Ui
import "components"

BarWidget {
  id: root

  moduleName: "boeycorp.surface-panel"

  readonly property var panelService: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor("boeycorp.surface-panel") : null
  readonly property color foreground: bar ? bar.barForeground : Color.foreground

  function escapeTooltipText(value) {
    return String(value || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
  }

  function pushSettings() {
    if (panelService && typeof panelService.applySettings === "function") {
      panelService.applySettings(settings)
    }
  }

  Translations { id: strings; directory: Qt.resolvedUrl("../i18n") }

  onSettingsChanged: pushSettings()
  onPanelServiceChanged: pushSettings()
  Component.onCompleted: pushSettings()

  implicitWidth: row.implicitWidth
  implicitHeight: row.implicitHeight

  Row {
    id: row
    anchors.centerIn: parent

    BarIconButton {
      id: iconBtn
      bar: root.bar
      text: ""
      iconComponent: Component {
        SurfaceGlyph {
          width: iconBtn.opticalSize
          height: iconBtn.opticalSize
          color: iconBtn.active && iconBtn.useActiveColor ? iconBtn.activeColor : iconBtn.foreground
        }
      }
      // The Surface accessory status, as the old boeycorp.surface icon showed.
      tooltipText: strings.t("bar.tooltip")
        + (root.panelService && root.panelService.surfaceService
           ? "\n" + root.escapeTooltipText(root.panelService.surfaceService.statusText) : "")

      onPressed: function(buttonCode) {
        if (buttonCode === Qt.LeftButton && root.panelService && typeof root.panelService.launch === "function") {
          root.panelService.launch()
        }
      }
    }
  }
}
