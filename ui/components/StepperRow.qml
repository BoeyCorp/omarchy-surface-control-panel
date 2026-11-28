import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

// A number setting: label, then −  value  +. Hold a button to repeat.
RowLayout {
  id: root

  property string label: ""
  property int value: 0
  property int from: 0
  property int to: 100
  property int stepSize: 1
  property string suffix: ""
  property bool enabled: true
  signal changed(int value)

  readonly property color fg: Color.foreground
  Layout.fillWidth: true
  spacing: Style.space(8)
  opacity: enabled ? 1 : 0.45

  function step(direction) {
    var next = Math.max(root.from, Math.min(root.to, root.value + direction * root.stepSize))
    if (next !== root.value) root.changed(next)
  }

  component StepButton: Rectangle {
    id: button
    property string glyph: ""
    property int direction: 1
    Layout.preferredWidth: Style.space(40)
    Layout.preferredHeight: Style.space(38)
    radius: Style.space(6)
    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, area.pressed ? 0.2 : 0.08)
    border.width: 1
    border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)

    Text {
      anchors.centerIn: parent
      text: button.glyph
      textFormat: Text.PlainText
      color: root.fg
      font.family: Style.font.family
      font.pixelSize: Style.font.title
      font.bold: true
    }

    MouseArea {
      id: area
      anchors.fill: parent
      enabled: root.enabled
      onClicked: root.step(button.direction)
      onPressAndHold: repeatTimer.start()
      onReleased: repeatTimer.stop()
      onCanceled: repeatTimer.stop()
    }

    Timer {
      id: repeatTimer
      interval: 90
      repeat: true
      onTriggered: root.step(button.direction)
    }
  }

  Text {
    Layout.fillWidth: true
    text: root.label
    textFormat: Text.PlainText
    color: root.fg
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  StepButton { glyph: "−"; direction: -1 }

  Text {
    Layout.preferredWidth: Style.space(64)
    horizontalAlignment: Text.AlignHCenter
    text: root.value + root.suffix
    textFormat: Text.PlainText
    color: Color.accent
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    font.bold: true
  }

  StepButton { glyph: "+"; direction: 1 }
}
