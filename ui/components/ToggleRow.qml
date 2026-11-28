import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

// A setting with a description and a touch switch. The whole row is the
// touch target.
Item {
  id: root

  property string label: ""
  property string description: ""
  property bool checked: false
  property bool enabled: true
  signal toggled()

  readonly property color fg: Color.foreground
  Layout.fillWidth: true
  implicitHeight: Math.max(Style.space(40), textCol.implicitHeight + Style.space(8))
  opacity: enabled ? 1 : 0.45

  RowLayout {
    anchors.fill: parent
    spacing: Style.space(12)

    ColumnLayout {
      id: textCol
      Layout.fillWidth: true
      spacing: 1
      Text {
        Layout.fillWidth: true
        text: root.label
        textFormat: Text.PlainText
        color: root.fg
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }
      Text {
        Layout.fillWidth: true
        visible: root.description !== ""
        text: root.description
        textFormat: Text.PlainText
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.72)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }
    }

    Rectangle {
      Layout.preferredWidth: Style.space(52)
      Layout.preferredHeight: Style.space(28)
      radius: height / 2
      color: root.checked ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)
      border.width: 1
      border.color: root.checked ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.24)

      Rectangle {
        width: parent.height - Style.space(6)
        height: width
        radius: width / 2
        y: Style.space(3)
        x: root.checked ? parent.width - width - Style.space(3) : Style.space(3)
        color: root.checked ? Color.background : root.fg
        Behavior on x { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
      }
    }
  }

  MouseArea {
    anchors.fill: parent
    enabled: root.enabled
    onClicked: root.toggled()
  }
}
