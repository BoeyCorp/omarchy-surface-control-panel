import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import Quickshell.Bluetooth

Item {
  id: root

  // True while the panel window is open. Polls run only then; native
  // services (PipeWire, Hyprland, UPower, Bluetooth, MPRIS) stay live.
  property bool active: true
  // Output name of the Surface touchscreen (the bar widget setting).
  property string surfaceMonitor: "eDP-1"
  readonly property string scriptDir: decodeURIComponent(String(Qt.resolvedUrl("../scripts")).replace(/^file:\/\//, ""))

  // ===========================================================================
  // 1. Real-Time PipeWire Audio & Microphone (0ms Reactive Latency)
  // ===========================================================================
  readonly property var defaultSink: Pipewire.defaultAudioSink
  readonly property var defaultSource: Pipewire.defaultAudioSource
  readonly property var pwNodes: Pipewire.nodes ? Pipewire.nodes.values : []
  property string resolvedSinkName: ""

  readonly property var candidateSinks: {
    var list = []
    for (var i = 0; i < pwNodes.length; i++) {
      var n = pwNodes[i]
      if (n && n.isSink && !n.isStream) list.push(n)
    }
    if (defaultSink && list.indexOf(defaultSink) < 0) list.push(defaultSink)
    return list
  }

  readonly property var candidateSources: {
    var list = []
    for (var i = 0; i < pwNodes.length; i++) {
      var n = pwNodes[i]
      if (n && !n.isSink && !n.isStream) list.push(n)
    }
    if (defaultSource && list.indexOf(defaultSource) < 0) list.push(defaultSource)
    return list
  }

  // Resolve through any DSP / speaker-tuning sink to the physical output sink
  // (matching Omarchy's native audio panel so hardware volume keys and slider stay 100% in sync).
  readonly property var audioSink: {
    if (!resolvedSinkName || !defaultSink) return defaultSink
    if (String(defaultSink.name || "") === resolvedSinkName) return defaultSink
    for (var i = 0; i < pwNodes.length; i++) {
      var n = pwNodes[i]
      if (n && n.isSink && !n.isStream && String(n.name || "") === resolvedSinkName && n.audio)
        return n
    }
    return defaultSink
  }
  readonly property var audioSource: defaultSource

  PwObjectTracker { objects: root.candidateSinks }
  PwObjectTracker { objects: root.candidateSources }

  readonly property bool hasPipewireSink: !!(root.audioSink && root.audioSink.audio)
  readonly property bool hasPipewireSource: !!(root.audioSource && root.audioSource.audio)

  property int fallbackVolumePercent: 65
  property bool fallbackAudioMuted: false
  property bool fallbackMicMuted: false

  // Reactive bindings that NEVER get broken by imperative assignment
  readonly property int volumePercent: hasPipewireSink
    ? Math.max(0, Math.min(150, Math.round((Number(root.audioSink.audio.volume) || 0) * 100)))
    : fallbackVolumePercent
  readonly property bool audioMuted: hasPipewireSink
    ? !!root.audioSink.audio.muted
    : fallbackAudioMuted
  readonly property bool micMuted: hasPipewireSource
    ? !!root.audioSource.audio.muted
    : fallbackMicMuted
  property string audioSinkLabel: (root.audioSink && root.audioSink.description) ? String(root.audioSink.description) : "PipeWire"

  property bool resolveSinkQueued: false

  onDefaultSinkChanged: {
    root.resolvedSinkName = ""
    root.resolvePhysicalSink()
  }

  function resolvePhysicalSink() {
    if (resolveSinkProc.running) {
      root.resolveSinkQueued = true
      return
    }
    root.resolveSinkQueued = false
    resolveSinkProc.running = true
  }

  Timer {
    id: resolveSinkDelay
    interval: 150
    repeat: false
    onTriggered: root.resolvePhysicalSink()
  }

  Process {
    id: resolveSinkProc
    property string outBuf: ""
    command: ["/usr/share/omarchy/bin/omarchy-audio-output-sink"]
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { resolveSinkProc.outBuf += chunk }
    }
    onStarted: resolveSinkProc.outBuf = ""
    onExited: function(code) {
      var name = resolveSinkProc.outBuf.trim()
      resolveSinkProc.outBuf = ""
      if (code === 0 && name.length > 0) {
        root.resolvedSinkName = name
      } else {
        root.resolvedSinkName = ""
      }
      if (root.resolveSinkQueued) root.resolvePhysicalSink()
    }
  }

  // ===========================================================================
  // 2. Hyprland workspaces (native)
  // ===========================================================================
  property int fallbackWsUltrawide: 1
  property int fallbackWsSurface: 10

  readonly property var hyprMonitors: (Hyprland.monitors && Hyprland.monitors.values) ? Hyprland.monitors.values : []

  readonly property int activeWorkspaceUltrawide: {
    for (var i = 0; i < hyprMonitors.length; i++) {
      var m = hyprMonitors[i]
      if (m && m.name !== root.surfaceMonitor && m.activeWorkspace && m.activeWorkspace.id > 0)
        return Number(m.activeWorkspace.id)
    }
    return fallbackWsUltrawide
  }

  readonly property int activeWorkspaceSurface: {
    for (var i = 0; i < hyprMonitors.length; i++) {
      var m = hyprMonitors[i]
      if (m && m.name === root.surfaceMonitor && m.activeWorkspace && m.activeWorkspace.id > 0)
        return Number(m.activeWorkspace.id)
    }
    return fallbackWsSurface
  }

  // ===========================================================================
  // 3. Battery (UPower) and Bluetooth (BlueZ), both native
  // ===========================================================================
  readonly property var batteryDevice: UPower.displayDevice
  readonly property bool hasBattery: !!(batteryDevice && batteryDevice.isPresent)
  readonly property int batteryPercent: hasBattery ? Math.round(Number(batteryDevice.percentage || 0) * 100) : -1
  readonly property bool batteryCharging: {
    if (!hasBattery) return false
    if (typeof UPowerDeviceState !== "undefined" && batteryDevice.state !== undefined)
      return batteryDevice.state === UPowerDeviceState.Charging
    return !UPower.onBattery
  }

  readonly property var btAdapter: Bluetooth.defaultAdapter
  readonly property bool bluetoothPowered: !!(btAdapter && btAdapter.enabled)

  // ===========================================================================
  // 4. State read by scripts/system_status.py (no native source)
  // ===========================================================================
  property int brightnessPercent: 80
  property int pendingBrightnessPercent: 80
  property bool brightnessSetQueued: false
  property bool nightlightActive: false
  property bool tailscaleConnected: false
  property bool caffeineActive: false
  property bool screenRecording: false
  readonly property string stayAwakeStateDir: Quickshell.env("HOME") + "/.local/state/omarchy/indicators"

  // Empty when no player runs. The view then shows its own placeholder.
  property string mediaTitle: ""
  property string mediaArtist: "Idle"
  property string mediaStatus: "Stopped"
  property string mediaPlayer: ""
  property int mediaPositionSec: 0
  property int mediaDurationSec: 0
  readonly property real mediaProgress: mediaDurationSec > 0 ? Math.max(0, Math.min(1, mediaPositionSec / mediaDurationSec)) : 0

  // ===========================================================================
  // 5. Actions
  // ===========================================================================
  function refreshTelemetry() {
    if (telemetryProc.running) return
    telemetryProc.command = ["python3", root.scriptDir + "/system_status.py"].concat(root.hasPipewireSink ? [] : ["--audio"])
    telemetryProc.running = true
  }

  // Read the state again shortly after an action, once the command has run.
  Timer {
    id: telemetrySoon
    interval: 600
    onTriggered: root.refreshTelemetry()
  }

  property int pendingVolumePercent: 65
  property bool volumeSetQueued: false

  function setVolume(pct) {
    var clamped = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)))
    root.fallbackVolumePercent = clamped
    if (root.hasPipewireSink) {
      if (root.audioSink.audio.muted && clamped > 0) {
        root.audioSink.audio.muted = false
      }
      root.audioSink.audio.volume = clamped / 100.0
    } else {
      if (clamped > 0) root.fallbackAudioMuted = false
      root.pendingVolumePercent = clamped
      if (setVolumeProc.running) {
        root.volumeSetQueued = true
        return
      }
      root.volumeSetQueued = false
      if (clamped > 0) {
        setVolumeProc.command = ["sh", "-c", "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ \"$1\"", "set-volume", (clamped / 100.0).toFixed(2)]
      } else {
        setVolumeProc.command = ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", (clamped / 100.0).toFixed(2)]
      }
      setVolumeProc.running = true
    }
  }

  Process {
    id: setVolumeProc
    onExited: {
      if (root.volumeSetQueued) {
        root.setVolume(root.pendingVolumePercent)
      } else {
        telemetrySoon.restart()
      }
    }
  }

  function toggleAudioMute() {
    if (root.hasPipewireSink) {
      root.audioSink.audio.muted = !root.audioSink.audio.muted
    } else {
      root.fallbackAudioMuted = !root.fallbackAudioMuted
      Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
      telemetrySoon.restart()
    }
  }

  function toggleMicMute() {
    if (root.hasPipewireSource) {
      root.audioSource.audio.muted = !root.audioSource.audio.muted
    } else {
      root.fallbackMicMuted = !root.fallbackMicMuted
      Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-audio-input-mute"])
      telemetrySoon.restart()
    }
  }

  function switchAudioOutput() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-audio-output-switch"])
    resolveSinkDelay.restart()
  }

  function setBrightness(pct) {
    var clamped = Math.max(1, Math.min(100, Math.round(Number(pct) || 0)))
    root.brightnessPercent = clamped
    root.pendingBrightnessPercent = clamped

    if (setBrightnessProc.running) {
      root.brightnessSetQueued = true
      return
    }

    root.brightnessSetQueued = false
    setBrightnessProc.command = ["brightnessctl", "-q", "set", String(clamped) + "%"]
    setBrightnessProc.running = true
  }

  Process {
    id: setBrightnessProc
    onRunningChanged: {
      if (running) return
      if (root.brightnessSetQueued) {
        root.setBrightness(root.pendingBrightnessPercent)
      }
    }
  }

  // Use Omarchy's own toggle, so the tile, the Omarchy menu and the
  // nightlight indicator all read the same hyprsunset temperature.
  function toggleNightlight() {
    root.nightlightActive = !root.nightlightActive
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-toggle-nightlight"])
    telemetrySoon.restart()
  }

  function toggleTailscale() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.tailscale", "{}"])
  }

  function toggleBluetooth() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-bluetooth-power"])
  }

  // Omarchy's idle service treats the stay-awake indicator file as the source of truth,
  // so read it back instead of trusting a local flip.
  property bool caffeineProbeQueued: false

  function toggleCaffeine() {
    if (caffeineToggleProc.running) return
    root.caffeineActive = !root.caffeineActive
    caffeineToggleProc.running = true
  }

  function refreshCaffeine() {
    if (caffeineProbe.running) {
      root.caffeineProbeQueued = true
      return
    }
    root.caffeineProbeQueued = false
    caffeineProbe.running = true
  }

  Process {
    id: caffeineToggleProc
    command: ["/usr/share/omarchy/bin/omarchy-toggle-idle", "toggle"]
    onExited: root.refreshCaffeine()
  }

  Process {
    id: caffeineProbe
    command: ["bash", "-c", "mkdir -p \"$HOME/.local/state/omarchy/indicators\"; if [[ -f $HOME/.local/state/omarchy/indicators/stay-awake ]]; then echo yes; else echo no; fi"]
    stdout: SplitParser {
      onRead: function(line) { root.caffeineActive = String(line).trim() === "yes" }
    }
    onExited: {
      caffeineStateDirWatcher.reload()
      if (root.caffeineProbeQueued) root.refreshCaffeine()
    }
  }

  // Watch the directory: FileView cannot observe a file that does not exist yet.
  FileView {
    id: caffeineStateDirWatcher
    path: root.stayAwakeStateDir
    watchChanges: true
    printErrors: false
    onFileChanged: root.refreshCaffeine()
  }

  function switchWorkspace(wsNum) {
    var n = Math.max(1, Math.round(Number(wsNum) || 1))
    if (n <= 8) root.fallbackWsUltrawide = n
    else root.fallbackWsSurface = n
    Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "' + String(n) + '" })'])
  }

  function openWifiPanel() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.network", "{}"])
  }

  // omarchy-capture-screenrecording starts a region recording, or stops the
  // one in progress, so the tile works as a toggle.
  function toggleScreenRecording() {
    root.screenRecording = !root.screenRecording
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-capture-screenrecording"])
    telemetrySoon.restart()
  }

  function openThemePicker() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-theme-switcher"])
  }

  function openClipboardHistory() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.clipboard", "{}"])
  }

  function openPowerProfiles() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.power", "{}"])
  }

  function openOmarchyMenu() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.menu", "{\"menu\":\"root\"}"])
  }

  function lockSession() {
    // Nothing in Omarchy listens for logind lock signals; lock through the shell like Super+Ctrl+L.
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-system-lock"])
  }

  function runCommand(cmdArray) {
    if (!Array.isArray(cmdArray) || cmdArray.length === 0) return
    if (typeof cmdArray[0] !== "string" || cmdArray[0].length === 0) return
    if (!cmdArray.every(function(a) { return typeof a === "string" })) return
    Quickshell.execDetached(cmdArray)
  }

  // ===========================================================================
  // 6. Media: cliamp over its socket, else MPRIS (both without a process)
  // ===========================================================================
  readonly property var mprisPlayers: (Mpris.players && Mpris.players.values) ? Mpris.players.values : []
  property bool cliampActive: false
  // After a failed connect (cliamp not running), skip cliamp for 30 s, so a
  // stale socket file does not log a warning on every poll.
  property double cliampRetryAt: 0

  function findActiveMprisPlayer() {
    var players = root.mprisPlayers
    for (var i = 0; i < players.length; i++) {
      if (players[i] && players[i].isPlaying) return players[i]
    }
    for (var j = 0; j < players.length; j++) {
      var p2 = players[j]
      if (p2 && root.mediaPlayer && (p2.identity === root.mediaPlayer || p2.desktopEntry === root.mediaPlayer))
        return p2
    }
    for (var k = 0; k < players.length; k++) {
      if (players[k] && (players[k].trackTitle || players[k].trackArtist)) return players[k]
    }
    return null
  }

  function mediaCommand(cliampArg, mprisAction) {
    if (root.cliampActive) {
      Quickshell.execDetached(["cliamp", cliampArg])
    } else {
      var player = findActiveMprisPlayer()
      if (!player) return
      mprisAction(player)
    }
    mediaQuickRefresh.restart()
  }

  function mediaPlayPause() {
    mediaCommand("toggle", function(p) {
      if (p.canTogglePlaying) p.togglePlaying()
      else if (p.isPlaying && p.canPause) p.pause()
      else if (p.canPlay) p.play()
    })
  }

  function mediaNext() {
    mediaCommand("next", function(p) { if (p.canGoNext) p.next() })
  }

  function mediaPrev() {
    mediaCommand("prev", function(p) { if (p.canGoPrevious) p.previous() })
  }

  Timer {
    id: mediaQuickRefresh
    interval: 250
    onTriggered: root.refreshMedia()
  }

  function refreshMedia() {
    // cliamp first; its reply (or a failed connect) falls back to MPRIS.
    if (cliampSocket.connected) return
    if (Date.now() < root.cliampRetryAt) {
      root.cliampActive = false
      root.applyMpris()
      return
    }
    cliampTimeout.restart()
    cliampSocket.connected = true
  }

  function applyCliamp(snap) {
    var st = String(snap.state || "").toLowerCase()
    if (st !== "playing" && st !== "paused") return false
    var tr = snap.track || {}
    var ltr = snap.logical_track || {}
    var rawTitle = String(tr.title || ltr.title || "")
    var rawArtist = String(tr.artist || ltr.artist || "")
    var title = rawTitle
    var artist = rawArtist
    if (!rawArtist) {
      var dash = rawTitle.indexOf(" - ")
      if (dash > 0) {
        artist = rawTitle.slice(0, dash).trim()
        title = rawTitle.slice(dash + 3).trim()
      }
    }
    root.mediaPlayer = "cliamp"
    root.mediaStatus = st === "playing" ? "Playing" : "Paused"
    root.mediaTitle = title || ""
    root.mediaArtist = artist || "cliamp"
    root.mediaPositionSec = Math.max(0, Math.round(Number(snap.position) || 0))
    root.mediaDurationSec = Math.max(0, Math.round(Number(snap.duration) || 0))
    return true
  }

  function applyMpris() {
    var active = root.findActiveMprisPlayer()
    if (active) {
      root.mediaPlayer = active.identity || active.desktopEntry || "mpris"
      root.mediaStatus = active.isPlaying ? "Playing" : "Paused"
      root.mediaTitle = active.trackTitle || ""
      root.mediaArtist = active.trackArtist || "MPRIS"
      root.mediaPositionSec = Math.max(0, Math.round(Number(active.position) || 0))
      root.mediaDurationSec = Math.max(0, Math.round(Number(active.length) || 0))
    } else {
      root.mediaPlayer = ""
      root.mediaStatus = "Stopped"
      root.mediaTitle = ""
      root.mediaArtist = "Idle"
      root.mediaPositionSec = 0
      root.mediaDurationSec = 0
    }
  }

  function finishCliamp(ok) {
    cliampTimeout.stop()
    root.cliampActive = ok
    if (cliampSocket.connected) cliampSocket.connected = false
    if (!ok) root.applyMpris()
  }

  Socket {
    id: cliampSocket
    path: Quickshell.env("HOME") + "/.config/cliamp/cliamp.sock"
    onConnectedChanged: {
      if (connected) {
        write('{"version":2,"method":"runtime.snapshot"}\n')
        flush()
      }
    }
    onError: {
      root.cliampRetryAt = Date.now() + 30000
      root.finishCliamp(false)
    }
    parser: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        var ok = false
        try {
          ok = root.applyCliamp(JSON.parse(line).snapshot || {})
        } catch (e) {}
        root.finishCliamp(ok)
      }
    }
  }

  Timer {
    id: cliampTimeout
    interval: 500
    onTriggered: {
      root.cliampRetryAt = Date.now() + 30000
      root.finishCliamp(false)
    }
  }

  Timer {
    id: mediaPollTimer
    interval: 1500
    running: root.active
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refreshMedia()
  }

  // ===========================================================================
  // 7. Backlight watcher (one long-lived process that blocks on inotify)
  // ===========================================================================
  property int _brightnessRestarts: 0
  readonly property int _brightnessMaxRestarts: 8

  Timer {
    id: restartTimer
    interval: Math.min(30000, 1000 * Math.pow(2, Math.min(root._brightnessRestarts, 5)))
    repeat: false
    onTriggered: {
      if (root.active && !brightnessWatcherProc.running) brightnessWatcherProc.running = true
    }
  }

  Process {
    id: brightnessWatcherProc
    running: root.active
    command: ["python3", "-u", root.scriptDir + "/backlight_watch.py"]

    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        var val = parseInt(line.trim(), 10)
        if (!isNaN(val) && val >= 0 && val <= 100) {
          root._brightnessRestarts = 0
          root.brightnessPercent = val
        }
      }
    }

    onExited: {
      if (!root.active) return
      if (root._brightnessRestarts < root._brightnessMaxRestarts) {
        root._brightnessRestarts++
        restartTimer.restart()
      }
    }
  }

  // ===========================================================================
  // 8. Status poll (only while the panel is open)
  // ===========================================================================
  Process {
    id: telemetryProc
    property string outBuf: ""
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { telemetryProc.outBuf += chunk }
    }
    onStarted: telemetryProc.outBuf = ""
    onExited: function(code) {
      var text = telemetryProc.outBuf.trim()
      telemetryProc.outBuf = ""
      if (code !== 0 || !text) return
      try {
        var d = JSON.parse(text)
        root.nightlightActive = d.nightlight === true
        root.tailscaleConnected = d.tailscale === true
        root.screenRecording = d.rec === true
        if (d.vol !== undefined) {
          root.fallbackVolumePercent = Number(d.vol) || 0
          root.fallbackAudioMuted = d.muted === true
          root.fallbackMicMuted = d.micMuted === true
        }
      } catch (e) {}
    }
  }

  Timer {
    interval: 10000
    running: root.active
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refreshTelemetry()
  }

  Timer {
    interval: 15000
    running: root.active
    repeat: true
    onTriggered: root.resolvePhysicalSink()
  }

  onActiveChanged: {
    if (active) {
      root._brightnessRestarts = 0
      restartTimer.stop()
      if (!brightnessWatcherProc.running) brightnessWatcherProc.running = true
      root.resolvePhysicalSink()
      root.refreshCaffeine()
    } else {
      restartTimer.stop()
      if (brightnessWatcherProc.running) brightnessWatcherProc.running = false
    }
  }

  Component.onCompleted: {
    if (root.active && !brightnessWatcherProc.running) brightnessWatcherProc.running = true
    root.resolvePhysicalSink()
    root.refreshCaffeine()
  }
}
