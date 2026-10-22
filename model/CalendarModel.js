.pragma library

// Pure JS date, calendar grid, ISO week, and Microsoft 365 meeting countdown helpers.

function pad2(n) {
  var v = Math.floor(Math.abs(Number(n) || 0))
  return (v < 10 ? "0" : "") + v
}

function dateKey(year, monthZeroIndexed, day) {
  return String(year) + "-" + pad2(monthZeroIndexed + 1) + "-" + pad2(day)
}

function dateKeyFromDate(d) {
  if (!d || isNaN(d.getTime())) return ""
  return dateKey(d.getFullYear(), d.getMonth(), d.getDate())
}

function isoWeek(year, monthOneIndexed, day) {
  var d = new Date(Date.UTC(year, monthOneIndexed - 1, day))
  var dayNum = d.getUTCDay() || 7
  d.setUTCDate(d.getUTCDate() + 4 - dayNum)
  var yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1))
  return Math.ceil((((d - yearStart) / 86400000) + 1) / 7)
}

// Returns 42 cells (6 weeks, Monday-first) for a full month calendar grid.
function buildMonthGrid(year, monthZeroIndexed, selectedDateKey, eventsByDate) {
  var todayKey = dateKeyFromDate(new Date())
  var selKey = selectedDateKey || todayKey
  var firstOfMonth = new Date(year, monthZeroIndexed, 1)
  var startOffset = (firstOfMonth.getDay() + 6) % 7 // Monday = 0
  var gridStart = new Date(year, monthZeroIndexed, 1 - startOffset)
  var map = eventsByDate || ({})
  var cells = []

  for (var i = 0; i < 42; i++) {
    var d = new Date(gridStart.getFullYear(), gridStart.getMonth(), gridStart.getDate() + i)
    var k = dateKeyFromDate(d)
    var list = Array.isArray(map[k]) ? map[k] : []
    cells.push({
      key: k,
      year: d.getFullYear(),
      month: d.getMonth(),
      day: d.getDate(),
      inMonth: d.getMonth() === monthZeroIndexed,
      isToday: k === todayKey,
      isSelected: k === selKey,
      eventCount: list.length,
      hasTeams: list.some(function(ev) { return !!ev.teamsUrl }),
      isoWeek: isoWeek(d.getFullYear(), d.getMonth() + 1, d.getDate())
    })
  }
  return cells
}

// Formats countdown to `startEpochMs` relative to `nowMs`.
function formatCountdown(startEpochMs, endEpochMs, nowMs) {
  var now = Number(nowMs) || Date.now()
  var start = Number(startEpochMs) || 0
  var end = Number(endEpochMs) || 0
  if (!start) return ""
  if (now >= start && (end === 0 || now < end)) {
    var leftMin = Math.max(1, Math.round((end - now) / 60000))
    return "LIVE NOW • " + leftMin + "M LEFT"
  }
  var diffMin = Math.round((start - now) / 60000)
  if (diffMin < 0) return "PAST"
  if (diffMin === 0) return "STARTING NOW"
  if (diffMin < 60) return "IN " + diffMin + " MIN"
  var hrs = Math.floor(diffMin / 60)
  var mins = diffMin % 60
  return mins > 0 ? ("IN " + hrs + "H " + mins + "M") : ("IN " + hrs + "H")
}

// Calculates progress (0.0 .. 1.0) for a currently live event, 0 otherwise.
function eventProgress(startMs, endMs, nowMs) {
  var start = Number(startMs) || 0
  var end = Number(endMs) || 0
  var now = (nowMs !== undefined && nowMs !== null) ? Number(nowMs) : Date.now()
  if (!start || !end || end <= start) return 0
  if (now < start || now >= end) return 0
  var ratio = (now - start) / (end - start)
  return Math.max(0.0, Math.min(1.0, ratio))
}

// Groups events by YYYY-MM-DD local date key. An event that covers more
// than one day (a conference, an overnight shift, a multi-day all-day event)
// goes under each day it covers; the end is exclusive, so an event that ends
// at midnight does not show on the next day.
function groupEventsByDate(events) {
  var map = ({})
  if (!Array.isArray(events)) return map
  for (var i = 0; i < events.length; i++) {
    var ev = events[i]
    if (!ev || !ev.dateKey) continue
    var keys = [ev.dateKey]
    var start = Number(ev.startMs)
    var end = Number(ev.endMs)
    if (start > 0 && end > start) {
      var day = new Date(start)
      day.setHours(0, 0, 0, 0)
      var last = new Date(end - 1)
      // 62 days at most, so one bad event cannot fill the whole map.
      for (var n = 0; n < 62; n++) {
        day.setDate(day.getDate() + 1)
        if (day.getTime() > last.getTime()) break
        keys.push(dateKeyFromDate(day))
      }
    }
    for (var k = 0; k < keys.length; k++) {
      if (!map[keys[k]]) map[keys[k]] = []
      map[keys[k]].push(ev)
    }
  }
  return map
}

// The short label of the sync pill: {label, kind}. `state` is the
// syncState of the calendar script ("live", "cached (M365)", "error: ...");
// kind is live | cached | syncing | error | idle. The long error text goes
// in its own line (syncErrorText), so the pill keeps its size.
function syncLabel(state, syncing) {
  var s = String(state || "").toLowerCase()
  if (syncing) return { label: "● Syncing…", kind: "syncing" }
  if (s.indexOf("live") !== -1) return { label: "● Live • Sync", kind: "live" }
  if (s.indexOf("cached") !== -1) return { label: "● Cached • Sync", kind: "cached" }
  if (s.indexOf("error") === 0) return { label: "● Error • Retry", kind: "error" }
  return { label: "● Sync", kind: "idle" }
}

// The error detail for a failed sync, or "" if the sync did not fail.
function syncErrorText(state) {
  var s = String(state || "")
  if (s.toLowerCase().indexOf("error") !== 0) return ""
  var detail = s.replace(/^error:?\s*/i, "")
  return detail ? "Sync failed: " + detail : "Sync failed. The last events stay on screen."
}

// True for an http(s) URL: the only links that the panel hands to a browser
// or to xdg-open. file:, javascript:, and custom handlers are refused.
function isWebUrl(url) {
  return /^https?:\/\/[^\s]+$/i.test(String(url || "").trim())
}

// True for a Microsoft Teams join link on a Teams host (not a look-alike
// host that only contains "teams.microsoft.com").
function isTeamsUrl(url) {
  var m = String(url || "").trim().match(/^https:\/\/([^\/?#:]+)/i)
  if (!m) return false
  var host = m[1].toLowerCase()
  var hosts = ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"]
  for (var i = 0; i < hosts.length; i++)
    if (host === hosts[i] || host.slice(-(hosts[i].length + 1)) === "." + hosts[i]) return true
  return false
}

// Finds the next active or upcoming event within the next 36 hours.
// Cancelled and free events do not count.
// The key that marks one occurrence of an event as alerted.
function alertKey(ev) {
  return String((ev && ev.id) || "") + "|" + String((ev && ev.startMs) || 0)
}

// Meetings to alert now: events that start within `leadMinutes` (or that
// started less than a minute ago, after a sleep), not yet in `alerted`
// (an object of alertKey -> true). All-day, cancelled, free and declined
// events do not alert. leadMinutes 0 turns alerts off.
function meetingAlertsDue(events, nowMs, leadMinutes, alerted) {
  var lead = Math.max(0, Number(leadMinutes) || 0) * 60000
  var now = Number(nowMs) || Date.now()
  var done = alerted || ({})
  var out = []
  if (lead <= 0 || !Array.isArray(events)) return out
  for (var i = 0; i < events.length; i++) {
    var ev = events[i]
    if (!ev || ev.isAllDay === true || ev.isCancelled === true) continue
    if (String(ev.status || "").toUpperCase() === "FREE") continue
    if (String(ev.response || "").toLowerCase() === "declined") continue
    var until = (Number(ev.startMs) || 0) - now
    if (until > lead || until < -60000) continue
    if (done[alertKey(ev)]) continue
    out.push(ev)
  }
  return out
}

// The text of a meeting alert: {title, body}, for example
// {title: "Standup", body: "Starts in 2 min • 9:00 AM • Room 4"}.
function meetingAlertText(ev, nowMs) {
  var mins = Math.round(((Number(ev.startMs) || 0) - (Number(nowMs) || Date.now())) / 60000)
  var when = mins > 0 ? "Starts in " + mins + " min" : "Starting now"
  var parts = [when]
  if (ev.startText) parts.push(String(ev.startText))
  if (ev.location) parts.push(String(ev.location))
  return { title: String(ev.title || "Meeting"), body: parts.join(" \u2022 ") }
}

function pickNextUpEvent(events, nowMs) {
  var now = Number(nowMs) || Date.now()
  if (!Array.isArray(events) || events.length === 0) return null
  var best = null
  for (var i = 0; i < events.length; i++) {
    var ev = events[i]
    if (!ev || ev.isCancelled === true || String(ev.status || "").toUpperCase() === "FREE") continue
    var start = Number(ev.startMs) || 0
    var end = Number(ev.endMs) || (start + 1800000)
    if (end <= now || start > now + 36 * 3600000) continue
    if (best === null || start < Number(best.startMs)) {
      best = ev
    }
  }
  return best
}
