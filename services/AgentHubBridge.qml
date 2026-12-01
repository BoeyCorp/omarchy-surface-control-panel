import QtQuick 6.11
import Quickshell
import Quickshell.Io

Item {
  id: root

  // True while the panel window is open; the poll runs only then.
  property bool active: true
  readonly property string scriptDir: decodeURIComponent(String(Qt.resolvedUrl("../scripts")).replace(/^file:\/\//, ""))

  // Backward-compatible properties for ShellRoot.qml header pill & SurfaceControlPanel
  property int activeAgentCount: 0
  property string activeSummary: "Idle"
  property int claudeQuotaLeft: 100
  property int antigravityQuotaLeft: 100

  // Full Overview tab properties (double for cumulative token counters to avoid 32-bit int overflow)
  property int todayPrompts: 0
  property int todaySteps: 0
  property double todayTotalTokens: 0
  property int totalPrompts: 0
  property real todayCacheHitRate: 0
  property double todayCacheReadTokens: 0
  property var todayTokensByAgent: ({ claude: 0, antigravity: 0, codex: 0 })
  property var activeAgentCounts: ({ claude: 0, antigravity: 0, codex: 0 })
  property var activeSessions: []
  property var claudeOverview: ({ model: "Claude", activeCount: 0, state: "ok", message: "", quotaGroups: [] })
  property var antigravityOverview: ({ model: "Gemini", activeCount: 0, state: "ok", message: "", quotaGroups: [] })
  property var codexOverview: ({ model: "Codex", activeCount: 0, state: "ok", message: "", quotaGroups: [] })
  property var topTools: []

  function formatNumber(n) {
    if (n === undefined || n === null) return "0"
    var num = Number(n)
    if (isNaN(num)) return "0"
    if (num >= 1e9) return (num / 1e9).toFixed(2) + "B"
    if (num >= 1e6) return (num / 1e6).toFixed(1) + "M"
    if (num >= 1e3) return (num / 1e3).toFixed(1) + "K"
    return String(Math.round(num))
  }

  function refresh() {
    if (pollProc.running) return
    pollProc.running = true
  }

  function openAgentHub() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "boeycorp.agent-hub", "{}"])
  }

  Process {
    id: pollProc
    property string outBuf: ""
    command: ["python3", root.scriptDir + "/agent_hub_status.py"]

    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        pollProc.outBuf += chunk
      }
    }

    onStarted: {
      pollProc.outBuf = ""
    }

    onExited: function(code) {
      var text = pollProc.outBuf.trim()
      pollProc.outBuf = ""
      if (code !== 0 || !text) return

      try {
        var d = JSON.parse(text)
        if (typeof d.activeAgentCount === "number")
          root.activeAgentCount = d.activeAgentCount
        if (typeof d.activeSummary === "string")
          root.activeSummary = d.activeSummary
        if (typeof d.claudeQuotaLeft === "number")
          root.claudeQuotaLeft = d.claudeQuotaLeft
        if (typeof d.antigravityQuotaLeft === "number")
          root.antigravityQuotaLeft = d.antigravityQuotaLeft

        if (typeof d.todayPrompts === "number")
          root.todayPrompts = d.todayPrompts
        if (typeof d.todaySteps === "number")
          root.todaySteps = d.todaySteps
        if (typeof d.todayTotalTokens === "number")
          root.todayTotalTokens = d.todayTotalTokens
        if (typeof d.totalPrompts === "number")
          root.totalPrompts = d.totalPrompts
        if (typeof d.todayCacheHitRate === "number")
          root.todayCacheHitRate = d.todayCacheHitRate
        if (typeof d.todayCacheReadTokens === "number")
          root.todayCacheReadTokens = d.todayCacheReadTokens
        if (d.todayTokensByAgent)
          root.todayTokensByAgent = d.todayTokensByAgent
        if (d.activeAgentCounts)
          root.activeAgentCounts = d.activeAgentCounts
        if (Array.isArray(d.activeSessions))
          root.activeSessions = d.activeSessions
        if (d.claudeOverview)
          root.claudeOverview = d.claudeOverview
        if (d.antigravityOverview)
          root.antigravityOverview = d.antigravityOverview
        if (d.codexOverview)
          root.codexOverview = d.codexOverview
        if (Array.isArray(d.topTools))
          root.topTools = d.topTools
      } catch (e) {
        console.warn("AgentHubBridge: failed to parse JSON:", e)
      }
    }
  }

  onActiveChanged: {
    if (active) {
      root.refresh()
      pollTimer.restart()
    } else {
      pollTimer.stop()
    }
  }

  Timer {
    id: pollTimer
    interval: 10000
    running: root.active
    repeat: true
    triggeredOnStart: false
    onTriggered: root.refresh()
  }

  Component.onCompleted: {
    if (root.active) root.refresh()
  }
}
