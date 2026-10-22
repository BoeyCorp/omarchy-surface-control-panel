import QtQuick 6.11
import Quickshell
import Quickshell.Io
import "../model/CalendarModel.js" as CalendarModel

Item {
  id: root

  property string icsUrl: ""
  property int refreshMinutes: 2
  // True while the panel is on screen. Hidden, the calendar syncs every 15
  // minutes (enough for the meeting alerts); shown, every refreshMinutes.
  property bool active: true
  readonly property int hiddenRefreshMinutes: 15
  property double lastSyncMs: 0

  // Meeting alerts: a notification `alertLeadMinutes` before each meeting,
  // with Join (if it has a meeting link) and Open. 0 turns them off.
  property int alertLeadMinutes: 2
  // alertKey -> start time (ms) of each meeting that has had its alert.
  property var alertedKeys: ({})
  // Open asks the panel to show the calendar on the day of the event.
  signal calendarRequested()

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
  // True while the calendar script runs (a sync or a calendar action).
  readonly property bool syncing: syncServer.busy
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
  // The calendar script runs once, in --serve mode, and answers one JSON
  // request on each stdin line. A sync then does not start Python and read
  // the Omaoutlook storage again. Requests wait in `queue` and run one at a
  // time, in order, so a delete that comes during a sync is never lost.
  property var queue: []

  function refresh() {
    // A sync that waits already gets the newest data.
    for (var i = 0; i < root.queue.length; i++) if (root.queue[i].cmd === "sync") return
    root.queue = root.queue.concat([{ cmd: "sync" }])
    root.pump()
  }

  onActiveChanged: {
    if (active && Date.now() - root.lastSyncMs > root.refreshMinutes * 60000) root.refresh()
  }

  function deleteLocalEvent(eventId) {
    if (!eventId) return
    root.queue = root.queue.concat([{ cmd: "delete", id: String(eventId) }])
    root.pump()
  }

  function pump() {
    if (syncServer.busy || root.queue.length === 0) return
    if (!syncServer.running) {
      // onStarted calls pump() again.
      syncServer.running = true
      return
    }
    var request = root.queue[0]
    root.queue = root.queue.slice(1)
    // The ICS URL holds a secret token: it goes on stdin, which other local
    // users cannot read (unlike the command line or the environment).
    request.icsUrl = root.icsUrl.trim()
    syncServer.busy = true
    syncServer.started = Date.now()
    syncServer.write(JSON.stringify(request) + "\n")
  }

  function takePayload(raw) {
    var parsed
    try {
      parsed = JSON.parse(raw)
    } catch (e) {
      console.warn("M365CalendarService: failed to parse JSON:", e)
      root.syncState = "error"
      return
    }
    // A failed sync keeps the last events, but says so in the header.
    if (!parsed || parsed.error) {
      root.syncState = "error: " + String((parsed && parsed.error) || "no answer")
      return
    }
    root.nowMs = Date.now()
    root.events = Array.isArray(parsed.events) ? parsed.events : []
    root.eventsByDate = CalendarModel.groupEventsByDate(root.events)
    root.outlook = parsed.outlook || ({ running: false, signedIn: false, unread: 0, visible: false, title: "" })
    root.syncState = String(parsed.syncState || "live")
    root.icsConfigured = parsed.icsConfigured === true
    root.lastSyncMs = Date.now()
    root.checkMeetingAlerts()
    if (parsed.todayKey) root.todayKey = String(parsed.todayKey)
  }

  function openOutlookInbox() {
    Quickshell.execDetached([root.outlookBin, "show"])
  }

  function openOutlookCalendar() {
    Quickshell.execDetached([root.outlookBin, "open", "https://outlook.cloud.microsoft/calendar/view/workweek"])
  }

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
    // Only an https link: anything else could reach Omaoutlook as an option.
    if (!/^https:\/\//i.test(link)) link = ""
    if (!link) {
      var parts = String((ev && ev.dateKey) || "").split("-")
      link = parts.length === 3
        ? "https://outlook.cloud.microsoft/calendar/view/day/" + parts[0] + "/" + Number(parts[1]) + "/" + Number(parts[2])
        : "https://outlook.cloud.microsoft/calendar/view/workweek"
    }
    // Omaoutlook shows the link in its running window, where it is, and
    // routes to the event inside the page (no reload).
    Quickshell.execDetached([root.outlookBin, "open", link])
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
    // Event data is untrusted: only https Teams links go to Omateams, and
    // only http(s) links go to the browser ("--" ends xdg-open's options).
    if (CalendarModel.isTeamsUrl(target)) {
      Quickshell.execDetached([root.teamsBin, "open", target])
    } else if (CalendarModel.isWebUrl(target)) {
      Quickshell.execDetached(["xdg-open", "--", target])
    }
  }

  Process {
    id: syncServer
    // True while a request waits for its answer line.
    property bool busy: false
    property double started: 0
    command: ["python3", root.scriptPath, "--serve"]
    stdinEnabled: true

    stdout: SplitParser {
      onRead: function(line) {
        if (!line.trim()) return
        syncServer.busy = false
        root.takePayload(line)
        root.pump()
      }
    }

    onStarted: root.pump()

    // The script stopped (a crash, or the watchdog). An open request failed;
    // the next request starts the script again.
    onExited: function(exitCode) {
      if (syncServer.busy) root.syncState = "error: the calendar script stopped (exit " + exitCode + ")"
      syncServer.busy = false
      if (root.queue.length > 0) restartTimer.restart()
    }
  }

  Timer {
    id: restartTimer
    interval: 2000
    onTriggered: root.pump()
  }

  // A request that hangs (the network requests have 8 s timeouts, so this
  // should not happen) stops the script, so the next sync starts fresh.
  Timer {
    interval: 15000
    running: syncServer.busy
    repeat: true
    onTriggered: if (Date.now() - syncServer.started > 120000) syncServer.running = false
  }

  function checkMeetingAlerts() {
    var due = CalendarModel.meetingAlertsDue(root.events, root.nowMs, root.alertLeadMinutes, root.alertedKeys)
    if (due.length === 0) return
    var next = ({})
    // Keep the keys of the last day only.
    for (var k in root.alertedKeys)
      if (root.alertedKeys[k] > root.nowMs - 86400000) next[k] = root.alertedKeys[k]
    for (var i = 0; i < due.length; i++) {
      next[CalendarModel.alertKey(due[i])] = Number(due[i].startMs) || 0
      root.sendMeetingAlert(due[i])
    }
    root.alertedKeys = next
  }

  function sendMeetingAlert(ev) {
    var text = CalendarModel.meetingAlertText(ev, root.nowMs)
    var link = String(ev.teamsUrl || ev.meetingUrl || "")
    var cmd = ["notify-send", "-a", "Surface Control Panel", "-u", "critical", "-i", "x-office-calendar"]
    if (link) cmd.push("-A", "join=Join")
    cmd.push("-A", "open=Open", "--", text.title, text.body)
    var proc = alertProc.createObject(root, { eventData: ev, joinUrl: link, command: cmd })
    proc.running = true
  }

  // One notify-send for each alert. It waits for the choice, prints the
  // action name, and then the process object goes away.
  Component {
    id: alertProc
    Process {
      id: proc
      property var eventData: null
      property string joinUrl: ""
      stdout: StdioCollector { id: choice }
      onExited: {
        var action = String(choice.text || "").trim()
        if (action === "join") {
          root.joinTeamsMeeting(proc.joinUrl)
        } else if (action === "open" && proc.eventData) {
          if (proc.eventData.dateKey) root.selectedDateKey = String(proc.eventData.dateKey)
          root.calendarRequested()
        }
        proc.destroy()
      }
    }
  }

  Timer {
    id: pollTimer
    interval: Math.max(60000, (root.active ? root.refreshMinutes : Math.max(root.refreshMinutes, root.hiddenRefreshMinutes)) * 60000)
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
      root.checkMeetingAlerts()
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
