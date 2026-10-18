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

  property var shell: null
  property var manifest: null

  property string targetMonitor: "eDP-1"
  property int targetWorkspace: 10
  property bool appWindowOpen: true
  property string activeTab: "home"
  property var deckData: ({})

  readonly property string defaultDeckPath: decodeURIComponent(String(Qt.resolvedUrl("../config/default-deck.json")).replace(/^file:\/\//, ""))
  readonly property string userDeckPath: Quickshell.env("HOME") + "/.config/omarchy/surface-panel/deck.json"

  readonly property var surfaceScreen: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) {
      if (screens[i] && screens[i].name === root.targetMonitor) return screens[i]
    }
    return screens.length > 0 ? screens[screens.length - 1] : null
  }

  readonly property alias calendarService: calService
  readonly property alias systemService: sysService
  readonly property alias surfaceService: surfService
  readonly property alias agentService: agentBridge

  function applySettings(settings) {
    if (!settings) return
    if (settings.targetMonitor) root.targetMonitor = String(settings.targetMonitor)
    if (settings.targetWorkspace) root.targetWorkspace = Number(settings.targetWorkspace) || 10
    if (settings.m365IcsUrl !== undefined) {
      calService.icsUrl = String(settings.m365IcsUrl || "")
    }
    if (settings.refreshMinutes !== undefined) {
      calService.refreshMinutes = Math.max(1, Number(settings.refreshMinutes) || 5)
    }
  }

  function focusAppWindow() {
    Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "' + String(root.targetWorkspace) + '" })'])
    Quickshell.execDetached(["hyprctl", "dispatch", "focuswindow", "title:^Omarchy Surface Control Panel$"])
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

  M365CalendarService {
    id: calService
  }

  SystemActionService {
    id: sysService
  }

  SurfaceDaemonClient {
    id: surfService
  }

  AgentHubBridge {
    id: agentBridge
  }

  // Load Macro Deck JSON
  Process {
    id: deckLoader
    property string buf: ""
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
      if (code !== 0 || !raw) return
      try {
        root.deckData = JSON.parse(raw)
      } catch (e) {}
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
    function openTab(tabId: string) {
      if (tabId === "home" || tabId === "calendar" || tabId === "deck" || tabId === "studio") {
        root.activeTab = tabId
        root.launch()
      }
    }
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
    minimumSize: Qt.size(900, 600)
    color: Color.background || "#1a1b26"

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
      activeTab: root.activeTab
      onCloseAppRequested: root.closeApp()
      onActiveTabChanged: {
        if (root.activeTab !== activeTab) root.activeTab = activeTab
      }
    }
  }

  Component.onCompleted: {
    deckLoader.running = true
  }
}
