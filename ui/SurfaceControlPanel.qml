import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.Commons
import "../services"

// Root service for boeycorp.surface-panel.
// Functions as a regular application window (xdg_toplevel FloatingWindow).
Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../i18n") }

  property var shell: null
  property var manifest: null

  // The Surface touchscreen. config/surface-panel.lua pins the window here too.
  readonly property string surfaceOutput: "eDP-1"
  property int targetWorkspace: 10
  property bool appWindowOpen: true
  property string activeTab: "home"
  property var deckData: ({})

  readonly property string defaultDeckPath: decodeURIComponent(String(Qt.resolvedUrl("../config/default-deck.json")).replace(/^file:\/\//, ""))
  readonly property string userDeckPath: Quickshell.env("HOME") + "/.config/omarchy/surface-panel/deck.json"

  readonly property alias calendarService: calService
  readonly property alias systemService: sysService
  readonly property alias surfaceService: surfService
  readonly property alias agentService: agentBridge

  function applySettings(settings) {
    if (!settings) return
    var prevWs = root.targetWorkspace
    if (settings.targetWorkspace) root.targetWorkspace = Number(settings.targetWorkspace) || 10
    if (root.targetWorkspace !== prevWs && root.appWindowOpen) {
      launchFocusTimer.restart()
    }
    if (settings.m365IcsUrl !== undefined) {
      calService.icsUrl = String(settings.m365IcsUrl || "")
    }
    if (settings.refreshMinutes !== undefined) {
      calService.refreshMinutes = Math.max(1, Number(settings.refreshMinutes) || 2)
    }
    if (settings.meetingAlertMinutes !== undefined) {
      calService.alertLeadMinutes = Math.max(0, Math.min(30, Number(settings.meetingAlertMinutes) || 0))
    }
    if (settings.lowBattery !== undefined) {
      surfService.lowBattery = Math.max(5, Number(settings.lowBattery) || 20)
    }
  }

  // Put the window on the configured workspace, then show that workspace and
  // focus the window. The Hyprland rule only places it on first map, so this
  // also makes a changed "targetWorkspace" setting take effect.
  function focusAppWindow() {
    var ws = String(root.targetWorkspace)
    var win = "title:^Omarchy Surface Control Panel$"
    Quickshell.execDetached(["bash", "-c",
      'hyprctl dispatch "hl.dsp.window.move({ workspace = \\"$1\\", follow = false, window = \\"$2\\" })" >/dev/null\n'
      + 'hyprctl dispatch "hl.dsp.focus({ workspace = \\"$1\\" })" >/dev/null\n'
      + 'hyprctl dispatch "hl.dsp.focus({ window = \\"$2\\" })" >/dev/null',
      "surface-panel-focus", ws, win])
  }

  Timer {
    id: launchFocusTimer
    interval: 120
    repeat: false
    onTriggered: root.focusAppWindow()
  }

  function launch() {
    if (!root.appWindowOpen || !appWindow.visible) {
      root.appWindowOpen = false
      root.appWindowOpen = true
      launchFocusTimer.restart()
    } else {
      root.focusAppWindow()
    }
  }

  function closeApp() {
    root.appWindowOpen = false
  }

  function toggle() {
    root.launch()
  }

  function focusSurfaceWorkspace() {
    root.launch()
  }

  // Polls in the services run only while the window is open and visible on an
  // active workspace. The window stays open on its workspace, so `visible`
  // alone is nearly always true.
  readonly property bool panelVisible: appWindow.visible
  readonly property bool panelShown: {
    if (!appWindow.visible) return false
    var list = Hyprland.workspaces.values
    for (var i = 0; i < list.length; i++)
      if (list[i] && list[i].id === root.targetWorkspace) return list[i].active
    return false
  }

  M365CalendarService {
    id: calService
    active: root.panelShown
    onCalendarRequested: {
      root.activeTab = "calendar"
      root.launch()
    }
  }

  SystemActionService {
    id: sysService
    active: root.panelShown
    surfaceMonitor: root.surfaceOutput
  }

  // Surface Pen, Dial and touch (the surfaced daemon). Always loaded: it
  // also drives the on-screen Dial menu and the low-battery warnings.
  SurfaceService {
    id: surfService
    displayMonitor: root.surfaceOutput
    onStudioRequested: function(page) {
      root.activeTab = "studio"
      root.launch()
    }
  }

  DialOverlay {
    client: surfService.daemon
  }

  AgentHubBridge {
    id: agentBridge
    active: root.panelShown
  }

  // Load Macro Deck JSON
  Process {
    id: deckLoader
    property string buf: ""
    // True after a bad deck.json: load the default deck instead.
    property bool fallback: false
    property bool pendingReload: false
    command: [
      "sh",
      "-c",
      "if [ -f \"$1\" ]; then cat \"$1\"; else cat \"$2\"; fi",
      "deck-load",
      root.userDeckPath,
      root.defaultDeckPath
    ]
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { deckLoader.buf += chunk }
    }
    onStarted: deckLoader.buf = ""
    onExited: function(code) {
      var raw = deckLoader.buf.trim()
      deckLoader.buf = ""
      var data = null
      if (code === 0 && raw) {
        try { data = JSON.parse(raw) } catch (e) {}
      }
      if (data && typeof data === "object") {
        root.deckData = data
      } else if (!deckLoader.fallback) {
        console.warn("SurfaceControlPanel: " + root.userDeckPath + " is not valid JSON; using the default deck")
        deckLoader.fallback = true
        deckLoader.command = ["cat", root.defaultDeckPath]
        Qt.callLater(function() { if (!deckLoader.running) deckLoader.running = true })
        return
      }
      if (deckLoader.pendingReload) {
        deckLoader.pendingReload = false
        Qt.callLater(root.reloadDeck)
      }
    }
  }

  // Suppress redundant file-watcher self-reloads right after saveDeck().
  Timer {
    id: deckSaveCooldown
    interval: 1500
    repeat: false
  }

  function reloadDeck() {
    if (deckLoader.running) {
      deckLoader.pendingReload = true
      return
    }
    deckLoader.fallback = false
    deckLoader.command = ["sh", "-c", "if [ -f \"$1\" ]; then cat \"$1\"; else cat \"$2\"; fi",
      "deck-load", root.userDeckPath, root.defaultDeckPath]
    deckLoader.running = true
  }

  // The deck editor's result: show it now, and write deck.json (the first
  // save copies the default deck there, with the change).
  function saveDeck(deck) {
    if (!deck || !Array.isArray(deck.tiles)) return
    root.deckData = deck
    deckSaveCooldown.restart()
    userDeckFile.setText(JSON.stringify(deck, null, 2) + "\n")
  }

  // Writes deck.json for the editor, and loads it again when it changes on
  // disk (an edit by hand takes effect without a shell restart).
  FileView {
    id: userDeckFile
    path: root.userDeckPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onFileChanged: if (!deckSaveCooldown.running) root.reloadDeck()
    onSaveFailed: function(error) {
      Quickshell.execDetached(["notify-send", "-a", "Surface Control Panel", "--",
        strings.t("notify.deckNotSaved"), strings.t("notify.couldNotWrite").arg(root.userDeckPath)])
    }
  }

  IpcHandler {
    target: "boeycorp.surface-panel"
    function launch() { root.launch() }
    function closeApp() { root.closeApp() }
    function toggle() { root.toggle() }
    function focusWorkspace() { root.focusSurfaceWorkspace() }
    function toggleOverlay() { root.launch() }
    function refreshCalendar() { calService.refresh() }
    // Studio pages: device | pen | dial | touch | scratchpad
    function openStudio(page: string) { surfService.showStudio(page) }
    function openTab(tabId: string) {
      if (["home", "calendar", "deck", "board", "studio"].indexOf(tabId) !== -1) {
        root.activeTab = tabId
        root.launch()
      }
    }
  }

  // The IPC target of the deprecated boeycorp.surface plugin, so keybinds and
  // scripts that used it keep working.
  IpcHandler {
    target: "boeycorp.surface"
    function open(): void { surfService.showStudio("device") }
    function show(): void { surfService.showStudio("device") }
    function toggle(): void { surfService.showStudio("device") }
    function close(): void { root.closeApp() }
    function hide(): void { root.closeApp() }
    function pen(): void { surfService.showStudio("pen") }
    function dial(): void { surfService.showStudio("dial") }
    function touch(): void { surfService.showStudio("touch") }
    function status(): string { return surfService.statusText }
  }

  // ===========================================================================
  // Regular Application Window (xdg_toplevel)
  // ===========================================================================
  FloatingWindow {
    id: appWindow
    title: "Omarchy Surface Control Panel"
    visible: root.appWindowOpen
    implicitWidth: 1280
    implicitHeight: 820
    minimumSize: Qt.size(720, 540)
    color: Color.background

    onVisibleChanged: {
      if (!visible) {
        root.appWindowOpen = false
      }
    }

    ShellContent {
      anchors.fill: parent
      calendarService: calService
      systemService: sysService
      surfaceService: surfService
      agentService: agentBridge
      deckData: root.deckData
      targetWorkspace: root.targetWorkspace
      // The tab lives here only: ShellContent asks for changes and never
      // writes its own copy, so this binding (and IPC openTab) keeps working.
      activeTab: root.activeTab
      onTabRequested: function(tabId) { root.activeTab = tabId }
      onDeckEdited: function(deck) { root.saveDeck(deck) }
      onCloseAppRequested: root.closeApp()
    }
  }

  Component.onCompleted: {
    Quickshell.execDetached(["mkdir", "-p", "-m", "700", Quickshell.env("HOME") + "/.config/omarchy/surface-panel"])
    deckLoader.running = true
    if (root.targetWorkspace !== 10) launchFocusTimer.restart()
  }
}
