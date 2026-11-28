import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../theme"

Rectangle {
  id: root

  property string badge: "ACT"
  property string stateText: ""
  property string label: "Action"
  property bool active: false
  property string accentRole: "accent" // "accent" | "green" | "amber" | "urgent" | "purple" | "teal"

  signal tapped()
  signal longPressed()

  readonly property color roleColor: {
    if (accentRole === "green") return ThemeColors.green
    if (accentRole === "amber") return ThemeColors.yellow
    if (accentRole === "urgent") return Color.urgent
    if (accentRole === "purple") return ThemeColors.magenta
    if (accentRole === "teal") return ThemeColors.cyan
    return Color.accent
  }

  implicitHeight: Style.space(76)
  implicitWidth: Style.space(140)
  radius: Math.max(Style.space(8), Style.cornerRadius)
  // The role colour always tints the tile so related actions read as a group;
  // an active toggle gets a stronger fill and border.
  color: Qt.rgba(roleColor.r, roleColor.g, roleColor.b,
    root.active ? 0.26 : (touchArea.pressed ? 0.18 : 0.08))
  border.width: root.active ? 2 : 1
  border.color: Qt.rgba(roleColor.r, roleColor.g, roleColor.b, root.active ? 1.0 : 0.35)

  scale: touchArea.pressed ? 0.97 : 1.0
  Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: Style.space(10)
    spacing: Style.space(6)

    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: Style.space(20)
      spacing: Style.space(6)

      Text {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: root.badge
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: root.roleColor
        opacity: root.active ? 1.0 : 0.85
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Text {
        visible: root.stateText !== ""
        // Bind to the tile, not the RowLayout, to avoid a layout loop.
        Layout.maximumWidth: (root.width - Style.space(20)) * 0.55
        horizontalAlignment: Text.AlignRight
        text: root.stateText
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: root.active ? root.roleColor : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: root.active
      }
    }

    Item { Layout.fillHeight: true }

    Text {
      Layout.fillWidth: true
      text: root.label
      textFormat: Text.PlainText
      color: Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
      elide: Text.ElideRight
    }
  }

  MouseArea {
    id: touchArea
    anchors.fill: parent
    onClicked: root.tapped()
    onPressAndHold: root.longPressed()
  }
}
