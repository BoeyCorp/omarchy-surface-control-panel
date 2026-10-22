import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

Rectangle {
  id: root

  property string activeTab: "home"
  signal tabSelected(string tabId)

  readonly property var tabs: ["home", "calendar", "deck", "board", "studio"]

  function cycleTab(forward) {
    var idx = tabs.indexOf(root.activeTab)
    if (idx === -1) idx = 0
    if (forward) {
      idx = (idx + 1) % tabs.length
    } else {
      idx = (idx - 1 + tabs.length) % tabs.length
    }
    root.tabSelected(tabs[idx])
  }

  implicitHeight: Style.space(54)
  radius: Math.max(Style.space(10), Style.cornerRadius)
  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
  border.width: 1
  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)

  WheelHandler {
    id: dockWheelHandler
    target: root
    orientation: Qt.Horizontal | Qt.Vertical
    onWheel: function(event) {
      var dy = event.angleDelta.y
      var dx = event.angleDelta.x
      var delta = Math.abs(dy) >= Math.abs(dx) ? dy : dx
      if (delta < 0) {
        root.cycleTab(true)
      } else if (delta > 0) {
        root.cycleTab(false)
      }
    }
  }

  DragHandler {
    id: dockSwipeHandler
    target: null
    xAxis.enabled: true
    yAxis.enabled: false
    property real startX: 0
    // The last position during the drag: on release the centroid resets,
    // so it cannot give the direction.
    property real lastX: 0
    onCentroidChanged: if (active) lastX = centroid.position.x
    onActiveChanged: {
      if (active) {
        startX = centroid.position.x
        lastX = startX
      } else {
        var dx = lastX - startX
        if (Math.abs(dx) > 30) {
          if (dx < 0) {
            root.cycleTab(true)
          } else {
            root.cycleTab(false)
          }
        }
      }
    }
  }

  RowLayout {
    anchors.fill: parent
    anchors.margins: Style.space(6)
    spacing: Style.space(8)

    Repeater {
      model: [
        { id: "home", label: "Dashboard" },
        { id: "calendar", label: "Microsoft 365 Calendar" },
        { id: "deck", label: "Macro Shortcut Deck" },
        { id: "board", label: "Whiteboard & To-Do" },
        { id: "studio", label: "Surface & Accessory Settings" }
      ]

      delegate: Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: Math.max(Style.space(8), Style.cornerRadius)
        readonly property bool isCurrent: root.activeTab === modelData.id

        color: isCurrent
          ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
          : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
        border.width: isCurrent ? 2 : 1
        border.color: isCurrent
          ? Color.accent
          : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)

        Text {
          anchors.centerIn: parent
          text: modelData.label
          color: Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: parent.isCurrent
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.tabSelected(modelData.id)
        }
      }
    }
  }
}
