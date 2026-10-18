import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import "../services"

// Root service for boeycorp.surface-panel.
// Supports TWO windowing modes on the Surface touchscreen (eDP-1):
//   1. "workspace" (DEFAULT): Full-screen FloatingWindow bound via Hyprland
//      window rule to eDP-1 Workspace 10.
//   2. "overlay": LayerShell PanelWindow pinned directly to eDP-1 on WlrLayer.Overlay.
Item {
  id: root

  property var shell: null
  property var manifest: null

  property string targetMonitor: "eDP-1"
  property int targetWorkspace: 10
  property string windowMode: "workspace" // "workspace" | "overlay"
  property bool workspaceWindowEnabled: true
  property bool overlayVisible: false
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
    if (settings.defaultMode === "overlay" || settings.defaultMode === "workspace") {
      root.windowMode = String(settings.defaultMode)
    }
    if (settings.m365IcsUrl !== undefined) {
      calService.icsUrl = String(settings.m365IcsUrl || "")
    }
    if (settings.refreshMinutes !== undefined) {
      calService.refreshMinutes = Math.max(1, Number(settings.refreshMinutes) || 5)
    }
  }

  function toggleWindowMode() {
    if (root.windowMode === "workspace") {
      root.windowMode = "overlay"
      root.overlayVisible = true
    } else {
      root.overlayVisible = false
      root.windowMode = "workspace"
      root.workspaceWindowEnabled = true
      focusSurfaceWorkspace()
    }
  }

  function focusSurfaceWorkspace() {
    root.workspaceWindowEnabled = true
    Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "' + String(root.targetWorkspace) + '" })'])
  }

  function toggleOverlay() {
    if (root.windowMode !== "overlay") {
      root.windowMode = "overlay"
      root.overlayVisible = true
    } else {
      root.overlayVisible = !root.overlayVisible
    }
  }

  function toggle() {
    if (root.windowMode === "overlay") {
      toggleOverlay()
    } else {
      focusSurfaceWorkspace()
    }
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
    function toggle() { root.toggle() }
    function focusWorkspace() { root.focusSurfaceWorkspace() }
    function toggleOverlay() { root.toggleOverlay() }
    function setMode(mode: string) {
      if (mode === "overlay") {
        root.windowMode = "overlay"
        root.overlayVisible = true
      } else {
        root.overlayVisible = false
        root.windowMode = "workspace"
        root.workspaceWindowEnabled = true
      }
    }
    function refreshCalendar() { calService.refresh() }
    function openTab(tabId: string) {
      if (tabId === "home" || tabId === "calendar" || tabId === "deck" || tabId === "studio") {
        root.activeTab = tabId
        if (root.windowMode === "workspace") {
          root.focusSurfaceWorkspace()
        } else {
          root.overlayVisible = true
        }
      }
    }
  }

  // ===========================================================================
  // MODE 1 (DEFAULT): Workspace 10 Full-Screen Window on eDP-1
  // ===========================================================================
  FloatingWindow {
    id: workspaceWindow
    title: "Omarchy Surface Control Panel"
    visible: root.windowMode === "workspace" && root.workspaceWindowEnabled
    color: Color.background || "#1a1b26"
    implicitWidth: 1500
    implicitHeight: 1000
    minimumSize: Qt.size(900, 600)

    ShellContent {
      anchors.fill: parent
      calendarService: calService
      systemService: sysService
      surfaceService: surfService
      agentService: agentBridge
      deckData: root.deckData
      activeTab: root.activeTab
      windowMode: "workspace"
      onToggleWindowMode: root.toggleWindowMode()
      onFocusWorkspaceRequested: root.focusSurfaceWorkspace()
      onActiveTabChanged: {
        if (root.activeTab !== activeTab) root.activeTab = activeTab
      }
    }
  }

  // ===========================================================================
  // MODE 2: LayerShell Overlay Window on eDP-1
  // ===========================================================================
  PanelWindow {
    id: overlayWindow
    screen: root.surfaceScreen
    visible: root.windowMode === "overlay" && root.overlayVisible
    anchors { top: true; bottom: true; left: true; right: true }
    color: Color.background || "#1a1b26"
    WlrLayershell.namespace: "omarchy-surface-control-panel"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore

    ShellContent {
      anchors.fill: parent
      calendarService: calService
      systemService: sysService
      surfaceService: surfService
      agentService: agentBridge
      deckData: root.deckData
      activeTab: root.activeTab
      windowMode: "overlay"
      onToggleWindowMode: root.toggleWindowMode()
      onCloseOverlayRequested: root.overlayVisible = false
      onFocusWorkspaceRequested: root.focusSurfaceWorkspace()
      onActiveTabChanged: {
        if (root.activeTab !== activeTab) root.activeTab = activeTab
      }
    }
  }

  Component.onCompleted: {
    deckLoader.running = true
  }
}
