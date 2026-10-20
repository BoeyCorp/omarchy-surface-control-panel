import QtQuick 6.11
import Quickshell
import Quickshell.Io
import "../model/CalendarModel.js" as CalendarModel

Item {
  id: root

  property string icsUrl: ""
  property int refreshMinutes: 2

  readonly property string home: Quickshell.env("HOME")
  readonly property string scriptPath: {
    var resolved = decodeURIComponent(String(Qt.resolvedUrl("../scripts/m365_calendar.py")).replace(/^file:\/\//, ""))
    if (resolved && resolved.length > 0) return resolved
    return home + "/.config/omarchy/plugins/boeycorp.surface-panel/scripts/m365_calendar.py"
  }
  readonly property string outlookBin: (Quickshell.env("XDG_DATA_HOME") || (home + "/.local/share")) + "/omaoutlook/bin/omaoutlook"
  readonly property string teamsBin: (Quickshell.env("XDG_DATA_HOME") || (home + "/.local/share")) + "/omateams/bin/omateams"

  property var events: []
  property var eventsByDate: ({})
  property var outlook: ({
    running: false,
    signedIn: false,
    unread: 0,
    visible: false,
    title: ""
  })
  property string syncState: "idle"
  property bool icsConfigured: false
  property double nowMs: Date.now()
  property string selectedDateKey: CalendarModel.dateKeyFromDate(new Date())
  property string todayKey: CalendarModel.dateKeyFromDate(new Date())

  readonly property var nextUpEvent: CalendarModel.pickNextUpEvent(root.events, root.nowMs)
  readonly property string nextUpCountdown: root.nextUpEvent
    ? CalendarModel.formatCountdown(root.nextUpEvent.startMs, root.nextUpEvent.endMs, root.nowMs)
    : ""
  readonly property real nextUpProgress: root.nextUpEvent
    ? CalendarModel.eventProgress(root.nextUpEvent.startMs, root.nextUpEvent.endMs, root.nowMs)
    : 0.0
  readonly property var selectedDayEvents: {
    var key = root.selectedDateKey || CalendarModel.dateKeyFromDate(new Date())
    return Array.isArray(root.eventsByDate[key]) ? root.eventsByDate[key] : []
  }

  readonly property var recentOrUpcomingEvents: {
    if (!Array.isArray(root.events) || root.events.length === 0) return []
    var all = root.events.slice()
    var upcoming = []
    var past = []
    var now = root.nowMs || Date.now()
    for (var i = 0; i < all.length; i++) {
      var ev = all[i]
      if (!ev) continue
      if (Number(ev.endMs) > now) {
        upcoming.push(ev)
      } else {
        past.push(ev)
      }
    }
    upcoming.sort(function(a, b) {
      return (Number(a.startMs) || 0) - (Number(b.startMs) || 0)
    })
    var result = upcoming.slice(0, 8)
    if (result.length < 8) {
      past.sort(function(a, b) {
        return (Number(b.startMs) || 0) - (Number(a.startMs) || 0)
      })
      var needed = 8 - result.length
      for (var j = 0; j < past.length && j < needed; j++) {
        result.push(past[j])
      }
    }
    return result
  }

  function jumpToEventDate(ev) {
    if (ev && ev.dateKey) {
      root.selectedDateKey = String(ev.dateKey)
    }
  }

  function refresh() {
    if (syncProc.running) return
    var cmd = ["python3", root.scriptPath]
    if (root.icsUrl && root.icsUrl.trim().length > 0) {
      cmd.push("--ics-url", root.icsUrl.trim())
    }
    syncProc.command = cmd
    syncProc.running = true
  }

  function addQuickEvent(title, offsetMinutes, durationMinutes) {
    if (syncProc.running) return
    var cmd = [
      "python3",
      root.scriptPath,
      "--add-title", String(title || "Quick Meeting / Reminder"),
      "--add-offset-min", String(Number(offsetMinutes) || 30),
      "--add-duration-min", String(Number(durationMinutes) || 30)
    ]
    if (root.icsUrl && root.icsUrl.trim().length > 0) {
      cmd.push("--ics-url", root.icsUrl.trim())
    }
    syncProc.command = cmd
    syncProc.running = true
  }

  function deleteLocalEvent(eventId) {
    if (!eventId || syncProc.running) return
    var cmd = ["python3", root.scriptPath, "--delete-local-id", String(eventId)]
    if (root.icsUrl && root.icsUrl.trim().length > 0) {
      cmd.push("--ics-url", root.icsUrl.trim())
    }
    syncProc.command = cmd
    syncProc.running = true
  }

  function deleteEvent(eventId) {
    deleteLocalEvent(eventId)
  }

  function pasteIcsUrlFromClipboard() {
    if (syncProc.running) return
    var cmd = ["python3", root.scriptPath, "--paste-ics-from-clipboard"]
    syncProc.command = cmd
    syncProc.running = true
  }

  function saveIcsUrl(newUrl) {
    root.icsUrl = String(newUrl || "").trim()
    if (syncProc.running) return
    syncProc.command = ["python3", root.scriptPath, "--set-ics-url", root.icsUrl]
    syncProc.running = true
  }

  function openOutlookInbox() {
    Quickshell.execDetached([root.outlookBin, "show"])
  }

  function openOutlookCalendar() {
    Quickshell.execDetached([root.outlookBin, "open", "https://outlook.cloud.microsoft/calendar/view/workweek"])
  }

  readonly property string eventWorkspace: "8"

  // Event shown in the details popup (ShellContent hosts it); null when closed.
  property var detailEvent: null

  function showEventDetails(ev) {
    root.detailEvent = ev || null
  }

  function closeEventDetails() {
    root.detailEvent = null
  }

  // Opens the event itself when M365 gave us a WebLink; otherwise (ICS-only or
  // local events) falls back to that event's day in the Outlook calendar.
  function openEvent(ev) {
    var link = String((ev && ev.webLink) || "").trim()
    if (!link) {
      var parts = String((ev && ev.dateKey) || "").split("-")
      link = parts.length === 3
        ? "https://outlook.cloud.microsoft/calendar/view/day/" + parts[0] + "/" + Number(parts[1]) + "/" + Number(parts[2])
        : "https://outlook.cloud.microsoft/calendar/view/workweek"
    }
    openOutlookOnWorkspace(link)
  }

  // Opens a link in Omaoutlook, then moves its window to the event workspace and
  // follows it there. A cold start can take a few seconds to map the window.
  function openOutlookOnWorkspace(url) {
    var ws = root.eventWorkspace
    Quickshell.execDetached(["bash", "-c",
      "\"$1\" open \"$2\"\n" +
      "for _ in $(seq 100); do\n" +
      "  hyprctl clients -j | jq -e 'any(.[]; .class == \"omaoutlook\")' >/dev/null && break\n" +
      "  sleep 0.1\n" +
      "done\n" +
      "hyprctl dispatch 'hl.dsp.window.move({ workspace = \"'\"$3\"'\", follow = false, window = \"class:^(omaoutlook)$\" })' >/dev/null\n" +
      "hyprctl dispatch 'hl.dsp.focus({ workspace = \"'\"$3\"'\" })' >/dev/null\n",
      "outlook-open", root.outlookBin, String(url), ws])
  }

  function composeEmail() {
    Quickshell.execDetached([root.outlookBin, "compose"])
  }

  function openTeamsApp() {
    Quickshell.execDetached([root.teamsBin, "toggle"])
  }

  function joinTeamsMeeting(url) {
    var target = String(url || "").trim()
    if (!target) {
      openTeamsApp()
      return
    }
    if (target.indexOf("teams.microsoft.com") !== -1 || target.indexOf("teams.live.com") !== -1) {
      Quickshell.execDetached([root.teamsBin, "open", target])
    } else {
      Quickshell.execDetached(["xdg-open", target])
    }
  }

  function triggerOmarchyReminder(minutes, text) {
    var m = String(Math.max(1, Number(minutes) || 15))
    var msg = String(text || "Surface Reminder")
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-reminder", m, msg])
  }

  Process {
    id: syncProc
    property string stdoutBuffer: ""

    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        syncProc.stdoutBuffer += chunk
      }
    }

    onStarted: {
      syncProc.stdoutBuffer = ""
    }

    onExited: function(exitCode) {
      var raw = syncProc.stdoutBuffer.trim()
      syncProc.stdoutBuffer = ""
      if (exitCode !== 0 || !raw) return
      try {
        var parsed = JSON.parse(raw)
        root.nowMs = Date.now()
        root.events = Array.isArray(parsed.events) ? parsed.events : []
        root.eventsByDate = CalendarModel.groupEventsByDate(root.events)
        root.outlook = parsed.outlook || ({ running: false, signedIn: false, unread: 0, visible: false, title: "" })
        root.syncState = String(parsed.syncState || "live")
        root.icsConfigured = parsed.icsConfigured === true
        if (parsed.icsUrl) {
          root.icsUrl = String(parsed.icsUrl)
        }
        if (parsed.todayKey) {
          root.todayKey = String(parsed.todayKey)
        }
      } catch (e) {
        console.warn("M365CalendarService: failed to parse JSON:", e)
      }
    }
  }

  Timer {
    id: pollTimer
    interval: Math.max(60000, root.refreshMinutes * 60000)
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  Timer {
    id: clockTick
    interval: 15000
    running: true
    repeat: true
    onTriggered: {
      root.nowMs = Date.now()
      // At midnight, move "today" forward. Keep the selection on today if
      // the user had not picked another date.
      var key = CalendarModel.dateKeyFromDate(new Date(root.nowMs))
      if (key !== root.todayKey) {
        if (root.selectedDateKey === root.todayKey) root.selectedDateKey = key
        root.todayKey = key
      }
    }
  }

  Component.onCompleted: root.refresh()
}
