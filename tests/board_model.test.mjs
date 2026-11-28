// Run: node --test tests/
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../model/BoardModel.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const M = vm.createContext({})
vm.runInContext(source, M)
const plain = (v) => JSON.parse(JSON.stringify(v))

// A Canvas 2D context that records the calls.
function fakeCtx() {
  const calls = []
  const ctx = new Proxy({ calls }, {
    get(target, name) {
      if (name in target) return target[name]
      return (...args) => calls.push([name, ...args])
    },
    set(target, name, value) { calls.push(["set " + String(name), value]); return true },
  })
  return ctx
}

const pen = (n) => ({ tool: "pen", color: "#fff", points: Array.from({ length: n }, (_, i) => [i * 10, 0, 2 + i]) })

test("undo and redo, also for clear", () => {
  let h = M.emptyHistory([])
  h = M.addItem(h, pen(2))
  h = M.addItem(h, pen(3))
  assert.equal(h.items.length, 2)
  h = M.clearAll(h)
  assert.equal(h.items.length, 0)
  h = M.undo(h)              // the clear comes back
  assert.equal(h.items.length, 2)
  h = M.undo(h)
  assert.equal(h.items.length, 1)
  h = M.redo(h)
  assert.equal(h.items.length, 2)
  h = M.addItem(M.undo(h), pen(1)) // a new item drops the redo steps
  assert.equal(h.redo.length, 0)
  assert.equal(M.undo(M.emptyHistory([])).items.length, 0)
})

test("arrowHead points back from the tip", () => {
  const [a, b] = plain(M.arrowHead(0, 0, 100, 0, 10))
  assert.ok(a[0] < 100 && b[0] < 100)
  assert.ok(Math.abs(a[1] + b[1]) < 1e-9) // the two ends mirror on the line
})

test("drawItem: pen segments, growing strokes, marker in one path, shapes", () => {
  let ctx = fakeCtx()
  M.drawItem(ctx, pen(3))
  assert.equal(ctx.calls.filter(c => c[0] === "stroke").length, 3) // the dot + 2 segments
  ctx = fakeCtx()
  M.drawItem(ctx, pen(5), 4)                                          // only the newest point
  assert.equal(ctx.calls.filter(c => c[0] === "stroke").length, 1)
  ctx = fakeCtx()
  M.drawItem(ctx, { tool: "marker", color: "#ff0", points: [[0, 0, 12], [5, 5, 12], [9, 9, 12]] })
  assert.equal(ctx.calls.filter(c => c[0] === "stroke").length, 1)
  assert.ok(ctx.calls.some(c => c[0] === "set globalAlpha" && c[1] === 0.35))
  ctx = fakeCtx()
  M.drawItem(ctx, { tool: "rect", color: "#f00", points: [[10, 20, 3], [0, 0, 3]] })
  assert.deepEqual(ctx.calls.find(c => c[0] === "rect").slice(1), [0, 0, 10, 20])
  ctx = fakeCtx()
  M.drawItem(ctx, { tool: "eraser", color: "#f00", points: [[1, 1, 8]] })
  assert.ok(ctx.calls.some(c => c[0] === "set globalCompositeOperation" && c[1] === "destination-out"))
})

test("board files: version 2 round trip, version 1 strokes, bad items", () => {
  const items = [pen(2), { tool: "arrow", color: "#0f0", points: [[0, 0, 2], [50.04, 9.96, 2]] }]
  const back = plain(M.parseBoard(M.serializeBoard(items, "grid")))
  assert.equal(back.background, "grid")
  assert.deepEqual(back.items[1].points, [[0, 0, 2], [50, 10, 2]])
  const v1 = JSON.stringify({ version: 1, strokes: [{ color: "#abc", erase: true, points: [[1, 2, 3]] }, { color: "#abc", points: [[4, 5, 6]] }] })
  assert.deepEqual(plain(M.parseBoard(v1)).items.map(i => i.tool), ["eraser", "pen"])
  const bad = JSON.stringify({ items: [{ tool: "laser", points: [[1, 1, 1]] }, { tool: "rect", points: [[1, 1, 1]] }, { tool: "pen", points: [["x", 1, 1]] }] })
  assert.equal(M.parseBoard(bad).items.length, 0)
  assert.equal(M.parseBoard("not json").items.length, 0)
})

test("the list of boards: add, rename, remove, select", () => {
  let idx = plain(M.normalizeIndex(null))
  assert.deepEqual(idx.boards, [{ id: "board-1", name: "Board 1" }])
  idx = plain(M.addBoard(idx))
  assert.deepEqual(idx.boards.map(b => b.name), ["Board 1", "Board 2"])
  assert.equal(idx.active, "board-2")
  idx = plain(M.renameBoard(idx, "board-2", "  Sprint   plan "))
  assert.equal(idx.boards[1].name, "Sprint plan")
  assert.equal(plain(M.renameBoard(idx, "board-2", "  ")).boards[1].name, "Sprint plan")
  idx = plain(M.removeBoard(idx, "board-2"))
  assert.deepEqual(idx.boards.map(b => b.id), ["board-1"])
  assert.equal(idx.active, "board-1")
  assert.equal(plain(M.removeBoard(idx, "board-1")).boards.length, 1) // the last board stays
  idx = plain(M.addBoard(M.addBoard(idx)))
  assert.equal(plain(M.selectBoard(idx, "board-1")).active, "board-1")
  let full = idx
  for (let i = 0; i < 20; i++) full = M.addBoard(full)
  assert.equal(plain(full).boards.length, 12)
})

test("undo stack is capped at MAX_UNDO (60)", () => {
  let h = M.emptyHistory([])
  for (let i = 0; i < 75; i++) h = M.addItem(h, pen(1))
  assert.equal(h.items.length, 75)
  assert.equal(h.undo.length, 60)
  h = M.clearAll(h)
  assert.equal(h.undo.length, 60)
})

test("board IDs are monotonic and never reused after deletion", () => {
  let idx = plain(M.normalizeIndex(null))
  idx = plain(M.addBoard(idx)) // board-2
  assert.equal(idx.active, "board-2")
  assert.equal(idx.nextId, 3)
  idx = plain(M.removeBoard(idx, "board-2"))
  assert.equal(idx.nextId, 3)
  idx = plain(M.addBoard(idx))
  assert.equal(idx.active, "board-3")
  assert.deepEqual(idx.boards.map(b => b.id), ["board-1", "board-3"])
  assert.equal(idx.nextId, 4)
})

test("parseBoard enforces stroke point width bounds (0 < w <= 500)", () => {
  const raw = JSON.stringify({
    items: [
      { tool: "pen", color: "#fff", points: [[0, 0, 0], [1, 1, -2], [2, 2, 501], [3, 3, 500], [4, 4, 0.5]] },
      { tool: "pen", color: "#fff", points: [[0, 0, 0], [1, 1, 999]] },
    ]
  })
  const parsed = plain(M.parseBoard(raw))
  assert.equal(parsed.items.length, 1)
  assert.deepEqual(parsed.items[0].points, [[3, 3, 500], [4, 4, 0.5]])
})
