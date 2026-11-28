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

test("pickNextUpEvent skips cancelled, free, all-day, declined, and far-away events", () => {
  const now = at(2026, 10, 21, 9)
  const events = [
    ev("a", at(2026, 10, 21, 10), at(2026, 10, 21, 11), { isCancelled: true }),
    ev("b", at(2026, 10, 21, 10, 30), at(2026, 10, 21, 11), { status: "FREE" }),
    ev("allday", at(2026, 10, 21, 0), at(2026, 10, 22, 0), { isAllDay: true }),
    ev("declined", at(2026, 10, 21, 11), at(2026, 10, 21, 12), { response: "Declined" }),
    ev("c", at(2026, 10, 25, 10), at(2026, 10, 25, 11)),
    ev("d", at(2026, 10, 21, 13), at(2026, 10, 21, 14)),
  ]
  assert.equal(M.pickNextUpEvent(events, now).title, "d")
  assert.equal(M.pickNextUpEvent([events[2], events[3], events[4]], now), null)
})

test("isWebUrl, isTeamsUrl, and isOutlookUrl refuse spoofing, control chars, and other schemes", () => {
  assert.equal(M.isWebUrl("https://example.com/x"), true)
  assert.equal(M.isWebUrl("http://example.com/x"), true)
  assert.equal(M.isWebUrl("https://"), false)
  assert.equal(M.isWebUrl("https://example.com/a b"), false)
  assert.equal(M.isWebUrl("https://example.com/\nfoo"), false)
  assert.equal(M.isWebUrl("https://example.com/\x00foo"), false)
  assert.equal(M.isWebUrl("https://example.com/\x7ffoo"), false)
  assert.equal(M.isWebUrl("file:///etc/passwd"), false)
  assert.equal(M.isWebUrl("--help"), false)
  assert.equal(M.isWebUrl("javascript:alert(1)"), false)

  assert.equal(M.isTeamsUrl("https://teams.microsoft.com/l/meetup-join/19%3a"), true)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com:443/l/meetup-join/19%3a"), true)
  assert.equal(M.isTeamsUrl("https://sub.teams.live.com/meet/123"), true)
  assert.equal(M.isTeamsUrl("https://teams.cloud.microsoft/l/meetup-join/1"), true)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com@evil.example/l/"), false)
  assert.equal(M.isTeamsUrl("https://user:pass@teams.microsoft.com/l/"), false)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com/l/a b"), false)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com/l/\r\n"), false)
  assert.equal(M.isTeamsUrl("https://evil.example/teams.microsoft.com/l/meetup-join"), false)
  assert.equal(M.isTeamsUrl("https://teams.microsoft.com.evil.example/l/"), false)
  assert.equal(M.isTeamsUrl("http://teams.microsoft.com/l/"), false)

  assert.equal(M.isOutlookUrl("https://outlook.office.com/calendar/item/123"), true)
  assert.equal(M.isOutlookUrl("https://outlook.office365.com/owa/?itemid=1"), true)
  assert.equal(M.isOutlookUrl("https://outlook.cloud.microsoft/calendar/view/workweek"), true)
  assert.equal(M.isOutlookUrl("https://outlook.live.com/calendar/0/view/day"), true)
  assert.equal(M.isOutlookUrl("https://sub.outlook.office.com/mail/"), true)
  assert.equal(M.isOutlookUrl("http://outlook.office.com/calendar"), false)
  assert.equal(M.isOutlookUrl("https://outlook.office.com@evil.example/"), false)
  assert.equal(M.isOutlookUrl("https://outlook.live.com.evil.example/"), false)
  assert.equal(M.isOutlookUrl("https://outlook.live.com/a\nb"), false)
})

test("eventProgress, formatCountdown, and durationText", () => {
  assert.equal(M.eventProgress(1000, 2000, 1500), 0.5)
  assert.equal(M.eventProgress(1000, 2000, 500), 0)
  assert.equal(M.eventProgress(1000, 2000, 2500), 0)
  assert.equal(M.formatCountdown(100000, 0, 100000), "LIVE NOW")
  assert.equal(M.formatCountdown(100000, 0, 160000), "LIVE NOW")
  assert.equal(M.formatCountdown(100000, 400000, 100000), "LIVE NOW • 5M LEFT")
  assert.equal(M.formatCountdown(700000, 1300000, 100000), "IN 10 MIN")
  assert.equal(M.formatCountdown(5500000, 7300000, 100000), "IN 1H 30M")
  assert.equal(M.formatCountdown(100000, 200000, 300000), "PAST")
  assert.equal(M.durationText(0, 30 * 60000), "30 min")
  assert.equal(M.durationText(0, 60 * 60000), "1 h")
  assert.equal(M.durationText(0, 90 * 60000), "1 h 30 min")
  assert.equal(M.durationText(100, 100), "")
  assert.equal(M.durationText(NaN, 100), "")
})

test("syncLabel and syncErrorText prioritize error prefix and keep the pill short", () => {
  assert.equal(M.syncLabel("live", false).kind, "live")
  assert.equal(M.syncLabel("live (M365)", false).kind, "live")
  assert.equal(M.syncLabel("cached (M365)", false).kind, "cached")
  assert.equal(M.syncLabel("live", true).kind, "syncing")
  assert.equal(M.syncLabel("idle", false).kind, "idle")
  const error = M.syncLabel("error: <urlopen error [Errno -2] Name or service not known>", false)
  assert.equal(error.kind, "error")
  assert.equal(error.label, "● Error • Retry")
  const liveHostError = M.syncLabel("error: failed to connect to outlook.live.com", false)
  assert.equal(liveHostError.kind, "error")
  assert.equal(liveHostError.label, "● Error • Retry")
  assert.equal(M.syncErrorText("error: timed out"), "Sync failed: timed out")
  assert.equal(M.syncErrorText("live"), "")
})

test("meetingAlertsDue picks timed meetings inside the lead time, once, and deduplicates across sources", () => {
  const now = Date.UTC(2026, 9, 22, 1, 0)
  const ev = (id, mins, extra = {}) => ({ id, startMs: now + mins * 60000, endMs: now + (mins + 30) * 60000, ...extra })
  const events = [
    ev("soon", 2), ev("later", 10), ev("past", -5), ev("justStarted", -0.5),
    ev("allday", 1, { isAllDay: true }), ev("cancelled", 1, { isCancelled: true }),
    ev("free", 1, { status: "FREE" }), ev("declined", 1, { response: "Declined" }),
  ]
  assert.deepEqual([...M.meetingAlertsDue(events, now, 2, {}).map(e => e.id)], ["soon", "justStarted"])
  const alerted = { [M.alertKey(events[0])]: true }
  assert.deepEqual([...M.meetingAlertsDue(events, now, 2, alerted).map(e => e.id)], ["justStarted"])
  assert.equal(M.meetingAlertsDue(events, now, 0, {}).length, 0)

  // Cross-source duplicates (M365 + ICS with different IDs) share an alertKey and alert once.
  const m365 = ev("m365-1", 1, { title: "Daily Standup" })
  const ics = ev("ics-99", 1, { title: "  daily   standup " })
  assert.equal(M.alertKey(m365), M.alertKey(ics))
  assert.deepEqual([...M.meetingAlertsDue([m365, ics], now, 2, {}).map(e => e.id)], ["m365-1"])
  assert.equal(M.meetingAlertsDue([ics], now, 2, { [M.alertKey(m365)]: true }).length, 0)
})

test("buildMonthGrid and isoWeek support reactive todayKey and year boundaries", () => {
  assert.equal(M.isoWeek(2026, 1, 1), 1)
  assert.equal(M.isoWeek(2024, 12, 30), 1)
  assert.equal(M.isoWeek(2020, 12, 31), 53)

  const eventsByDate = {
    "2026-10-15": [{ title: "Sync", teamsUrl: "https://teams.microsoft.com/l/meetup-join/1" }]
  }
  const cells = M.buildMonthGrid(2026, 9, "2026-10-20", eventsByDate, "2026-10-15")
  assert.equal(cells.length, 42)
  const oct15 = cells.find(c => c.key === "2026-10-15")
  const oct20 = cells.find(c => c.key === "2026-10-20")
  assert.equal(oct15.isToday, true)
  assert.equal(oct15.isSelected, false)
  assert.equal(oct15.eventCount, 1)
  assert.equal(oct15.hasTeams, true)
  assert.equal(oct20.isToday, false)
  assert.equal(oct20.isSelected, true)
  // Passing a different todayKey shifts isToday reactively (e.g. across midnight).
  const nextDayCells = M.buildMonthGrid(2026, 9, "2026-10-20", eventsByDate, "2026-10-16")
  assert.equal(nextDayCells.find(c => c.key === "2026-10-15").isToday, false)
  assert.equal(nextDayCells.find(c => c.key === "2026-10-16").isToday, true)
})

test("meetingAlertText says when and where", () => {
  const now = Date.UTC(2026, 9, 22, 1, 0)
  assert.deepEqual(JSON.parse(JSON.stringify(M.meetingAlertText({ title: "Standup", startMs: now + 120000, startText: "9:02 AM", location: "Room 4" }, now))),
    { title: "Standup", body: "Starts in 2 min \u2022 9:02 AM \u2022 Room 4" })
  assert.equal(M.meetingAlertText({ startMs: now }, now).body, "Starting now")
})
