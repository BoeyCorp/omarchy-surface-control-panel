// Run: node --test tests/
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../model/DeckModel.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const M = vm.createContext({})
vm.runInContext(source, M)

test("normalizeDeck keeps only argv commands of non-empty strings", () => {
  const deck = M.normalizeDeck({ tiles: [
    { label: "ok", command: ["hyprctl", "dispatch", "x"] },
    { label: "object", command: ["sh", { evil: true }] },
    { label: "empty arg", command: ["sh", ""] },
    { label: "string", command: "rm -rf ~" },
    { label: "none" },
  ] })
  const commands = Object.fromEntries(deck.tiles.map((t) => [t.label, JSON.parse(JSON.stringify(t.command))]))
  assert.deepEqual(commands, { ok: ["hyprctl", "dispatch", "x"], object: [], "empty arg": [], string: [], none: [] })
})

test("the default deck is valid", () => {
  const raw = JSON.parse(readFileSync(new URL("../config/default-deck.json", import.meta.url), "utf8"))
  const deck = M.normalizeDeck(raw)
  assert.ok(deck.tiles.length > 0)
  for (const t of deck.tiles) assert.ok(t.action || t.command.length > 0, t.label)
})
