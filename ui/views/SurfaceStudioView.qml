import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import qs.Commons
import "../components"

Item {
  id: root

  property var surfaceService: null
  property color inkColor: Color.accent || "#7aa2f7"
  property int strokeWidth: 4

  RowLayout {
    anchors.fill: parent
    spacing: Style.space(14)

    // Left: Surface Hardware & surfaced Controls
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 95
      radius: Math.max(Style.space(10), Style.cornerRadius)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(10)

        Text {
          text: "SURFACE HARDWARE STUDIO"
          color: Color.accent
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        TouchTile {
          Layout.fillWidth: true
          badge: "PEN"
          stateText: (root.surfaceService && root.surfaceService.penBattery >= 0)
            ? (root.surfaceService.penBattery + "%") : "Paired"
          label: "Surface Slim Pen"
          accentRole: "green"
          active: root.surfaceService ? root.surfaceService.penConnected : true
          onTapped: if (root.surfaceService) root.surfaceService.openSurfaceAccessoryPopup()
        }

        TouchTile {
          Layout.fillWidth: true
          badge: "DIAL"
          stateText: (root.surfaceService && root.surfaceService.dialBattery >= 0)
            ? (root.surfaceService.dialBattery + "%") : "Paired"
          label: "Surface Dial Ring"
          accentRole: "accent"
          active: root.surfaceService ? root.surfaceService.dialConnected : true
          onTapped: if (root.surfaceService) root.surfaceService.openSurfaceAccessoryPopup()
        }

        TouchTile {
          Layout.fillWidth: true
          badge: "IPTSD"
          stateText: "Configure"
          label: "Touch & Palm Rejection"
          accentRole: "amber"
          onTapped: if (root.surfaceService) root.surfaceService.openSurfaceAccessoryPopup()
        }

        Item { Layout.fillHeight: true }
      }
    }

    // Right: Surface Pen & Touch Freehand Scratchpad Canvas
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 145
      radius: Math.max(Style.space(10), Style.cornerRadius)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(10)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Text {
            text: "SURFACE PEN SCRATCHPAD"
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Item { Layout.fillWidth: true }

          // Stroke Width Selector Pills
          Row {
            spacing: Style.space(4)
            Repeater {
              model: [
                { label: "Thin 2px", w: 2 },
                { label: "Med 4px", w: 4 },
                { label: "Bold 8px", w: 8 }
              ]
              delegate: Rectangle {
                height: Style.space(28)
                width: widthPillText.implicitWidth + Style.space(12)
                radius: Style.space(6)
                color: root.strokeWidth === modelData.w
                  ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.28)
                  : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)
                border.width: 1
                border.color: root.strokeWidth === modelData.w
                  ? Color.accent
                  : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)

                Text {
                  id: widthPillText
                  anchors.centerIn: parent
                  text: modelData.label
                  color: Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: root.strokeWidth === modelData.w
                }

                MouseArea {
                  anchors.fill: parent
                  onClicked: root.strokeWidth = modelData.w
                }
              }
            }
          }

          // Ink Color Palette
          Row {
            spacing: Style.space(6)
            Repeater {
              model: ["#7aa2f7", "#9ece6a", "#e0af68", "#f7768e", "#c0caf5"]
              delegate: Rectangle {
                width: Style.space(26)
                height: Style.space(26)
                radius: Style.space(13)
                color: modelData
                border.width: String(root.inkColor) === modelData ? 3 : 1
                border.color: Color.foreground

                MouseArea {
                  anchors.fill: parent
                  onClicked: root.inkColor = modelData
                }
              }
            }
          }

          // Undo Button
          Rectangle {
            height: Style.space(28)
            width: undoText.implicitWidth + Style.space(16)
            radius: Style.space(6)
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, undoMouse.pressed ? 0.2 : 0.1)
            border.width: 1
            border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.2)

            Text {
              id: undoText
              anchors.centerIn: parent
              text: "Undo"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              id: undoMouse
              anchors.fill: parent
              onClicked: inkCanvas.undo()
            }
          }

          // Clear Button
          Rectangle {
            height: Style.space(28)
            width: clearText.implicitWidth + Style.space(16)
            radius: Style.space(6)
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, clearMouse.pressed ? 0.2 : 0.1)
            border.width: 1
            border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.2)

            Text {
              id: clearText
              anchors.centerIn: parent
              text: "Clear"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              id: clearMouse
              anchors.fill: parent
              onClicked: inkCanvas.clearCanvas()
            }
          }

          // Save PNG Button
          Rectangle {
            height: Style.space(28)
            width: saveText.implicitWidth + Style.space(16)
            radius: Style.space(6)
            color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, saveMouse.pressed ? 0.35 : 0.2)
            border.width: 1
            border.color: Color.accent

            Text {
              id: saveText
              anchors.centerIn: parent
              text: "Save PNG"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              id: saveMouse
              anchors.fill: parent
              onClicked: {
                var savePath = Quickshell.env("HOME") + "/Pictures/surface-note-" + Date.now() + ".png"
                inkCanvas.grabToImage(function(result) {
                  result.saveToFile(savePath)
                })
              }
            }
          }
        }

        Rectangle {
          Layout.fillWidth: true
          Layout.fillHeight: true
          radius: Style.space(8)
          color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.9)
          border.width: 1
          border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)
          clip: true

          Canvas {
            id: inkCanvas
            anchors.fill: parent
            property real lastX: 0
            property real lastY: 0
            property var strokeHistory: []
            property var strokes: strokeHistory

            function clearCanvas() {
              strokeHistory = []
              strokes = strokeHistory
              requestPaint()
            }

            function undo() {
              if (strokeHistory.length > 0) {
                strokeHistory.pop()
                strokes = strokeHistory
                requestPaint()
              }
            }

            function redraw() {
              requestPaint()
            }

            onPaint: {
              var ctx = getContext("2d")
              ctx.lineCap = "round"
              ctx.lineJoin = "round"
              ctx.clearRect(0, 0, width, height)

              for (var i = 0; i < strokeHistory.length; i++) {
                var s = strokeHistory[i]
                if (!s || !s.points || s.points.length === 0) continue
                ctx.strokeStyle = s.color || "#7aa2f7"
                ctx.lineWidth = s.width || 3
                ctx.beginPath()
                ctx.moveTo(s.points[0].x, s.points[0].y)
                if (s.points.length === 1) {
                  ctx.lineTo(s.points[0].x + 0.1, s.points[0].y + 0.1)
                } else {
                  for (var j = 1; j < s.points.length; j++) {
                    ctx.lineTo(s.points[j].x, s.points[j].y)
                  }
                }
                ctx.stroke()
              }
            }

            MouseArea {
              anchors.fill: parent
              onPressed: function(mouse) {
                var curStroke = {
                  color: String(root.inkColor),
                  width: root.strokeWidth,
                  points: [{ x: mouse.x, y: mouse.y }]
                }
                inkCanvas.strokeHistory.push(curStroke)
                inkCanvas.strokes = inkCanvas.strokeHistory
                inkCanvas.lastX = mouse.x
                inkCanvas.lastY = mouse.y
                inkCanvas.requestPaint()
              }

              onPositionChanged: function(mouse) {
                if (!pressed) return
                if (inkCanvas.strokeHistory.length === 0) return
                var curStroke = inkCanvas.strokeHistory[inkCanvas.strokeHistory.length - 1]
                curStroke.points.push({ x: mouse.x, y: mouse.y })
                inkCanvas.lastX = mouse.x
                inkCanvas.lastY = mouse.y
                inkCanvas.requestPaint()
              }

              onReleased: function(mouse) {
                inkCanvas.requestPaint()
              }
            }
          }
        }
      }
    }
  }
}
