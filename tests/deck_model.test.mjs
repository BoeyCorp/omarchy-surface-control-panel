// Run: node --test tests/
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../model/DeckModel.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const M = vm.createContext({})
vm.runInContext(source, M)

test("normalizeDeck requires non-empty argv[0] and allows empty strings in argv[1..]", () => {
  const deck = M.normalizeDeck({ tiles: [
    { label: "ok", command: ["hyprctl", "dispatch", "x"] },
    { label: "object", command: ["sh", { evil: true }] },
    { label: "empty arg", command: ["sh", ""] },
    { label: "empty bin", command: ["", "arg"] },
    { label: "string", command: "rm -rf ~" },
    { label: "none" },
  ] })
  const commands = Object.fromEntries(deck.tiles.map((t) => [t.label, JSON.parse(JSON.stringify(t.command))]))
  assert.deepEqual(commands, {
    ok: ["hyprctl", "dispatch", "x"],
    object: [],
    "empty arg": ["sh", ""],
    "empty bin": [],
    string: [],
    none: [],
  })
})

test("normalizeDeck sanitizes categories and ensures 'all' exists", () => {
  const cleaned = plain(M.normalizeDeck({
    categories: [null, { id: "", label: "Bad" }, { id: "ws", label: "WS" }, { id: "ws", label: "Dup" }, "nope"],
    tiles: []
  }))
  assert.deepEqual(cleaned.categories, [
    { id: "all", label: "All Shortcuts" },
    { id: "ws", label: "WS" },
  ])
  const fallback = plain(M.normalizeDeck({ categories: [null, {}], tiles: [] }))
  assert.equal(fallback.categories[0].id, "all")
  assert.ok(fallback.categories.length >= 4)
})

test("filterTiles filters by category and handles invalid input", () => {
  const tiles = [
    { id: "1", category: "ws" },
    { id: "2", category: "m365" },
    { id: "3", category: "ws" },
  ]
  assert.deepEqual(plain(M.filterTiles(tiles, "all")).map(t => t.id), ["1", "2", "3"])
  assert.deepEqual(plain(M.filterTiles(tiles, "")).map(t => t.id), ["1", "2", "3"])
  assert.deepEqual(plain(M.filterTiles(tiles, "ws")).map(t => t.id), ["1", "3"])
  assert.deepEqual(plain(M.filterTiles(null, "ws")), [])
})

test("the default deck is valid", () => {
  const raw = JSON.parse(readFileSync(new URL("../config/default-deck.json", import.meta.url), "utf8"))
  const deck = M.normalizeDeck(raw)
  assert.ok(deck.tiles.length > 0)
  for (const t of deck.tiles) assert.ok(t.action || t.command.length > 0, t.label)
})

// JSON round trip: objects from the VM have other prototypes.
const plain = (v) => JSON.parse(JSON.stringify(v))
const deck = () => ({ version: 1, categories: [{ id: "all", label: "All" }, { id: "ws", label: "WS" }],
  tiles: [
    { id: "a", label: "A", category: "ws", command: ["a"] },
    { id: "b", label: "B", category: "other", action: "outlook-show", custom: 1 },
    { id: "c", label: "C", category: "ws", command: ["c"] },
  ] })

test("saveTile changes a tile in place and keeps unknown fields", () => {
  const out = plain(M.saveTile(deck(), { id: "b", label: "B2" }))
  assert.equal(out.tiles[1].label, "B2")
  assert.equal(out.tiles[1].custom, 1)
  assert.equal(out.tiles[1].action, "outlook-show")
  // A command replaces a built-in action.
  assert.equal(plain(M.saveTile(deck(), { id: "b", command: ["x"] })).tiles[1].action, undefined)
})

test("saveTile adds a tile with a new id; the input deck stays the same", () => {
  const input = deck()
  const out = plain(M.saveTile(input, { label: "New", command: ["n"] }))
  assert.equal(out.tiles.length, 4)
  assert.equal(out.tiles[3].id, "tile-4")
  assert.equal(input.tiles.length, 3)
})

test("removeTile and moveTile", () => {
  assert.deepEqual(plain(M.removeTile(deck(), "b")).tiles.map(t => t.id), ["a", "c"])
  // In "ws", a and c are neighbours: they swap, b stays in its place.
  assert.deepEqual(plain(M.moveTile(deck(), "c", -1, "ws")).tiles.map(t => t.id), ["c", "b", "a"])
  assert.deepEqual(plain(M.moveTile(deck(), "b", 1, "all")).tiles.map(t => t.id), ["a", "c", "b"])
  assert.deepEqual(plain(M.moveTile(deck(), "a", -1, "all")).tiles.map(t => t.id), ["a", "b", "c"])
})

test("parseCommand splits like a shell and formatCommand reads back", () => {
  assert.deepEqual(plain(M.parseCommand(`hyprctl dispatch "hl.dsp.focus({ workspace = \\"1\\" })"`)),
    ["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "1" })'])
  assert.deepEqual(plain(M.parseCommand("  a 'b c'  d\\ e ")), ["a", "b c", "d e"])
  assert.deepEqual(plain(M.parseCommand('a ""')), ["a", ""])
  assert.equal(M.parseCommand('a "open'), null)
  assert.deepEqual(plain(M.parseCommand("")), [])
  for (const argv of [["omarchy-launch-browser", "https://x.y/z?a=1&b=2"], ["sh", "-c", 'echo "$HOME"'], ["a b", "c\\d"]])
    assert.deepEqual(plain(M.parseCommand(M.formatCommand(argv))), argv)
})

test("tiles without an id keep the id that the deck view shows", () => {
  const raw = { tiles: [{ label: "X", command: ["x"] }, { label: "Y", command: ["y"] }] }
  assert.equal(M.normalizeDeck(raw).tiles[1].id, "tile-1")
  const out = plain(M.saveTile(raw, { id: "tile-1", label: "Y2" }))
  assert.deepEqual(out.tiles.map(t => t.label), ["X", "Y2"])
})

test("saveTile guards null items and removes stale command when saving action", () => {
  const input = { version: 1, tiles: [null, { id: "a", label: "A", command: ["old"] }] }
  assert.equal(plain(M.saveTile(input, null)).tiles.length, 2)
  assert.equal(plain(M.saveTile(input, "bad")).tiles.length, 2)
  const switched = plain(M.saveTile(input, { id: "a", action: "outlook-show" }))
  assert.equal(switched.tiles[1].action, "outlook-show")
  assert.equal(switched.tiles[1].command, undefined)
})

test("moveTile with delta 0 leaves tile order unchanged", () => {
  assert.deepEqual(plain(M.moveTile(deck(), "b", 0, "all")).tiles.map(t => t.id), ["a", "b", "c"])
})
