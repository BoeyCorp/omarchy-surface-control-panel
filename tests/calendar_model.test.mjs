// Run: node --test tests/
// Loads CalendarModel.js (a QML `.pragma library` file) into a Node VM context.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../model/CalendarModel.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const M = vm.createContext({})
vm.runInContext(source, M)

const at = (y, mo, d, h = 0, mi = 0) => new Date(y, mo - 1, d, h, mi).getTime()
const ev = (key, start, end, extra = {}) => ({ dateKey: key, startMs: start, endMs: end, title: key, ...extra })

test("groupEventsByDate puts a multi-day event under each day it covers", () => {
  const conf = ev("2026-10-20", at(2026, 10, 20, 9), at(2026, 10, 22, 17))
  const overnight = ev("2026-10-23", at(2026, 10, 23, 22), at(2026, 10, 24, 2))
  const allDay = ev("2026-10-25", at(2026, 10, 25), at(2026, 10, 26), { isAllDay: true })
  const map = M.groupEventsByDate([conf, overnight, allDay])
  assert.deepEqual(Object.keys(map).sort(), ["2026-10-20", "2026-10-21", "2026-10-22", "2026-10-23", "2026-10-24", "2026-10-25"])
  assert.equal(map["2026-10-21"][0], conf)
  // Ends at midnight: not on the next day.
  assert.equal(map["2026-10-26"], undefined)
})

test("pickNextUpEvent skips cancelled, free, and far-away events", () => {
  const now = at(2026, 10, 21, 9)
  const events = [
    ev("a", at(2026, 10, 21, 10), at(2026, 10, 21, 11), { isCancelled: true }),
    ev("b", at(2026, 10, 21, 10, 30), at(2026, 10, 21, 11), { status: "FREE" }),
    ev("c", at(2026, 10, 25, 10), at(2026, 10, 25, 11)),
    ev("d", at(2026, 10, 21, 13), at(2026, 10, 21, 14)),
  ]
  assert.equal(M.pickNextUpEvent(events, now).title, "d")
  assert.equal(M.pickNextUpEvent([events[2]], now), null)
})

test("isWebUrl and isTeamsUrl refuse other schemes and look-alike hosts", () => {
  assert.equal(M.isWebUrl("https://example.com/x"), true)
  assert.equal(M.isWebUrl("file:///etc/passwd"), false)
  assert.equal(M.isWebUrl("--help"), false)
  assert.equal(M.isWebUrl("javascript:alert(1)"), false)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com/l/meetup-join/19%3a"), true)
  assert.equal(M.isTeamsUrl("https://evil.example/teams.microsoft.com/l/meetup-join"), false)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com.evil.example/l/"), false)
  assert.equal(M.isTeamsUrl("http://teams.microsoft.com/l/"), false)
})

test("eventProgress and formatCountdown", () => {
  assert.equal(M.eventProgress(1000, 2000, 1500), 0.5)
  assert.equal(M.eventProgress(1000, 2000, 500), 0)
  assert.equal(M.eventProgress(1000, 2000, 2500), 0)
  assert.equal(typeof M.formatCountdown(Date.now() + 600000, Date.now() + 1200000, Date.now()), "string")
})

test("syncLabel and syncErrorText keep the pill short", () => {
  assert.equal(M.syncLabel("live", false).kind, "live")
  assert.equal(M.syncLabel("cached (M365)", false).kind, "cached")
  assert.equal(M.syncLabel("live", true).kind, "syncing")
  const error = M.syncLabel("error: <urlopen error [Errno -2] Name or service not known>", false)
  assert.equal(error.label, "● Error • Retry")
  assert.equal(M.syncErrorText("error: timed out"), "Sync failed: timed out")
  assert.equal(M.syncErrorText("live"), "")
})
