import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import "../theme"
import "../../model/BoardModel.js" as Board
import "../../model/SurfaceModel.js" as SurfaceModel

// One whiteboard: a tool rail (pen, marker, eraser, line, arrow, box,
// circle), a toolbar (size, colour, background, undo, redo, clear, save) and
// the board. The board file (`storePath`) keeps the items and the background;
// a new path loads another board.
//
// Layers: the background pattern, the ink (the finished items; pen and
// eraser strokes draw here while they grow) and a live layer (the marker
// stroke or the shape while it is drawn, then it goes to the ink).
ColumnLayout {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  // The SurfaceService: the pen feel values (pressure and tilt curves) and
  // the daemon (pen tilt).
  property var svc: null
  property string storePath: ""
  // Extra controls attached to the bottom edge of the board (the board tabs).
  default property alias footer: footerRow.data
  // The board's colours, for tabs that join it.
  readonly property color paperColor: paper.color
  readonly property color paperBorder: paper.border.color

  property string tool: "pen"
  property color inkColor: Color.accent
  property int size: 6
  property string background: "plain"
  property var history: Board.emptyHistory([])
  // The item being drawn, or null.
  property var current: null
  // Active-pointer lock ("pen" | "eraser" | "touch" | "") so a resting palm
  // never clobbers or ends an active stylus stroke.
  property string activePointer: ""

  readonly property color fg: Color.foreground
  readonly property string notesDir: Quickshell.env("HOME") + "/Pictures/SurfaceNotes"

  // Pen feel and tilt, as on the Scratchpad.
  readonly property var daemon: svc ? svc.daemon : null
  readonly property var tiltData: daemon ? daemon.tilt : null
  readonly property real tiltAngle: tiltData && tiltData.x !== undefined
    ? SurfaceModel.tiltAngle(Number(tiltData.x), Number(tiltData.y)) : 0

  Binding {
    target: root.daemon
    property: "tiltWanted"
    value: root.visible
    when: !!root.daemon
  }

  spacing: Style.space(10)

  function penWidth(pressure, pen) {
    var w = SurfaceModel.pressureWidth(root.size, pressure, svc ? svc.penFirmness : 1, svc ? svc.penMinWidth : 0.1)
    if (!pen || !svc) return w
    return SurfaceModel.tiltWidth(w, root.tiltAngle, svc.penTiltShade, svc.penTiltFullAngle, svc.penTiltStartAngle)
  }

  function widthFor(tool, pressure, pen) {
    if (tool === "pen") return root.penWidth(pressure, pen)
    if (tool === "marker") return root.size * 3.5
    if (tool === "eraser") return root.size * 4
    return Math.max(2, root.size * 0.6)
  }

  // ------------------------------------------------------------ drawing
  function begin(pos, pressure, eraserEnd, pen) {
    var tool = eraserEnd ? "eraser" : root.tool
    root.current = {
      tool: tool,
      color: String(root.inkColor),
      points: [[pos.x, pos.y, root.widthFor(tool, pressure, pen)]],
      pen: !!pen
    }
    if (tool === "pen" || tool === "eraser") ink.queue(root.current, 0)
    else live.requestPaint()
  }

  function extend(pos, pressure) {
    var item = root.current
    if (!item) return
    var point = [pos.x, pos.y, root.widthFor(item.tool, pressure, item.pen)]
    if (Board.isShape(item.tool)) {
      item.points = [item.points[0], point]
      live.requestPaint()
    } else {
      item.points.push(point)
      if (item.tool === "marker") live.requestPaint()
      else ink.queue(item, item.points.length - 1)
    }
  }

  function end() {
    var item = root.current
    root.current = null
    if (!item) return
    var keep = { tool: item.tool, color: item.color, points: item.points }
    // A tap with a shape tool makes no shape.
    if (Board.isShape(item.tool) && item.points.length < 2) {
      live.requestPaint()
      return
    }
    if (item.tool === "marker" || Board.isShape(item.tool)) ink.queue(keep, 0)
    live.requestPaint()
    root.history = Board.addItem(root.history, keep)
    storeTimer.restart()
  }

  function undo() { root.setHistory(Board.undo(root.history)) }
  function redo() { root.setHistory(Board.redo(root.history)) }
  function clearBoard() { root.setHistory(Board.clearAll(root.history)) }

  function setHistory(h) {
    root.history = h
    ink.redraw()
    storeTimer.restart()
  }

  function setBackground(kind) {
    root.background = kind
    storeTimer.restart()
  }

  // ---------------------------------------------------------- the file
  // Write the board now, if a write waits. The view calls it before it
  // changes the board, and changes the board on `flushed` (true is
  // returned) or at once (false): the write must finish on the old path.
  signal flushed()
  property bool flushing: false
  property string activeStorePath: ""

  function syncStorePath() {
    if (!root.flushing && root.activeStorePath !== root.storePath) {
      root.activeStorePath = root.storePath
    }
  }

  onStorePathChanged: syncStorePath()
  onFlushingChanged: if (!flushing) syncStorePath()
  Component.onCompleted: syncStorePath()
  Component.onDestruction: {
    if (storeTimer.running && root.activeStorePath !== "") {
      storeTimer.stop()
      root.writeBoard()
    }
  }

  function flush() {
    if (!storeTimer.running || root.activeStorePath === "") return false
    storeTimer.stop()
    root.flushing = true
    root.writeBoard()
    return true
  }

  // The board goes away (the view deletes it): drop the write that waits,
  // or it would make the file again.
  function dropPending() {
    storeTimer.stop()
    root.flushing = false
  }

  function writeBoard() {
    if (root.activeStorePath !== "") store.setText(Board.serializeBoard(root.history.items, root.background))
  }

  Timer {
    id: storeTimer
    interval: 800
    onTriggered: root.writeBoard()
  }

  FileView {
    id: store
    path: root.activeStorePath
    printErrors: false
    atomicWrites: true
    onLoaded: root.takeBoard(Board.parseBoard(text(), String(Color.accent)))
    onLoadFailed: root.takeBoard({ items: [], background: "plain" })
    onSaved: if (root.flushing) { root.flushing = false; root.flushed() }
    onSaveFailed: if (root.flushing) { root.flushing = false; root.flushed() }
  }

  // A loaded board (a new path): a new history. A load that follows our own
  // write (the same path) changes nothing.
  property string loadedPath: ""
  function takeBoard(board) {
    if (root.loadedPath === root.activeStorePath) return
    root.loadedPath = root.activeStorePath
    root.current = null
    root.activePointer = ""
    root.history = Board.emptyHistory(board.items)
    root.background = board.background
    ink.redraw()
    live.requestPaint()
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
          strings.t("notify.boardNotSaved"), strings.t("notify.couldNotCreate").arg(root.notesDir)])
        return
      }
      paper.grabToImage(function(result) {
        var ok = result.saveToFile(path)
        Quickshell.execDetached(["notify-send", "-a", "Surface Control Panel", "--",
          ok ? strings.t("notify.boardSaved") : strings.t("notify.boardNotSaved"),
          ok ? path : strings.t("notify.couldNotWrite").arg(path)])
      })
    }
  }

  function save() {
    if (saveDirProc.running) return
    saveDirProc.pendingPath = root.notesDir + "/whiteboard-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".png"
    saveDirProc.running = true
  }

  // ------------------------------------------------------------- parts
  component ToolButton: Rectangle {
    id: btn
    property string text: ""
    // A Nerd Font icon over the label (the tool rail); empty: the label only.
    property string icon: ""
    property real iconRotation: 0
    property real iconScale: 1
    property bool selected: false
    property color tint: root.fg
    signal clicked()
    implicitHeight: Style.space(40)
    implicitWidth: Math.max(Style.space(44), btnText.implicitWidth + Style.space(20))
    radius: Style.space(6)
    opacity: enabled ? 1 : 0.4
    color: selected ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, btnArea.pressed ? 0.4 : 0.26)
      : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, btnArea.pressed ? 0.16 : 0.06)
    border.width: 1
    border.color: selected ? Color.accent : Qt.rgba(tint.r, tint.g, tint.b, 0.2)
    Column {
      anchors.centerIn: parent
      spacing: Style.space(2)
      Text {
        visible: btn.icon !== ""
        anchors.horizontalCenter: parent.horizontalCenter
        text: btn.icon
        textFormat: Text.PlainText
        rotation: btn.iconRotation
        scale: btn.iconScale
        color: btn.selected ? Color.accent : btn.tint
        font.family: Style.font.family
        font.pixelSize: Style.font.title + 8
      }
      Text {
        id: btnText
        anchors.horizontalCenter: parent.horizontalCenter
        text: btn.text
        textFormat: Text.PlainText
        color: btn.selected ? Color.accent : btn.tint
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }
    MouseArea { id: btnArea; anchors.fill: parent; onClicked: btn.clicked() }
  }

  // ----------------------------------------------------------- toolbar
  Flow {
    Layout.fillWidth: true
    spacing: Style.space(8)

    Row {
      spacing: Style.space(6)
      Repeater {
        model: [{ v: 3, l: strings.t("ink.fine") }, { v: 6, l: strings.t("ink.medium") }, { v: 12, l: strings.t("ink.bold") }]
        delegate: ToolButton {
          width: implicitWidth
          height: Style.space(40)
          text: modelData.l
          selected: root.size === modelData.v
          onClicked: root.size = modelData.v
        }
      }
    }

    Row {
      spacing: Style.space(2)
      Repeater {
        model: [Color.accent, ThemeColors.green, ThemeColors.yellow, Color.urgent, ThemeColors.magenta, Color.foreground]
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
          MouseArea {
            anchors.fill: parent
            onClicked: {
              root.inkColor = modelData
              if (root.tool === "eraser") root.tool = "pen"
            }
          }
        }
      }
    }

    Row {
      spacing: Style.space(6)
      Repeater {
        model: [{ v: "plain", l: strings.t("canvas.bg.plain") }, { v: "grid", l: strings.t("canvas.bg.grid") },
                { v: "dots", l: strings.t("canvas.bg.dots") }, { v: "lines", l: strings.t("canvas.bg.lines") }]
        delegate: ToolButton {
          width: implicitWidth
          height: Style.space(40)
          text: modelData.l
          selected: root.background === modelData.v
          onClicked: root.setBackground(modelData.v)
        }
      }
    }

    Row {
      spacing: Style.space(6)
      ToolButton { width: implicitWidth; height: Style.space(40); text: strings.t("ink.undo"); enabled: root.history.undo.length > 0; onClicked: root.undo() }
      ToolButton { width: implicitWidth; height: Style.space(40); text: strings.t("canvas.redo"); enabled: root.history.redo.length > 0; onClicked: root.redo() }
      // Clear in two taps. Undo brings the board back.
      ConfirmActionButton {
        width: implicitWidth
        height: Style.space(40)
        idleText: strings.t("ink.clear")
        armedText: strings.t("ink.clearConfirm")
        idleTint: root.fg
        armedTint: Color.urgent
        idleFillAlpha: 0.06
        idleBorderAlpha: 0.2
        horizontalPadding: Style.space(20)
        minIdleWidth: Style.space(44)
        enabled: root.history.items.length > 0
        onConfirmed: root.clearBoard()
      }
      ToolButton { width: implicitWidth; height: Style.space(40); text: strings.t("ink.savePng"); tint: Color.accent; onClicked: root.save() }
    }
  }

  // ------------------------------------------------- tool rail + board
  RowLayout {
    Layout.fillWidth: true
    Layout.fillHeight: true
    spacing: Style.space(10)

    ColumnLayout {
      Layout.alignment: Qt.AlignTop
      spacing: Style.space(6)
      Repeater {
        // Nerd Font (Material Design) icons. Line: a minus sign, turned.
        model: [
          { v: "pen", l: strings.t("canvas.tool.pen"), i: "\udb80\udfeb" },
          { v: "marker", l: strings.t("canvas.tool.marker"), i: "\udb81\ude52" },
          { v: "eraser", l: strings.t("canvas.tool.eraser"), i: "\udb80\uddfe" },
          { v: "line", l: strings.t("canvas.tool.line"), i: "\udb80\udf74", r: -45, s: 1.6 },
          { v: "arrow", l: strings.t("canvas.tool.arrow"), i: "\udb80\udc5c" },
          { v: "rect", l: strings.t("canvas.tool.box"), i: "\udb81\udf63" },
          { v: "ellipse", l: strings.t("canvas.tool.circle"), i: "\udb81\udf66" }
        ]
        delegate: ToolButton {
          Layout.preferredWidth: Style.space(72)
          Layout.preferredHeight: Style.space(58)
          icon: modelData.i
          iconRotation: modelData.r || 0
          iconScale: modelData.s || 1
          text: modelData.l
          selected: root.tool === modelData.v
          onClicked: root.tool = modelData.v
        }
      }
    }

    // The board, with the tabs attached to its bottom edge.
    ColumnLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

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
          id: pattern
          anchors.fill: parent
          property string kind: root.background
          property color fgColor: root.fg
          onKindChanged: requestPaint()
          onFgColorChanged: requestPaint()
          onWidthChanged: requestPaint()
          onHeightChanged: requestPaint()
          onPaint: Board.drawBackground(getContext("2d"), kind, width, height,
            String(Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.12)), Style.space(32))
        }

        Canvas {
          id: ink
          anchors.fill: parent
          property bool fullRedraw: true
          // Coalesced [{item, from}] entries: each item appears at most once
          // per paint with its lowest pending `from` index (O(K) instead of O(K^2)).
          property var pendingOps: []

          function queue(item, from) {
            for (var i = 0; i < pendingOps.length; i++) {
              if (pendingOps[i].item === item) {
                if (from < pendingOps[i].from) pendingOps[i].from = from
                requestPaint()
                return
              }
            }
            pendingOps.push({ item: item, from: from })
            requestPaint()
          }

          function redraw() {
            fullRedraw = true
            pendingOps = []
            requestPaint()
          }

          onWidthChanged: redraw()
          onHeightChanged: redraw()

          onPaint: {
            var ctx = getContext("2d")
            if (fullRedraw) {
              fullRedraw = false
              pendingOps = []
              ctx.clearRect(0, 0, width, height)
              var items = root.history.items
              for (var i = 0; i < items.length; i++) Board.drawItem(ctx, items[i])
              // A pen stroke that is still on the board.
              if (root.current && (root.current.tool === "pen" || root.current.tool === "eraser"))
                Board.drawItem(ctx, root.current)
              return
            }
            var list = pendingOps
            pendingOps = []
            for (var n = 0; n < list.length; n++) Board.drawItem(ctx, list[n].item, list[n].from)
          }
        }

        Canvas {
          id: live
          anchors.fill: parent
          onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            var item = root.current
            if (item && (item.tool === "marker" || Board.isShape(item.tool))) Board.drawItem(ctx, item)
          }
        }

        // Pen tip: pressure from the tablet, tilt from the daemon.
        PointHandler {
          acceptedDevices: PointerDevice.Stylus
          acceptedPointerTypes: PointerDevice.Pen
          onActiveChanged: {
            if (active) {
              if (root.activePointer === "touch") root.end()
              root.activePointer = "pen"
              root.begin(point.position, point.pressure, false, true)
            } else if (root.activePointer === "pen") {
              root.end()
              root.activePointer = ""
            }
          }
          onPointChanged: if (active && root.activePointer === "pen") root.extend(point.position, point.pressure)
        }

        // The eraser end of the pen: erases with every tool.
        PointHandler {
          acceptedDevices: PointerDevice.Stylus
          acceptedPointerTypes: PointerDevice.Eraser
          onActiveChanged: {
            if (active) {
              if (root.activePointer === "touch") root.end()
              root.activePointer = "eraser"
              root.begin(point.position, 1, true, false)
            } else if (root.activePointer === "eraser") {
              root.end()
              root.activePointer = ""
            }
          }
          onPointChanged: if (active && root.activePointer === "eraser") root.extend(point.position, 1)
        }

        // Finger or mouse: the chosen tool, at a fixed medium pressure;
        // ignored while a stylus pointer owns the active stroke.
        PointHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchScreen
          onActiveChanged: {
            if (active) {
              if (root.activePointer !== "") return
              root.activePointer = "touch"
              root.begin(point.position, 0.6, false, false)
            } else if (root.activePointer === "touch") {
              root.end()
              root.activePointer = ""
            }
          }
          onPointChanged: if (active && root.activePointer === "touch") root.extend(point.position, 0.6)
        }

        Text {
          anchors.centerIn: parent
          width: parent.width - Style.space(24)
          visible: root.history.items.length === 0 && !root.current
          text: strings.t("canvas.drawWithTheSurfacePen")
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          horizontalAlignment: Text.AlignHCenter
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      // The tabs start after the board's round corner. topMargin -1: the
      // current tab covers the board's bottom border, so tab and board join.
      RowLayout {
        id: footerRow
        Layout.fillWidth: true
        Layout.leftMargin: Style.space(10)
        Layout.rightMargin: Style.space(10)
        Layout.topMargin: -1
        spacing: Style.space(4)
      }
    }
  }
}
