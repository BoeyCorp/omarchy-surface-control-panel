// Run: node --test tests/
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../model/TodoModel.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const M = vm.createContext({})
vm.runInContext(source, M)
// JSON round trip: objects from the VM have other prototypes.
const plain = (v) => JSON.parse(JSON.stringify(v))

test("addTask puts a cleaned task on top and skips empty text", () => {
  let list = M.addTask([], "  Buy   milk ", 1000)
  list = M.addTask(list, "Call Sam", 2000)
  assert.deepEqual(plain(list).map(t => t.text), ["Call Sam", "Buy milk"])
  assert.equal(M.addTask(list, "   ", 3000).length, 2)
  assert.equal(M.addTask([], "x".repeat(500), 1).at(0).text.length, 200)
  // Two tasks in the same millisecond get different ids.
  const twins = plain(M.addTask(M.addTask([], "a", 5), "b", 5))
  assert.notEqual(twins[0].id, twins[1].id)
})

test("toggle, remove and clearDone", () => {
  let list = M.addTask(M.addTask([], "a", 1), "b", 2) // b, a
  const a = plain(list)[1].id
  list = M.toggleTask(list, a, 10)
  assert.deepEqual(plain(list).map(t => [t.text, t.done, t.doneMs]), [["b", false, 0], ["a", true, 10]])
  assert.equal(plain(M.toggleTask(list, a, 11))[1].done, false)
  assert.deepEqual(plain(M.clearDone(list)).map(t => t.text), ["b"])
  assert.deepEqual(plain(M.removeTask(list, a)).map(t => t.text), ["b"])
  assert.equal(M.summary(list), "1 open • 1 done")
  assert.equal(M.summary([]), "No tasks")
})

test("sorted shows open tasks first, then the last done first", () => {
  const list = [
    { id: "1", text: "done early", done: true, doneMs: 5 },
    { id: "2", text: "open", done: false },
    { id: "3", text: "done late", done: true, doneMs: 9 },
  ]
  assert.deepEqual(plain(M.sorted(list)).map(t => t.text), ["open", "done late", "done early"])
})

test("normalize drops bad entries from todo.json", () => {
  const raw = { tasks: [{ id: "a", text: "ok" }, { id: "a", text: "dup" }, { text: "no id" }, null, "x", { id: "b", text: " " }] }
  assert.deepEqual(plain(M.normalize(raw)).map(t => t.id), ["a"])
  assert.equal(M.normalize(null).length, 0)
})

test("normalize supports plain arrays, coerces done strictly, and validates finite timestamps", () => {
  const raw = [
    { id: "1", text: "Valid", done: true, createdMs: 1000, doneMs: 2000 },
    { id: "2", text: "String done", done: "true", createdMs: Infinity, doneMs: 500 },
    { id: "3", text: "Bad times", done: true, createdMs: -10, doneMs: NaN },
    { id: {}, text: {} },
    { id: "4", text: 123 },
    ["nested"],
  ]
  const out = plain(M.normalize(raw))
  assert.deepEqual(out, [
    { id: "1", text: "Valid", done: true, createdMs: 1000, doneMs: 2000 },
    { id: "2", text: "String done", done: false, createdMs: 0, doneMs: 0 },
    { id: "3", text: "Bad times", done: true, createdMs: 0, doneMs: 0 },
  ])
})
