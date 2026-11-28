import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

// A row of touch chips; one is selected. options: [{value, label}].
ColumnLayout {
  id: root

  property string label: ""
  property var options: []
  property string value: ""
  property bool enabled: true
  signal chosen(string value)

  readonly property color fg: Color.foreground
  spacing: Style.space(6)
  opacity: enabled ? 1 : 0.45

  Text {
    visible: root.label !== ""
    text: root.label
    textFormat: Text.PlainText
    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.72)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }

  Flow {
    Layout.fillWidth: true
    spacing: Style.space(6)

    Repeater {
      model: root.options
      delegate: Rectangle {
        readonly property bool selected: String(modelData.value) === root.value
        width: chipText.implicitWidth + Style.space(22)
        height: Style.space(38)
        radius: Style.space(6)
        color: selected ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, chipArea.pressed ? 0.4 : 0.26)
          : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, chipArea.pressed ? 0.16 : 0.06)
        border.width: 1
        border.color: selected ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.16)

        Text {
          id: chipText
          anchors.centerIn: parent
          text: modelData.label
          textFormat: Text.PlainText
          color: parent.selected ? Color.accent : root.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: parent.selected
        }

        MouseArea {
          id: chipArea
          anchors.fill: parent
          enabled: root.enabled
          onClicked: root.chosen(String(modelData.value))
        }
      }
    }
  }
}
