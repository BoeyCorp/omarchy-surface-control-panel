import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import qs.Commons
import "../../model/SurfaceModel.js" as SurfaceModel

// Pen scratchpad with pressure. The pen tip draws with a width from its
// pressure (SurfaceModel.pressureWidth and the firmness curve); the pen's
// eraser end erases; a finger or the mouse draws at a fixed pressure.
// A strip under the canvas graphs the last pressure samples.
ColumnLayout {
  id: root

  property color inkColor: Color.accent || "#7aa2f7"
  property int strokeWidth: 6
  property real firmness: 1.0
  property real lastPressure: 0
  readonly property string notesDir: Quickshell.env("HOME") + "/Pictures/SurfaceNotes"
  readonly property color fg: Color.foreground

  spacing: Style.space(10)

  Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", root.notesDir])

  // ---------------------------------------------------------------- toolbar
  RowLayout {
    Layout.fillWidth: true
    spacing: Style.space(10)

    ChoiceChips {
      options: [{ value: "3", label: "Fine" }, { value: "6", label: "Medium" }, { value: "12", label: "Bold" }]
      value: String(root.strokeWidth)
      onChosen: function(v) { root.strokeWidth = Number(v) }
    }

    ChoiceChips {
      options: [{ value: "0.6", label: "Soft" }, { value: "1", label: "Normal" }, { value: "1.8", label: "Firm" }]
      value: String(root.firmness)
      onChosen: function(v) { root.firmness = Number(v) }
    }

    Row {
      spacing: Style.space(6)
      Repeater {
        model: [Color.accent || "#7aa2f7", "#9ece6a", "#e0af68", Color.urgent || "#f7768e", Color.foreground]
        delegate: Rectangle {
          width: Style.space(30)
          height: width
          radius: width / 2
          color: modelData
          border.width: String(root.inkColor) === String(modelData) ? 3 : 1
          border.color: String(root.inkColor) === String(modelData) ? root.fg : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.3)
          MouseArea { anchors.fill: parent; onClicked: root.inkColor = modelData }
        }
      }
    }

    Item { Layout.fillWidth: true }

    Repeater {
      model: [
        { label: "Undo", act: "undo" },
        { label: "Clear", act: "clear" },
        { label: "Save PNG", act: "save" }
      ]
      delegate: Rectangle {
        Layout.preferredHeight: Style.space(34)
        Layout.preferredWidth: actText.implicitWidth + Style.space(22)
        radius: Style.space(6)
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, actArea.pressed ? 0.18 : 0.07)
        border.width: 1
        border.color: modelData.act === "save" ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)
        Text {
          id: actText
          anchors.centerIn: parent
          text: modelData.label
          color: modelData.act === "save" ? Color.accent : root.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }
        MouseArea {
          id: actArea
          anchors.fill: parent
          onClicked: {
            if (modelData.act === "undo") ink.undo()
            else if (modelData.act === "clear") ink.clear()
            else root.save()
          }
        }
      }
    }
  }

  function save() {
    var path = root.notesDir + "/surface-note-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".png"
    // Grab the card, not the canvas: the canvas is transparent, so a PNG of
    // it alone has no background.
    paper.grabToImage(function(result) {
      var ok = result.saveToFile(path)
      Quickshell.execDetached(["notify-send", "-a", "Surface Control Panel",
        ok ? "Note saved" : "Note not saved", ok ? path : ("Could not write " + path)])
    })
  }

  // ----------------------------------------------------------------- canvas
  Rectangle {
    id: paper
    Layout.fillWidth: true
    Layout.fillHeight: true
    radius: Style.space(8)
    color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.9)
    border.width: 1
    border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.16)
    clip: true

    Canvas {
      id: ink
      anchors.fill: parent

      // strokes: [{color, erase, points: [{x, y, w}]}]
      property var strokes: []
      property var pending: []
      property bool fullRedraw: true
      property var current: null

      function redraw() {
        fullRedraw = true
        pending = []
        requestPaint()
      }

      function clear() {
        strokes = []
        current = null
        redraw()
      }

      function undo() {
        if (strokes.length === 0) return
        strokes.pop()
        current = null
        redraw()
      }

      function begin(pos, pressure, erase) {
        var w = erase ? root.strokeWidth * 4 : SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness)
        current = { color: String(root.inkColor), erase: erase, points: [{ x: pos.x, y: pos.y, w: w }] }
        strokes.push(current)
        // A dot, so a tap still leaves a mark.
        pending.push({ color: current.color, erase: erase, from: { x: pos.x, y: pos.y }, to: { x: pos.x + 0.1, y: pos.y + 0.1 }, w: w })
        requestPaint()
      }

      function extend(pos, pressure) {
        if (!current) return
        var last = current.points[current.points.length - 1]
        var w = current.erase ? root.strokeWidth * 4 : SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness)
        current.points.push({ x: pos.x, y: pos.y, w: w })
        pending.push({ color: current.color, erase: current.erase, from: last, to: { x: pos.x, y: pos.y }, w: (last.w + w) / 2 })
        requestPaint()
      }

      function end() { current = null }

      function drawSegment(ctx, seg) {
        ctx.globalCompositeOperation = seg.erase ? "destination-out" : "source-over"
        ctx.strokeStyle = seg.erase ? "rgba(0,0,0,1)" : seg.color
        ctx.lineWidth = seg.w
        ctx.beginPath()
        ctx.moveTo(seg.from.x, seg.from.y)
        ctx.lineTo(seg.to.x, seg.to.y)
        ctx.stroke()
      }

      onWidthChanged: redraw()
      onHeightChanged: redraw()

      onPaint: {
        var ctx = getContext("2d")
        ctx.lineCap = "round"
        ctx.lineJoin = "round"
        if (!fullRedraw) {
          for (var n = 0; n < pending.length; n++) drawSegment(ctx, pending[n])
          pending = []
          return
        }
        fullRedraw = false
        pending = []
        ctx.globalCompositeOperation = "source-over"
        ctx.clearRect(0, 0, width, height)
        for (var i = 0; i < strokes.length; i++) {
          var s = strokes[i]
          var pts = s.points
          drawSegment(ctx, { color: s.color, erase: s.erase, from: pts[0], to: { x: pts[0].x + 0.1, y: pts[0].y + 0.1 }, w: pts[0].w })
          for (var j = 1; j < pts.length; j++)
            drawSegment(ctx, { color: s.color, erase: s.erase, from: pts[j - 1], to: pts[j], w: (pts[j - 1].w + pts[j].w) / 2 })
        }
        ctx.globalCompositeOperation = "source-over"
      }

      // Pen tip: pressure from the tablet.
      PointHandler {
        id: penTip
        acceptedDevices: PointerDevice.Stylus
        acceptedPointerTypes: PointerDevice.Pen
        onActiveChanged: active ? ink.begin(point.position, point.pressure, false) : ink.end()
        onPointChanged: if (active) {
          root.lastPressure = point.pressure
          graph.add(point.pressure)
          ink.extend(point.position, point.pressure)
        }
      }

      // The eraser end of the pen.
      PointHandler {
        acceptedDevices: PointerDevice.Stylus
        acceptedPointerTypes: PointerDevice.Eraser
        onActiveChanged: active ? ink.begin(point.position, 1, true) : ink.end()
        onPointChanged: if (active) ink.extend(point.position, 1)
      }

      // Finger or mouse: a fixed medium pressure.
      PointHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchScreen
        onActiveChanged: active ? ink.begin(point.position, 0.6, false) : ink.end()
        onPointChanged: if (active) ink.extend(point.position, 0.6)
      }
    }

    Text {
      anchors.centerIn: parent
      visible: ink.strokes.length === 0
      text: "Draw here with the Surface Pen. Press harder for a thicker line.\nTurn the pen over to erase."
      horizontalAlignment: Text.AlignHCenter
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
  }

  // ----------------------------------------------------- pressure graph
  RowLayout {
    Layout.fillWidth: true
    // A fixed strip: without these the graph would take the canvas's height.
    Layout.fillHeight: false
    Layout.preferredHeight: Style.space(54)
    Layout.maximumHeight: Style.space(54)
    spacing: Style.space(10)

    ColumnLayout {
      spacing: 0
      Text {
        text: "PEN PRESSURE"
        color: Color.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
      Text {
        text: Math.round(root.lastPressure * 100) + "%"
        color: root.fg
        font.family: Style.font.family
        font.pixelSize: Style.font.title
        font.bold: true
      }
    }

    Rectangle {
      Layout.fillWidth: true
      Layout.fillHeight: true
      radius: Style.space(6)
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
      clip: true

      Canvas {
        id: graph
        anchors.fill: parent
        anchors.margins: 2
        property var samples: []

        function add(p) {
          samples.push(Math.max(0, Math.min(1, Number(p))))
          if (samples.length > 240) samples.shift()
          requestPaint()
        }

        onPaint: {
          var ctx = getContext("2d")
          ctx.clearRect(0, 0, width, height)
          if (samples.length < 2) return
          ctx.strokeStyle = String(Color.accent)
          ctx.lineWidth = 2
          ctx.beginPath()
          var dx = width / 239
          for (var i = 0; i < samples.length; i++) {
            var x = width - (samples.length - 1 - i) * dx
            var y = height - samples[i] * (height - 2) - 1
            if (i === 0) ctx.moveTo(x, y)
            else ctx.lineTo(x, y)
          }
          ctx.stroke()
        }
      }
    }
  }
}
