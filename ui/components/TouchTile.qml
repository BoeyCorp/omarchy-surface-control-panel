import QtQuick 6.11
import qs.Commons

Rectangle {
  id: root

  property string badge: "ACT"
  property string stateText: ""
  property string label: "Action"
  property bool active: false
  property string accentRole: "accent" // "accent" | "green" | "amber" | "urgent"

  signal tapped()
  signal longPressed()

  readonly property color roleColor: {
    if (accentRole === "green") return "#9ece6a"
    if (accentRole === "amber") return "#e0af68"
    if (accentRole === "urgent") return Color.urgent || "#f7768e"
    return Color.accent || "#7aa2f7"
  }

  implicitHeight: Style.space(76)
  implicitWidth: Style.space(140)
  radius: Math.max(Style.space(8), Style.cornerRadius)
  color: root.active
    ? Qt.rgba(roleColor.r, roleColor.g, roleColor.b, 0.22)
    : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, touchArea.pressed ? 0.14 : 0.06)
  border.width: root.active ? 2 : 1
  border.color: root.active
    ? roleColor
    : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)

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
        color: root.active ? root.roleColor : Color.foreground
        opacity: root.active ? 1.0 : 0.78
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: root.stateText
        color: root.active ? root.roleColor : Color.muted
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Style.font.caption - 1)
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
