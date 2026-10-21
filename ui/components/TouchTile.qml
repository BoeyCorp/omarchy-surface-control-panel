import QtQuick 6.11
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
  Behavior on scale { NumberAnimation { duration: 90 } }

  Column {
    anchors.fill: parent
    anchors.margins: Style.space(10)
    spacing: Style.space(6)

    Item {
      width: parent.width
      height: Style.space(20)

      Text {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: root.badge
        color: root.roleColor
        opacity: root.active ? 1.0 : 0.85
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: root.stateText
        color: root.active ? root.roleColor : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: root.active
      }
    }

    Item { width: 1; height: Math.max(2, parent.height - Style.space(44)) }

    Text {
      width: parent.width
      text: root.label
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
