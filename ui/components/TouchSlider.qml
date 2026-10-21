import QtQuick 6.11
import qs.Commons
import "../theme"

Rectangle {
  id: root

  property string label: "Slider"
  property string valueText: ""
  property int value: 50
  property int minimumValue: 0
  property int maximumValue: 100
  property string accentRole: "accent" // "accent" | "amber" | "green"

  property bool dragging: false
  property int dragValue: value
  readonly property int effectiveValue: dragging ? dragValue : value

  onValueChanged: {
    if (!dragging) dragValue = value
  }

  signal valueMoved(int newValue)
  signal iconTapped()

  readonly property color fillColor: {
    if (accentRole === "amber") return ThemeColors.yellow
    if (accentRole === "green") return ThemeColors.green
    return Color.accent
  }

  readonly property real ratio: {
    var span = Math.max(1, maximumValue - minimumValue)
    return Math.max(0, Math.min(1, (effectiveValue - minimumValue) / span))
  }

  implicitHeight: Style.space(44)
  implicitWidth: Style.space(260)
  radius: Math.max(Style.space(8), Style.cornerRadius)
  color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.85)
  border.width: 1
  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)
  clip: true

  Rectangle {
    width: Math.round(parent.width * root.ratio)
    height: parent.height
    radius: parent.radius
    color: Qt.rgba(root.fillColor.r, root.fillColor.g, root.fillColor.b, 0.26)
  }

  Rectangle {
    x: Math.max(0, Math.min(parent.width - 2, Math.round(parent.width * root.ratio) - 2))
    width: 2
    height: parent.height
    color: root.fillColor
  }

  Item {
    anchors.fill: parent
    anchors.leftMargin: Style.space(14)
    anchors.rightMargin: Style.space(14)

    Text {
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: root.label
      color: Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
    }

    Text {
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: root.dragging ? (String(root.dragValue) + "%") : (root.valueText !== "" ? root.valueText : (String(root.value) + "%"))
      color: Color.foreground
      opacity: 0.85
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  MouseArea {
    anchors.fill: parent

    function updateFromX(mouseX) {
      var clampedRatio = Math.max(0, Math.min(1, mouseX / Math.max(1, width)))
      var nextVal = Math.round(root.minimumValue + clampedRatio * (root.maximumValue - root.minimumValue))
      if (nextVal !== root.dragValue) {
        root.dragValue = nextVal
        root.valueMoved(nextVal)
      }
    }

    onPressed: function(mouse) {
      root.dragging = true
      updateFromX(mouse.x)
    }

    onPositionChanged: function(mouse) {
      if (pressed) updateFromX(mouse.x)
    }

    onReleased: function(mouse) {
      root.dragging = false
    }

    onCanceled: function() {
      root.dragging = false
    }
  }
}
