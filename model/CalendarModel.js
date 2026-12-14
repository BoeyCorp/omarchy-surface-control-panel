.pragma library

// Pure JS date, calendar grid, ISO week, and Microsoft 365 meeting countdown helpers.

// The text functions take an optional last argument `t`: the panel's
// Translations.t(key, english). Without it, the text stays English (the tests).
// %1, %2, ... in the text take the extra arguments.
function tr(t, key, english) {
  var text = typeof t === "function" ? t(key, english) : english
  for (var i = 3; i < arguments.length; i++)
    text = String(text).split("%" + (i - 2)).join(String(arguments[i]))
  return text
}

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
// Optional `todayKey` lets callers bind `isToday` reactively across midnight.
function buildMonthGrid(year, monthZeroIndexed, selectedDateKey, eventsByDate, todayKey) {
  var today = todayKey ? String(todayKey) : dateKeyFromDate(new Date())
  var selKey = selectedDateKey || today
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
      isToday: k === today,
      isSelected: k === selKey,
      eventCount: list.length,
      hasTeams: list.some(function(ev) { return !!ev.teamsUrl }),
      isoWeek: isoWeek(d.getFullYear(), d.getMonth() + 1, d.getDate())
    })
  }
  return cells
}

// Formats a human-readable duration between two epoch timestamps, e.g. "30 min", "1 h", "1 h 30 min".
function durationText(startMs, endMs, t) {
  var s = Number(startMs)
  var e = Number(endMs)
  if (!isFinite(s) || !isFinite(e)) return ""
  var mins = Math.round((e - s) / 60000)
  if (!(mins > 0)) return ""
  var h = Math.floor(mins / 60)
  var m = mins % 60
  if (h === 0) return tr(t, "cal.minutes", "%1 min", m)
  return m === 0 ? tr(t, "cal.hours", "%1 h", h) : tr(t, "cal.hoursMinutes", "%1 h %2 min", h, m)
}

// Formats countdown to `startEpochMs` relative to `nowMs`.
function formatCountdown(startEpochMs, endEpochMs, nowMs, t) {
  var now = Number(nowMs) || Date.now()
  var start = Number(startEpochMs) || 0
  var end = Number(endEpochMs) || 0
  if (!start) return ""
  if (now >= start && (end === 0 || now < end)) {
    if (end === 0) return tr(t, "cal.liveNow", "LIVE NOW")
    var leftMin = Math.max(1, Math.round((end - now) / 60000))
    return tr(t, "cal.liveNowLeft", "LIVE NOW • %1M LEFT", leftMin)
  }
  var diffMin = Math.round((start - now) / 60000)
  if (diffMin < 0) return tr(t, "cal.past", "PAST")
  if (diffMin === 0) return tr(t, "cal.startingNow", "STARTING NOW")
  if (diffMin < 60) return tr(t, "cal.inMinutes", "IN %1 MIN", diffMin)
  var hrs = Math.floor(diffMin / 60)
  var mins = diffMin % 60
  return mins > 0 ? tr(t, "cal.inHoursMinutes", "IN %1H %2M", hrs, mins) : tr(t, "cal.inHours", "IN %1H", hrs)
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
function syncLabel(state, syncing, t) {
  var s = String(state || "").trim().toLowerCase()
  if (syncing) return { label: tr(t, "cal.sync.syncing", "● Syncing…"), kind: "syncing" }
  if (s.indexOf("error") === 0) return { label: tr(t, "cal.sync.error", "● Error • Retry"), kind: "error" }
  if (s.indexOf("live") === 0) return { label: tr(t, "cal.sync.live", "● Live • Sync"), kind: "live" }
  if (s.indexOf("cached") === 0) return { label: tr(t, "cal.sync.cached", "● Cached • Sync"), kind: "cached" }
  return { label: tr(t, "cal.sync.idle", "● Sync"), kind: "idle" }
}

// The error detail for a failed sync, or "" if the sync did not fail.
function syncErrorText(state, t) {
  var s = String(state || "").trim()
  if (s.toLowerCase().indexOf("error") !== 0) return ""
  var detail = s.replace(/^error:?\s*/i, "")
  return detail ? tr(t, "cal.syncFailedDetail", "Sync failed: %1", detail)
    : tr(t, "cal.syncFailed", "Sync failed. The last events stay on screen.")
}

// True for an http(s) URL: the only links that the panel hands to a browser
// or to xdg-open. file:, javascript:, control chars, whitespace, and custom handlers are refused.
function isWebUrl(url) {
  var raw = String(url || "")
  if (/[\x00-\x1f\x7f]/.test(raw)) return false
  var s = raw.trim()
  if (!s || /\s/.test(s)) return false
  return /^https?:\/\/[^\/?#\s]+/i.test(s)
}

function _matchesHttpsHost(url, allowedHosts) {
  var raw = String(url || "")
  if (/[\x00-\x1f\x7f]/.test(raw)) return false
  var s = raw.trim()
  if (!s || /\s/.test(s)) return false
  var m = s.match(/^https:\/\/([^\/?#:@\s]+)(?::\d+)?(?:[\/?#]|$)/i)
  if (!m) return false
  var host = m[1].toLowerCase()
  for (var i = 0; i < allowedHosts.length; i++) {
    var h = allowedHosts[i]
    if (host === h || host.slice(-(h.length + 1)) === "." + h) return true
  }
  return false
}

// True for a Microsoft Teams join link on a Teams host (not a look-alike
// host or userinfo-spoofed URL).
function isTeamsUrl(url) {
  return _matchesHttpsHost(url, ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"])
}

// True for an Outlook web link on an official Outlook host over https://.
function isOutlookUrl(url) {
  return _matchesHttpsHost(url, ["outlook.office.com", "outlook.office365.com", "outlook.cloud.microsoft", "outlook.live.com"])
}

// The key that marks one occurrence of an event as alerted.
// Keyed on normalized (title, startMs) so M365 and ICS duplicates share a key;
// falls back to id when title is absent so untitled events do not collide.
function alertKey(ev) {
  var title = String((ev && ev.title) || "").trim().toLowerCase().replace(/\s+/g, " ")
  var label = title || String((ev && ev.id) || "")
  var start = Number(ev && ev.startMs) || 0
  return label + "|" + String(start)
}

// Meetings to alert now: events that start within `leadMinutes` (or that
// started less than a minute ago, after a sleep), not yet in `alerted`
// (an object of alertKey -> true). All-day, cancelled, free and declined
// events do not alert. leadMinutes 0 turns alerts off.
function meetingAlertsDue(events, nowMs, leadMinutes, alerted) {
  var lead = Math.max(0, Number(leadMinutes) || 0) * 60000
  var now = Number(nowMs) || Date.now()
  var done = alerted || ({})
  var seen = ({})
  var out = []
  if (lead <= 0 || !Array.isArray(events)) return out
  for (var i = 0; i < events.length; i++) {
    var ev = events[i]
    if (!ev || ev.isAllDay === true || ev.isCancelled === true) continue
    if (String(ev.status || "").toUpperCase() === "FREE") continue
    if (String(ev.response || "").toLowerCase() === "declined") continue
    var until = (Number(ev.startMs) || 0) - now
    if (until > lead || until < -60000) continue
    var key = alertKey(ev)
    if (done[key] || seen[key]) continue
    seen[key] = true
    out.push(ev)
  }
  return out
}

// The text of a meeting alert: {title, body}, for example
// {title: "Standup", body: "Starts in 2 min • 9:00 AM • Room 4"}.
function meetingAlertText(ev, nowMs, t) {
  var mins = Math.round(((Number(ev.startMs) || 0) - (Number(nowMs) || Date.now())) / 60000)
  var when = mins > 0 ? tr(t, "cal.startsIn", "Starts in %1 min", mins) : tr(t, "cal.startingNowAlert", "Starting now")
  var parts = [when]
  if (ev.startText) parts.push(String(ev.startText))
  if (ev.location) parts.push(String(ev.location))
  return { title: String(ev.title || tr(t, "cal.meeting", "Meeting")), body: parts.join(" \u2022 ") }
}

// Finds the next active or upcoming timed event within the next 36 hours.
// All-day, cancelled, declined, and free events do not count.
function pickNextUpEvent(events, nowMs) {
  var now = Number(nowMs) || Date.now()
  if (!Array.isArray(events) || events.length === 0) return null
  var best = null
  for (var i = 0; i < events.length; i++) {
    var ev = events[i]
    if (!ev || ev.isAllDay === true || ev.isCancelled === true) continue
    if (String(ev.status || "").toUpperCase() === "FREE") continue
    if (String(ev.response || "").toLowerCase() === "declined") continue
    var start = Number(ev.startMs) || 0
    var end = Number(ev.endMs) || (start + 1800000)
    if (end <= now || start > now + 36 * 3600000) continue
    if (best === null || start < Number(best.startMs)) {
      best = ev
    }
  }
  return best
}
