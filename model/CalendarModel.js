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

// Returns 7 days (Mon..Sun) around `refDate` for the compact 7-day strip.
function currentWeekStrip(refDate, selectedDateKey, eventsByDate) {
  var base = refDate ? new Date(refDate.getTime()) : new Date()
  var todayKey = dateKeyFromDate(new Date())
  var selKey = selectedDateKey || todayKey
  var dow = (base.getDay() + 6) % 7 // 0 = Mon .. 6 = Sun
  var monday = new Date(base.getFullYear(), base.getMonth(), base.getDate() - dow)
  var dayLabels = ["M", "T", "W", "T", "F", "S", "S"]
  var out = []
  var map = eventsByDate || ({})

  for (var i = 0; i < 7; i++) {
    var cur = new Date(monday.getFullYear(), monday.getMonth(), monday.getDate() + i)
    var key = dateKeyFromDate(cur)
    var count = Array.isArray(map[key]) ? map[key].length : 0
    out.push({
      key: key,
      shortDay: dayLabels[i],
      dayNumber: cur.getDate(),
      label: dayLabels[i] + " " + cur.getDate(),
      isToday: key === todayKey,
      isSelected: key === selKey,
      eventCount: count
    })
  }
  return out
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

// Checks if two non-free timed events overlap.
function hasConflict(event, dayEvents) {
  if (!event || event.isAllDay === true) return false
  var statusA = String(event.status || "").toUpperCase()
  if (statusA === "FREE") return false

  var startA = Number(event.startMs) || 0
  var endA = Number(event.endMs) || 0
  if (startA >= endA) return false

  if (!Array.isArray(dayEvents)) return false

  for (var i = 0; i < dayEvents.length; i++) {
    var other = dayEvents[i]
    if (!other || other === event) continue
    if (event.id && other.id && String(event.id) === String(other.id)) continue
    if (other.isAllDay === true) continue

    var statusB = String(other.status || "").toUpperCase()
    if (statusB === "FREE") continue

    var startB = Number(other.startMs) || 0
    var endB = Number(other.endMs) || 0
    if (startB >= endB) continue

    // Overlap: event starts before other ends AND ends after other starts
    if (startA < endB && endA > startB) {
      return true
    }
  }
  return false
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

if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    pad2: pad2,
    dateKey: dateKey,
    dateKeyFromDate: dateKeyFromDate,
    isoWeek: isoWeek,
    currentWeekStrip: currentWeekStrip,
    buildMonthGrid: buildMonthGrid,
    formatCountdown: formatCountdown,
    eventProgress: eventProgress,
    hasConflict: hasConflict,
    groupEventsByDate: groupEventsByDate,
    pickNextUpEvent: pickNextUpEvent
  }
}
