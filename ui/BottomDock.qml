import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

Rectangle {
  id: root

  property string activeTab: "home"
  signal tabSelected(string tabId)

  readonly property var tabs: ["home", "calendar", "deck", "board", "studio"]
  readonly property bool compact: width < Style.space(1000)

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

  Timer {
    id: wheelCooldown
    interval: 220
    repeat: false
  }

  Timer {
    id: wheelReset
    interval: 400
    repeat: false
    onTriggered: dockWheelHandler.accumulated = 0
  }

  WheelHandler {
    id: dockWheelHandler
    target: root
    orientation: Qt.Horizontal | Qt.Vertical
    property real accumulated: 0
    onWheel: function(event) {
      if (wheelCooldown.running) {
        event.accepted = true
        return
      }
      var dy = event.angleDelta.y
      var dx = event.angleDelta.x
      var delta = Math.abs(dy) >= Math.abs(dx) ? dy : dx
      if (delta === 0) return
      accumulated += delta
      wheelReset.restart()
      if (Math.abs(accumulated) >= 120) {
        var forward = accumulated < 0
        accumulated = 0
        wheelReset.stop()
        wheelCooldown.restart()
        root.cycleTab(forward)
      }
      event.accepted = true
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
    spacing: root.compact ? Style.space(6) : Style.space(8)

    Repeater {
      model: [
        { id: "home", label: "Dashboard", shortLabel: "Home" },
        { id: "calendar", label: "Microsoft 365 Calendar", shortLabel: "Calendar" },
        { id: "deck", label: "Macro Shortcut Deck", shortLabel: "Deck" },
        { id: "board", label: "Whiteboard & To-Do", shortLabel: "Board" },
        { id: "studio", label: "Surface & Accessory Settings", shortLabel: "Surface" }
      ]

      delegate: Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: Math.max(Style.space(8), Style.cornerRadius)
        clip: true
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
          width: Math.max(0, parent.width - Style.space(12))
          horizontalAlignment: Text.AlignHCenter
          text: root.compact ? modelData.shortLabel : modelData.label
          textFormat: Text.PlainText
          elide: Text.ElideRight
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
