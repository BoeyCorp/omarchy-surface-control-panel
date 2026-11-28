.pragma library

// The whiteboards of the Whiteboard tab: the drawn items, the undo and redo
// history, the drawing on a Canvas 2D context, the board files and the list
// of boards. Pure functions (drawItem only calls the context it gets).
//
// An item: {tool, color, points: [[x, y, w], ...]}.
//  - pen, eraser: the points of the stroke; w is the width at each point.
//  - marker: the points of the stroke; one width (w of the first point).
//  - line, arrow, rect, ellipse: two points, the start and the end.

var TOOLS = ["pen", "marker", "eraser", "line", "arrow", "rect", "ellipse"]
var SHAPES = ["line", "arrow", "rect", "ellipse"]
var BACKGROUNDS = ["plain", "grid", "dots", "lines"]
var MAX_BOARDS = 12
var MAX_UNDO = 60
var MARKER_ALPHA = 0.35

function isShape(tool) { return SHAPES.indexOf(tool) !== -1 }

// ---------- history ----------
// The history: {items, undo: [action], redo: [action]}. An action is
// {add: item} or {clear: items}.

function _pushUndo(stack, action) {
  var next = stack.concat([action])
  return next.length > MAX_UNDO ? next.slice(next.length - MAX_UNDO) : next
}

function emptyHistory(items) {
  return { items: Array.isArray(items) ? items.slice() : [], undo: [], redo: [] }
}

function addItem(h, item) {
  return { items: h.items.concat([item]), undo: _pushUndo(h.undo, { add: item }), redo: [] }
}

function clearAll(h) {
  if (h.items.length === 0) return h
  return { items: [], undo: _pushUndo(h.undo, { clear: h.items }), redo: [] }
}

function undo(h) {
  if (h.undo.length === 0) return h
  var action = h.undo[h.undo.length - 1]
  var items = action.add ? h.items.slice(0, -1) : action.clear.slice()
  return { items: items, undo: h.undo.slice(0, -1), redo: h.redo.concat([action]) }
}

function redo(h) {
  if (h.redo.length === 0) return h
  var action = h.redo[h.redo.length - 1]
  var items = action.add ? h.items.concat([action.add]) : []
  return { items: items, undo: _pushUndo(h.undo, action), redo: h.redo.slice(0, -1) }
}

// ---------- geometry ----------

// The two ends of an arrow head at (x2, y2), for an arrow from (x1, y1).
function arrowHead(x1, y1, x2, y2, size) {
  var angle = Math.atan2(y2 - y1, x2 - x1)
  var spread = Math.PI / 7
  return [
    [x2 - size * Math.cos(angle - spread), y2 - size * Math.sin(angle - spread)],
    [x2 - size * Math.cos(angle + spread), y2 - size * Math.sin(angle + spread)]
  ]
}

// ---------- drawing ----------

// Draw one item. For a pen or eraser stroke, `from` (default 0) is the
// first new point: only the segments to the new points draw (a stroke that
// grows while the pen moves).
function drawItem(ctx, item, from) {
  var pts = item.points
  if (!pts || pts.length === 0) return
  ctx.save()
  ctx.lineCap = "round"
  ctx.lineJoin = "round"
  ctx.globalCompositeOperation = item.tool === "eraser" ? "destination-out" : "source-over"
  ctx.strokeStyle = item.tool === "eraser" ? "rgba(0,0,0,1)" : item.color
  var tool = item.tool
  if (tool === "pen" || tool === "eraser") {
    var first = Math.max(0, from || 0)
    // A dot at the start, so a tap leaves a mark.
    if (first === 0) {
      ctx.lineWidth = pts[0][2]
      ctx.beginPath()
      ctx.moveTo(pts[0][0], pts[0][1])
      ctx.lineTo(pts[0][0] + 0.1, pts[0][1] + 0.1)
      ctx.stroke()
    }
    // The segments that end at the points from `first` on. Each segment has
    // the mean width of its two points.
    for (var i = Math.max(1, first); i < pts.length; i++) {
      ctx.lineWidth = (pts[i - 1][2] + pts[i][2]) / 2
      ctx.beginPath()
      ctx.moveTo(pts[i - 1][0], pts[i - 1][1])
      ctx.lineTo(pts[i][0], pts[i][1])
      ctx.stroke()
    }
  } else if (tool === "marker") {
    // One path with one width: a see-through stroke has no dark spots where
    // its segments overlap.
    ctx.globalAlpha = MARKER_ALPHA
    ctx.lineWidth = pts[0][2]
    ctx.beginPath()
    ctx.moveTo(pts[0][0], pts[0][1])
    if (pts.length === 1) ctx.lineTo(pts[0][0] + 0.1, pts[0][1] + 0.1)
    for (var j = 1; j < pts.length; j++) ctx.lineTo(pts[j][0], pts[j][1])
    ctx.stroke()
  } else if (isShape(tool) && pts.length >= 2) {
    var a = pts[0], b = pts[pts.length - 1]
    ctx.lineWidth = a[2]
    ctx.beginPath()
    if (tool === "line" || tool === "arrow") {
      ctx.moveTo(a[0], a[1])
      ctx.lineTo(b[0], b[1])
      if (tool === "arrow") {
        var head = arrowHead(a[0], a[1], b[0], b[1], Math.max(12, a[2] * 4))
        ctx.moveTo(head[0][0], head[0][1])
        ctx.lineTo(b[0], b[1])
        ctx.lineTo(head[1][0], head[1][1])
      }
    } else if (tool === "rect") {
      ctx.rect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
    } else {
      var cx = (a[0] + b[0]) / 2, cy = (a[1] + b[1]) / 2
      var rx = Math.max(0.5, Math.abs(b[0] - a[0]) / 2), ry = Math.max(0.5, Math.abs(b[1] - a[1]) / 2)
      ctx.ellipse(cx - rx, cy - ry, rx * 2, ry * 2)
    }
    ctx.stroke()
  }
  ctx.restore()
}

// The background pattern: grid lines, dots, or ruled lines every `step` px.
function drawBackground(ctx, kind, width, height, color, step) {
  ctx.clearRect(0, 0, width, height)
  if (kind !== "grid" && kind !== "dots" && kind !== "lines") return
  var s = Math.max(8, step || 32)
  ctx.save()
  ctx.strokeStyle = color
  ctx.fillStyle = color
  ctx.lineWidth = 1
  if (kind === "dots") {
    for (var x = s; x < width; x += s)
      for (var y = s; y < height; y += s) ctx.fillRect(x - 1, y - 1, 2, 2)
  } else {
    ctx.beginPath()
    for (var ly = s; ly < height; ly += s) { ctx.moveTo(0, ly + 0.5); ctx.lineTo(width, ly + 0.5) }
    if (kind === "grid")
      for (var lx = s; lx < width; lx += s) { ctx.moveTo(lx + 0.5, 0); ctx.lineTo(lx + 0.5, height) }
    ctx.stroke()
  }
  ctx.restore()
}

// ---------- board files ----------

function round1(v) { return Math.round(v * 10) / 10 }

function serializeBoard(items, background) {
  return JSON.stringify({
    version: 2,
    background: BACKGROUNDS.indexOf(background) !== -1 ? background : "plain",
    items: items.map(function(it) {
      return { tool: it.tool, color: it.color,
               points: it.points.map(function(p) { return [round1(p[0]), round1(p[1]), round1(p[2])] }) }
    })
  }) + "\n"
}

// A board file: version 2 ({background, items}), or the first whiteboard
// file (version 1: {strokes: [{color, erase, points: [[x, y, w]]}]}).
// Bad items are dropped. Returns {items, background}.
function parseBoard(text, fallbackColor) {
  var data = null
  try { data = JSON.parse(text) } catch (e) {}
  var out = { items: [], background: "plain" }
  if (!data || typeof data !== "object") return out
  if (BACKGROUNDS.indexOf(data.background) !== -1) out.background = data.background
  var list = Array.isArray(data.items) ? data.items : (Array.isArray(data.strokes) ? data.strokes : [])
  for (var i = 0; i < list.length; i++) {
    var raw = list[i]
    if (!raw || !Array.isArray(raw.points)) continue
    var tool = raw.tool ? String(raw.tool) : (raw.erase === true ? "eraser" : "pen")
    if (TOOLS.indexOf(tool) === -1) continue
    var points = []
    for (var j = 0; j < raw.points.length; j++) {
      var p = raw.points[j]
      if (Array.isArray(p) && p.length === 3
          && p.every(function(v) { return typeof v === "number" && isFinite(v) })
          && p[2] > 0 && p[2] <= 500)
        points.push([p[0], p[1], p[2]])
    }
    if (points.length === 0 || (isShape(tool) && points.length < 2)) continue
    out.items.push({ tool: tool, color: String(raw.color || fallbackColor || "#ffffff"), points: points })
  }
  return out
}

// ---------- the list of boards ----------
// index.json: {version, active, boards: [{id, name}]}.

function normalizeIndex(raw) {
  var list = raw && Array.isArray(raw.boards) ? raw.boards : []
  var boards = []
  var seen = {}
  var maxNum = 0
  for (var i = 0; i < list.length && boards.length < MAX_BOARDS; i++) {
    var b = list[i]
    var id = b && /^board-[0-9]+$/.test(String(b.id)) ? String(b.id) : ""
    if (!id || seen[id]) continue
    seen[id] = true
    var num = Number(id.slice(6))
    if (isFinite(num) && num > maxNum) maxNum = num
    boards.push({ id: id, name: String(b.name || "").trim().slice(0, 40) || ("Board " + (boards.length + 1)) })
  }
  if (boards.length === 0) {
    boards.push({ id: "board-1", name: "Board 1" })
    maxNum = 1
  }
  var active = raw && seen[String(raw.active)] ? String(raw.active) : boards[0].id
  var minNext = maxNum + 1
  var rawNext = raw ? Number(raw.nextId) : NaN
  var nextId = (isFinite(rawNext) && rawNext >= minNext) ? Math.floor(rawNext) : minNext
  return { version: 1, active: active, nextId: nextId, boards: boards }
}

function addBoard(index) {
  var idx = normalizeIndex(index)
  if (idx.boards.length >= MAX_BOARDS) return idx
  var n = idx.nextId
  var ids = idx.boards.map(function(b) { return b.id })
  while (ids.indexOf("board-" + n) !== -1) n++
  var names = idx.boards.map(function(b) { return b.name })
  var k = idx.boards.length + 1
  while (names.indexOf("Board " + k) !== -1) k++
  var board = { id: "board-" + n, name: "Board " + k }
  return { version: 1, active: board.id, nextId: n + 1, boards: idx.boards.concat([board]) }
}

function renameBoard(index, id, name) {
  var idx = normalizeIndex(index)
  var clean = String(name || "").replace(/\s+/g, " ").trim().slice(0, 40)
  if (!clean) return idx
  idx.boards = idx.boards.map(function(b) { return b.id === id ? { id: b.id, name: clean } : b })
  return idx
}

// Remove a board. The last board stays (its drawing is cleared by the view).
// If the active board goes, its left neighbour becomes active.
function removeBoard(index, id) {
  var idx = normalizeIndex(index)
  if (idx.boards.length <= 1) return idx
  var at = idx.boards.map(function(b) { return b.id }).indexOf(id)
  if (at < 0) return idx
  var boards = idx.boards.filter(function(b) { return b.id !== id })
  var active = idx.active === id ? boards[Math.max(0, at - 1)].id : idx.active
  return { version: 1, active: active, nextId: idx.nextId, boards: boards }
}

function selectBoard(index, id) {
  var idx = normalizeIndex(index)
  if (idx.boards.some(function(b) { return b.id === id })) idx.active = id
  return idx
}
