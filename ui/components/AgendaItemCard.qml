import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

Rectangle {
  id: root

  property var eventData: ({})
  signal joinClicked(string teamsUrl)
  signal deleteClicked(string eventId)

  readonly property string statusText: String((eventData && eventData.status) || "BUSY")
  readonly property string teamsUrl: String((eventData && eventData.teamsUrl) || "")
  readonly property bool isLocal: !!(eventData && eventData.source === "local")
  readonly property bool isAllDay: !!(eventData && eventData.isAllDay === true)

  readonly property color stripeColor: {
    if (statusText === "REMINDER" || isLocal) return "#e0af68"
    if (statusText === "TENTATIVE") return "#bb9af7"
    if (teamsUrl !== "") return "#9ece6a"
    return Color.accent || "#7aa2f7"
  }
  readonly property color urgentColor: Color.urgent || "#f7768e"

  implicitHeight: Style.space(48)
  implicitWidth: Style.space(280)
  radius: Math.max(Style.space(6), Style.cornerRadius)
  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.06)
  border.width: 1
  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)

  Rectangle {
    width: Style.space(4)
    height: parent.height
    radius: Style.space(2)
    color: root.stripeColor
    anchors.left: parent.left
  }

  RowLayout {
    anchors.fill: parent
    anchors.leftMargin: Style.space(12)
    anchors.rightMargin: Style.space(10)
    spacing: Style.space(10)

    Text {
      visible: !root.isAllDay
      Layout.alignment: Qt.AlignVCenter
      Layout.preferredWidth: Style.space(52)
      text: String((root.eventData && root.eventData.startText) || "--:--")
      color: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    Rectangle {
      visible: root.isAllDay
      Layout.alignment: Qt.AlignVCenter
      height: Style.space(22)
      Layout.preferredWidth: allDayBadgeText.implicitWidth + Style.space(10)
      radius: Style.space(4)
      color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2)
      border.width: 1
      border.color: Color.accent

      Text {
        id: allDayBadgeText
        anchors.centerIn: parent
        text: "ALL DAY"
        color: Color.accent
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Style.font.caption - 1)
        font.bold: true
      }
    }

    ColumnLayout {
      Layout.fillWidth: true
      Layout.alignment: Qt.AlignVCenter
      spacing: 2

      Text {
        Layout.fillWidth: true
        text: String((root.eventData && root.eventData.title) || "Untitled Event")
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
        elide: Text.ElideRight
      }

      Text {
        visible: !!(root.eventData && root.eventData.location)
        Layout.fillWidth: true
        text: String((root.eventData && root.eventData.location) || "")
        color: Color.muted
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Style.font.caption - 1)
        elide: Text.ElideRight
      }
    }

    Rectangle {
      visible: root.teamsUrl !== ""
      Layout.alignment: Qt.AlignVCenter
      width: Style.space(56)
      height: Style.space(28)
      radius: Style.space(6)
      color: Qt.rgba(root.stripeColor.r, root.stripeColor.g, root.stripeColor.b, 0.22)
      border.width: 1
      border.color: root.stripeColor

      Text {
        anchors.centerIn: parent
        text: "JOIN"
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        anchors.fill: parent
        onClicked: root.joinClicked(root.teamsUrl)
      }
    }

    Rectangle {
      visible: root.isLocal
      Layout.alignment: Qt.AlignVCenter
      width: Style.space(28)
      height: Style.space(28)
      radius: Style.space(6)
      color: Qt.rgba(root.urgentColor.r, root.urgentColor.g, root.urgentColor.b, deleteMouseArea.pressed ? 0.35 : 0.16)
      border.width: 1
      border.color: Qt.rgba(root.urgentColor.r, root.urgentColor.g, root.urgentColor.b, 0.4)

      Text {
        anchors.centerIn: parent
        text: "✕"
        color: root.urgentColor
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }

      MouseArea {
        id: deleteMouseArea
        anchors.fill: parent
        onClicked: root.deleteClicked(String((root.eventData && root.eventData.id) || ""))
      }
    }
  }
}
