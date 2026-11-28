import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

// A Studio section: a caption title and a column of controls.
Rectangle {
  id: root

  property string title: ""
  property string trailing: ""
  // True: the body takes the card's full height (for a card with
  // Layout.fillHeight and a list that fills it).
  property bool fillBody: false
  default property alias content: body.data
  readonly property color fg: Color.foreground

  implicitHeight: body.implicitHeight + titleRow.implicitHeight + Style.space(34)
  radius: Math.max(Style.space(10), Style.cornerRadius)
  color: Qt.rgba(fg.r, fg.g, fg.b, 0.04)
  border.width: 1
  border.color: Qt.rgba(fg.r, fg.g, fg.b, 0.12)

  RowLayout {
    id: titleRow
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Style.space(14)

    Text {
      Layout.fillWidth: true
      text: root.title
      textFormat: Text.PlainText
      color: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
      elide: Text.ElideRight
    }
    Text {
      visible: root.trailing !== ""
      text: root.trailing
      textFormat: Text.PlainText
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.72)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }
  }

  ColumnLayout {
    id: body
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: titleRow.bottom
    anchors.leftMargin: Style.space(14)
    anchors.rightMargin: Style.space(14)
    anchors.topMargin: Style.space(10)
    anchors.bottom: root.fillBody ? parent.bottom : undefined
    anchors.bottomMargin: Style.space(14)
    spacing: Style.space(10)
  }
}
