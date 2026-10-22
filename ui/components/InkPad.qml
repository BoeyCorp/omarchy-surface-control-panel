import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import "../theme"
import "../../model/SurfaceModel.js" as SurfaceModel

// Pen scratchpad with pressure and tilt. The pen tip draws with a width from
// its pressure (SurfaceModel.pressureWidth and the firmness curve), made wider
// when the pen leans (SurfaceModel.tiltWidth), as a pencil that shades on its
// side. The pen's eraser end erases; a finger or the mouse draws at a fixed
// pressure. Two gauges under the canvas graph the last pressure and tilt
// samples. Qt Quick gives no tilt to QML, so scripts/pen_tilt.py reads it
// from the stylus device.
ColumnLayout {
  id: root

  // The SurfaceService: its pen feel values (the Scratchpad curves) set the
  // pressure and tilt curves. Without it, the defaults apply.
  property var svc: null
  // The Scratchpad page shows the curve sliders next to the pad, so the
  // pad hides its Soft/Normal/Firm and tilt chips (curveChips: false).
  property bool curveChips: true
  property color inkColor: Color.accent
  property int strokeWidth: 6
  readonly property real firmness: svc ? svc.penFirmness : 1.0
  readonly property real minWidth: svc ? svc.penMinWidth : 0.25
  readonly property real tiltFullAngle: svc ? svc.penTiltFullAngle : 60
  property real lastPressure: 0
  // Tilt in degrees on each axis (0 = upright), from scripts/pen_tilt.py.
  property real tiltX: 0
  property real tiltY: 0
  readonly property real tiltAngle: SurfaceModel.tiltAngle(tiltX, tiltY)
  // How much a lean widens the line: 0 = off, 1 = shade, 2 = broad.
  readonly property real tiltShade: svc ? svc.penTiltShade : 1
  // "" when tilt works, else "no-access" or "no-device" (from the script).
  property string tiltError: ""
  readonly property string scriptDir: decodeURIComponent(String(Qt.resolvedUrl("../../scripts")).replace(/^file:\/\//, ""))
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
      visible: root.curveChips && !!root.svc
      options: [{ value: "0.6", label: "Soft" }, { value: "1", label: "Normal" }, { value: "1.8", label: "Firm" }]
      value: String(root.firmness)
      onChosen: function(v) { root.svc.setPenFeel("firmness", Number(v)) }
    }

    ChoiceChips {
      visible: root.curveChips && !!root.svc
      options: [{ value: "0", label: "Tilt off" }, { value: "1", label: "Shade" }, { value: "2", label: "Broad" }]
      value: String(root.tiltShade)
      onChosen: function(v) { root.svc.setPenFeel("tiltShade", Number(v)) }
    }

    Row {
      spacing: Style.space(6)
      Repeater {
        model: [Color.accent, ThemeColors.green, ThemeColors.yellow, Color.urgent, Color.foreground]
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

  // The pen tip's line width: pressure first, then tilt.
  function penWidth(pressure) {
    return SurfaceModel.tiltWidth(SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness, root.minWidth),
      root.tiltAngle, root.tiltShade, root.tiltFullAngle)
  }

  // Reads the tilt while the Scratchpad shows. The script stops with the shell.
  Process {
    id: tiltProc
    running: root.visible
    command: ["python3", root.scriptDir + "/pen_tilt.py"]
    // The script waits for the stylus itself; if it still stops, start it
    // again after a pause while the Scratchpad shows.
    onExited: if (root.visible) tiltRestart.restart()
    stdout: SplitParser {
      onRead: function(line) {
        var msg
        try { msg = JSON.parse(line) } catch (e) { return }
        if (msg.error) {
          root.tiltError = msg.error
          return
        }
        root.tiltError = ""
        root.tiltX = Number(msg.x) || 0
        root.tiltY = Number(msg.y) || 0
      }
    }
  }

  Timer {
    id: tiltRestart
    interval: 3000
    // A new binding (not `running = true`) starts the script and keeps it
    // tied to the page: it still stops when the Scratchpad hides.
    onTriggered: if (!tiltProc.running) tiltProc.running = Qt.binding(function() { return root.visible })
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

      // `pen` is true for the pen tip: only the pen tip uses tilt.
      function begin(pos, pressure, erase, pen) {
        var w = erase ? root.strokeWidth * 4
          : pen ? root.penWidth(pressure) : SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness, root.minWidth)
        current = { color: String(root.inkColor), erase: erase, pen: !!pen, points: [{ x: pos.x, y: pos.y, w: w }] }
        strokes.push(current)
        // A dot, so a tap still leaves a mark.
        pending.push({ color: current.color, erase: erase, from: { x: pos.x, y: pos.y }, to: { x: pos.x + 0.1, y: pos.y + 0.1 }, w: w })
        requestPaint()
      }

      function extend(pos, pressure) {
        if (!current) return
        var last = current.points[current.points.length - 1]
        var w = current.erase ? root.strokeWidth * 4
          : current.pen ? root.penWidth(pressure) : SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness, root.minWidth)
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

      // Pen tip: pressure from the tablet, tilt from pen_tilt.py.
      PointHandler {
        id: penTip
        acceptedDevices: PointerDevice.Stylus
        acceptedPointerTypes: PointerDevice.Pen
        onActiveChanged: active ? ink.begin(point.position, point.pressure, false, true) : ink.end()
        onPointChanged: if (active) {
          root.lastPressure = point.pressure
          pressureGauge.add(point.pressure)
          tiltGauge.add(root.tiltAngle / 90)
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
      text: "Draw here with the Surface Pen. Press harder for a thicker line."
        + (root.tiltShade > 0 && root.tiltError === "" ? "\nLean the pen to shade with its side." : "")
        + "\nTurn the pen over to erase."
      horizontalAlignment: Text.AlignHCenter
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
  }

  // ------------------------------------------------------------ gauges
  // A label, a big value and a graph of the last 240 samples (0..1).
  component Gauge: RowLayout {
    id: gauge
    property string title: ""
    property string valueText: ""
    property string note: ""
    property color tint: Color.accent
    property var samples: []

    function add(v) {
      samples.push(Math.max(0, Math.min(1, Number(v) || 0)))
      if (samples.length > 240) samples.shift()
      plot.requestPaint()
    }

    spacing: Style.space(10)

    ColumnLayout {
      spacing: 0
      Layout.preferredWidth: Style.space(110)
      Text {
        text: gauge.title
        color: gauge.tint
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
      Text {
        text: gauge.valueText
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
        id: plot
        anchors.fill: parent
        anchors.margins: 2
        visible: gauge.note === ""

        onPaint: {
          var ctx = getContext("2d")
          ctx.clearRect(0, 0, width, height)
          var samples = gauge.samples
          if (samples.length < 2) return
          ctx.strokeStyle = String(gauge.tint)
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

      Text {
        anchors.fill: parent
        anchors.margins: Style.space(6)
        visible: gauge.note !== ""
        text: gauge.note
        wrapMode: Text.WordWrap
        verticalAlignment: Text.AlignVCenter
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.6)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }
  }

  RowLayout {
    Layout.fillWidth: true
    // A fixed strip: without these the gauges would take the canvas's height.
    Layout.fillHeight: false
    Layout.preferredHeight: Style.space(54)
    Layout.maximumHeight: Style.space(54)
    spacing: Style.space(16)

    Gauge {
      id: pressureGauge
      Layout.fillWidth: true
      Layout.fillHeight: true
      title: "PEN PRESSURE"
      valueText: Math.round(root.lastPressure * 100) + "%"
      tint: Color.accent
    }

    Gauge {
      id: tiltGauge
      Layout.fillWidth: true
      Layout.fillHeight: true
      title: "PEN TILT"
      valueText: root.tiltError === "" ? Math.round(root.tiltAngle) + "\u00b0" : "\u2014"
      tint: ThemeColors.cyan
      note: root.tiltError === "no-access"
        ? "Tilt needs the updated omarchy-surface package (run packaging/install-local.sh)."
        : root.tiltError === "no-device" ? "No pen with tilt was found." : ""
    }

    // The lean direction: the dot moves from the centre toward the side the
    // pen leans to; the edge of the circle is 90 degrees.
    Rectangle {
      id: compass
      visible: root.tiltError === ""
      Layout.preferredWidth: Style.space(50)
      Layout.preferredHeight: Style.space(50)
      Layout.alignment: Qt.AlignVCenter
      radius: width / 2
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)

      Rectangle {
        width: 1
        height: parent.height - Style.space(10)
        anchors.centerIn: parent
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
      }
      Rectangle {
        width: parent.width - Style.space(10)
        height: 1
        anchors.centerIn: parent
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
      }
      Rectangle {
        readonly property real reach: compass.width / 2 - width / 2 - 2
        width: Style.space(10)
        height: width
        radius: width / 2
        color: ThemeColors.cyan
        x: compass.width / 2 - width / 2 + Math.max(-1, Math.min(1, root.tiltX / 90)) * reach
        y: compass.height / 2 - height / 2 + Math.max(-1, Math.min(1, root.tiltY / 90)) * reach
      }
    }
  }
}
