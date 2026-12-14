import QtQuick 6.11
import qs.Commons

// Two-tap destructive action button: the first tap arms it (for example
// "Delete?" or "Clear?"), and the second tap within `disarmMs` emits
// `confirmed()`. A stray tap on a touchscreen does nothing.
Rectangle {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property string idleText: strings.t("common.delete")
  property string armedText: strings.t("common.deleteConfirm")
  property color idleTint: Color.urgent
  property color armedTint: Color.urgent
  property int disarmMs: 3000
  property real horizontalPadding: Style.space(20)
  property real minIdleWidth: Style.space(36)
  property real minArmedWidth: Style.space(64)
  property real hitMargin: 0
  property int idleFontSize: Style.font.caption
  property int armedFontSize: Style.font.caption
  property real idleFillAlpha: 0.08
  property real armedFillAlpha: 0.24
  property real idleBorderAlpha: 0.35
  property real armedBorderAlpha: 0.9
  property bool armed: false

  signal confirmed()

  function reset() {
    armed = false
    disarmTimer.stop()
  }

  onEnabledChanged: if (!enabled) reset()
  onVisibleChanged: if (!visible) reset()

  readonly property color activeTint: armed ? armedTint : idleTint

  implicitWidth: armed
    ? Math.max(minArmedWidth, labelText.implicitWidth + horizontalPadding)
    : Math.max(minIdleWidth, labelText.implicitWidth + horizontalPadding)
  implicitHeight: Style.space(38)
  radius: Style.space(6)
  opacity: enabled ? 1 : 0.4
  color: Qt.rgba(activeTint.r, activeTint.g, activeTint.b,
    touchArea.pressed ? 0.35 : (armed ? armedFillAlpha : idleFillAlpha))
  border.width: armed ? 2 : 1
  border.color: Qt.rgba(activeTint.r, activeTint.g, activeTint.b,
    armed ? armedBorderAlpha : idleBorderAlpha)

  PlainText {
    id: labelText
    anchors.centerIn: parent
    text: root.armed ? root.armedText : root.idleText
    color: root.activeTint
    font.pixelSize: root.armed ? root.armedFontSize : root.idleFontSize
    font.bold: true
  }

  Timer {
    id: disarmTimer
    interval: root.disarmMs
    repeat: false
    onTriggered: root.armed = false
  }

  MouseArea {
    id: touchArea
    anchors.fill: parent
    anchors.margins: -root.hitMargin
    enabled: root.enabled
    cursorShape: Qt.PointingHandCursor
    onClicked: {
      if (!root.armed) {
        root.armed = true
        disarmTimer.restart()
        return
      }
      root.reset()
      root.confirmed()
    }
  }
}
