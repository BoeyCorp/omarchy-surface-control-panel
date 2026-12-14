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
// samples. Qt Quick gives no tilt to QML, so the surfaced daemon reads it
// from the stylus device.
ColumnLayout {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  // The SurfaceService: its pen feel values (the Scratchpad curves) set the
  // pressure and tilt curves. Without it, the defaults apply.
  property var svc: null
  // The Scratchpad page shows the curve sliders next to the pad, so the
  // pad hides its Soft/Normal/Firm and tilt chips (curveChips: false).
  property bool curveChips: true
  property color inkColor: Color.accent
  property int strokeWidth: 6
  readonly property real firmness: svc ? svc.penFirmness : 1.0
  readonly property real minWidth: svc ? svc.penMinWidth : 0.1
  readonly property real tiltFullAngle: svc ? svc.penTiltFullAngle : 70
  readonly property real tiltStartAngle: svc ? svc.penTiltStartAngle : 40
  property real lastPressure: 0
  // Tilt in degrees on each axis (0 = upright), from the daemon's `tilt`
  // events. The daemon reads the stylus only while this pad shows.
  readonly property var daemon: svc ? svc.daemon : null
  readonly property var tiltData: daemon ? daemon.tilt : null
  readonly property real tiltX: tiltData && tiltData.x !== undefined ? Number(tiltData.x) : 0
  readonly property real tiltY: tiltData && tiltData.y !== undefined ? Number(tiltData.y) : 0
  readonly property real tiltAngle: SurfaceModel.tiltAngle(tiltX, tiltY)
  // How much a lean widens the line: 0 = off, 1 = shade, 2 = broad.
  readonly property real tiltShade: svc ? svc.penTiltShade : 2
  // "" when tilt works, else "no-access" or "no-device" (from the script).
  readonly property string tiltError: !daemon || !daemon.ready ? "no-daemon"
    : daemon.tiltWatchError !== "" ? "old-daemon"
    : tiltData && tiltData.error ? String(tiltData.error)
    : !tiltData ? "waiting" : ""
  readonly property string notesDir: Quickshell.env("HOME") + "/Pictures/SurfaceNotes"
  readonly property color fg: Color.foreground

  spacing: Style.space(10)

  // ---------------------------------------------------------------- toolbar
  Flow {
    Layout.fillWidth: true
    spacing: Style.space(8)

    ChoiceChips {
      width: implicitWidth
      options: [{ value: "3", label: strings.t("ink.fine") }, { value: "6", label: strings.t("ink.medium") }, { value: "12", label: strings.t("ink.bold") }]
      value: String(root.strokeWidth)
      onChosen: function(v) { root.strokeWidth = Number(v) }
    }

    ChoiceChips {
      visible: root.curveChips && !!root.svc
      width: implicitWidth
      options: [{ value: "0.6", label: strings.t("studio.soft") }, { value: "1", label: strings.t("home.state.normal") }, { value: "1.8", label: strings.t("studio.firm") }]
      value: String(root.firmness)
      onChosen: function(v) { root.svc.setPenFeel("firmness", Number(v)) }
    }

    ChoiceChips {
      visible: root.curveChips && !!root.svc
      width: implicitWidth
      options: [{ value: "0", label: strings.t("ink.tiltOff") }, { value: "1", label: strings.t("ink.shade") }, { value: "2", label: strings.t("ink.broad") }]
      value: String(root.tiltShade)
      onChosen: function(v) { root.svc.setPenFeel("tiltShade", Number(v)) }
    }

    Row {
      spacing: Style.space(2)
      Repeater {
        model: [Color.accent, ThemeColors.green, ThemeColors.yellow, Color.urgent, Color.foreground]
        delegate: Item {
          width: Style.space(40)
          height: Style.space(40)
          Rectangle {
            anchors.centerIn: parent
            width: Style.space(28)
            height: width
            radius: width / 2
            color: modelData
            border.width: String(root.inkColor) === String(modelData) ? 3 : 1
            border.color: String(root.inkColor) === String(modelData) ? root.fg : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.3)
          }
          MouseArea { anchors.fill: parent; onClicked: root.inkColor = modelData }
        }
      }
    }

    Rectangle {
      readonly property bool canUndo: ink.strokeCount > 0 || ink.canRestoreClear
      width: undoText.implicitWidth + Style.space(22)
      height: Style.space(38)
      radius: Style.space(6)
      opacity: canUndo ? 1 : 0.4
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, undoArea.pressed ? 0.18 : 0.07)
      border.width: 1
      border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)
      Text {
        id: undoText
        anchors.centerIn: parent
        text: strings.t("ink.undo")
        textFormat: Text.PlainText
        color: root.fg
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
      MouseArea {
        id: undoArea
        anchors.fill: parent
        enabled: parent.canUndo
        onClicked: ink.undo()
      }
    }

    ConfirmActionButton {
      width: implicitWidth
      height: Style.space(38)
      idleText: strings.t("ink.clear")
      armedText: strings.t("ink.clearConfirm")
      idleTint: root.fg
      armedTint: Color.urgent
      idleFillAlpha: 0.07
      idleBorderAlpha: 0.18
      horizontalPadding: Style.space(22)
      enabled: ink.strokeCount > 0
      onConfirmed: ink.clear()
    }

    Rectangle {
      width: saveText.implicitWidth + Style.space(22)
      height: Style.space(38)
      radius: Style.space(6)
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, saveArea.pressed ? 0.18 : 0.07)
      border.width: 1
      border.color: Color.accent
      Text {
        id: saveText
        anchors.centerIn: parent
        text: strings.t("ink.savePng")
        textFormat: Text.PlainText
        color: Color.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
      MouseArea {
        id: saveArea
        anchors.fill: parent
        onClicked: root.save()
      }
    }
  }

  // The pen tip's line width: pressure first, then tilt.
  function penWidth(pressure) {
    return SurfaceModel.tiltWidth(SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness, root.minWidth),
      root.tiltAngle, root.tiltShade, root.tiltFullAngle, root.tiltStartAngle)
  }

  // Ask the daemon for tilt while the pad shows.
  Binding {
    target: root.daemon
    property: "tiltWanted"
    value: root.visible
    when: !!root.daemon
  }

  Process {
    id: saveDirProc
    property string pendingPath: ""
    command: ["mkdir", "-p", root.notesDir]
    onExited: function(code) {
      var path = pendingPath
      pendingPath = ""
      if (!path) return
      if (code !== 0) {
        Quickshell.execDetached(["notify-send", "-a", "Surface Control Panel", "--",
          strings.t("notify.noteNotSaved"), strings.t("notify.couldNotCreate").arg(root.notesDir)])
        return
      }
      // Grab the card, not the canvas: the canvas is transparent, so a PNG of
      // it alone has no background.
      paper.grabToImage(function(result) {
        var ok = result.saveToFile(path)
        Quickshell.execDetached(["notify-send", "-a", "Surface Control Panel", "--",
          ok ? strings.t("notify.noteSaved") : strings.t("notify.noteNotSaved"),
          ok ? path : strings.t("notify.couldNotWrite").arg(path)])
      })
    }
  }

  function save() {
    if (saveDirProc.running) return
    saveDirProc.pendingPath = root.notesDir + "/surface-note-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".png"
    saveDirProc.running = true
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

      readonly property int maxStrokes: 2000
      // strokes: [{color, erase, points: [{x, y, w}]}]
      property var strokes: []
      property var clearedStrokes: null
      property int strokeCount: 0
      property bool canRestoreClear: false
      property var pending: []
      property bool fullRedraw: true
      property var current: null
      // Active-pointer lock ("pen" | "eraser" | "touch" | "") so a resting
      // palm never interrupts or overwrites an active stylus stroke.
      property string activePointer: ""

      function syncCounts() {
        strokeCount = strokes.length
        canRestoreClear = !!(clearedStrokes && clearedStrokes.length > 0)
      }

      function redraw() {
        fullRedraw = true
        pending = []
        requestPaint()
      }

      function clear() {
        if (strokes.length === 0) return
        clearedStrokes = strokes.slice()
        strokes = []
        current = null
        activePointer = ""
        syncCounts()
        redraw()
      }

      function undo() {
        if (strokes.length === 0 && clearedStrokes && clearedStrokes.length > 0) {
          strokes = clearedStrokes
          clearedStrokes = null
          current = null
          syncCounts()
          redraw()
          return
        }
        if (strokes.length === 0) return
        strokes.pop()
        current = null
        syncCounts()
        redraw()
      }

      // `pen` is true for the pen tip: only the pen tip uses tilt.
      function begin(pos, pressure, erase, pen) {
        clearedStrokes = null
        var w = erase ? root.strokeWidth * 4
          : pen ? root.penWidth(pressure) : SurfaceModel.pressureWidth(root.strokeWidth, pressure, root.firmness, root.minWidth)
        current = { color: String(root.inkColor), erase: erase, pen: !!pen, points: [{ x: pos.x, y: pos.y, w: w }] }
        if (strokes.length >= maxStrokes) {
          strokes.shift()
          fullRedraw = true
        }
        strokes.push(current)
        syncCounts()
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

      // Pen tip: pressure from the tablet, tilt from the daemon.
      PointHandler {
        id: penTip
        acceptedDevices: PointerDevice.Stylus
        acceptedPointerTypes: PointerDevice.Pen
        onActiveChanged: {
          if (active) {
            if (ink.activePointer === "touch") ink.end()
            ink.activePointer = "pen"
            ink.begin(point.position, point.pressure, false, true)
          } else if (ink.activePointer === "pen") {
            ink.end()
            ink.activePointer = ""
          }
        }
        onPointChanged: if (active && ink.activePointer === "pen") {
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
        onActiveChanged: {
          if (active) {
            if (ink.activePointer === "touch") ink.end()
            ink.activePointer = "eraser"
            ink.begin(point.position, 1, true, false)
          } else if (ink.activePointer === "eraser") {
            ink.end()
            ink.activePointer = ""
          }
        }
        onPointChanged: if (active && ink.activePointer === "eraser") ink.extend(point.position, 1)
      }

      // Finger or mouse: a fixed medium pressure; ignored while stylus is active.
      PointHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchScreen
        onActiveChanged: {
          if (active) {
            if (ink.activePointer !== "") return
            ink.activePointer = "touch"
            ink.begin(point.position, 0.6, false, false)
          } else if (ink.activePointer === "touch") {
            ink.end()
            ink.activePointer = ""
          }
        }
        onPointChanged: if (active && ink.activePointer === "touch") ink.extend(point.position, 0.6)
      }
    }

    Text {
      anchors.centerIn: parent
      width: parent.width - Style.space(24)
      visible: ink.strokeCount === 0
      text: strings.t("ink.drawHereWithTheSurface")
        + (root.tiltShade > 0 && root.tiltError === "" ? "\nLean the pen to shade with its side." : "")
        + "\nTurn the pen over to erase."
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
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
        textFormat: Text.PlainText
        color: gauge.tint
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
      Text {
        text: gauge.valueText
        textFormat: Text.PlainText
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
        property color strokeTint: gauge.tint
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onStrokeTintChanged: requestPaint()

        onPaint: {
          var ctx = getContext("2d")
          ctx.clearRect(0, 0, width, height)
          var samples = gauge.samples
          if (samples.length < 2) return
          ctx.strokeStyle = String(plot.strokeTint)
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
        textFormat: Text.PlainText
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
      title: strings.t("ink.penPressure")
      valueText: Math.round(root.lastPressure * 100) + "%"
      tint: Color.accent
    }

    Gauge {
      id: tiltGauge
      Layout.fillWidth: true
      Layout.fillHeight: true
      title: strings.t("ink.penTilt")
      valueText: root.tiltError === "" ? Math.round(root.tiltAngle) + "\u00b0" : "\u2014"
      tint: ThemeColors.cyan
      note: root.tiltError === "no-access" || root.tiltError === "old-daemon"
        ? strings.t("ink.tiltNeedsUpdate")
        : root.tiltError === "no-device" ? strings.t("ink.tiltNoDevice")
        : root.tiltError === "no-daemon" ? strings.t("ink.tiltNoDaemon") : ""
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
