import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris

Item {
  id: root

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

  onDefaultSinkChanged: resolvePhysicalSink()

  function resolvePhysicalSink() {
    if (!resolveSinkProc.running) resolveSinkProc.running = true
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
      }
    }
  }

  // ===========================================================================
  // 2. Real-Time Hyprland Cross-Monitor Workspaces
  // ===========================================================================
  property int fallbackWsUltrawide: 1
  property int fallbackWsSurface: 10

  readonly property int activeWorkspaceUltrawide: {
    var mons = (Hyprland.monitors && Hyprland.monitors.values) ? Hyprland.monitors.values : []
    for (var i = 0; i < mons.length; i++) {
      var m = mons[i]
      if (m && m.name !== "eDP-1" && m.activeWorkspace && m.activeWorkspace.id > 0) {
        return Number(m.activeWorkspace.id)
      }
    }
    return fallbackWsUltrawide
  }

  readonly property int activeWorkspaceSurface: {
    var mons = (Hyprland.monitors && Hyprland.monitors.values) ? Hyprland.monitors.values : []
    for (var i = 0; i < mons.length; i++) {
      var m = mons[i]
      if (m && m.name === "eDP-1" && m.activeWorkspace && m.activeWorkspace.id > 0) {
        return Number(m.activeWorkspace.id)
      }
    }
    return fallbackWsSurface
  }

  // ===========================================================================
  // 3. Surface Hardware, Battery, Media & Environment Properties
  // ===========================================================================
  property int brightnessPercent: 80
  property int pendingBrightnessPercent: 80
  property bool brightnessSetQueued: false
  property bool nightlightActive: false
  property bool tailscaleConnected: false
  property bool bluetoothPowered: false
  property int bluetoothDeviceCount: 0
  property bool caffeineActive: false
  property bool screenRecording: false
  readonly property string stayAwakeStateDir: Quickshell.env("HOME") + "/.local/state/omarchy/indicators"

  property int batteryPercent: 100
  property string batteryStatus: "Charging"

  // Media (cliamp socket primary, MPRIS fallback)
  property string mediaTitle: "No active media"
  property string mediaArtist: "Idle"
  property string mediaStatus: "Stopped"
  property string mediaPlayer: ""
  property int mediaPositionSec: 0
  property int mediaDurationSec: 0
  readonly property real mediaProgress: mediaDurationSec > 0 ? Math.max(0, Math.min(1, mediaPositionSec / mediaDurationSec)) : 0

  property string weatherSummary: "Omarchy"
  property string networkHostname: ""
  property string unraidHostname: "BoeyCorp-Dev-01"
  property string unraidStatus: "Offline"
  property string networkHostStatus: ""

  // ===========================================================================
  // 4. Actions & Controls
  // ===========================================================================
  function refreshTelemetry() {
    if (telemetryProc.running) return
    telemetryProc.running = true
  }

  function setVolume(pct) {
    var clamped = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)))
    root.fallbackVolumePercent = clamped
    if (root.hasPipewireSink) {
      if (root.audioSink.audio.muted && clamped > 0) {
        root.audioSink.audio.muted = false
      }
      root.audioSink.audio.volume = clamped / 100.0
    } else {
      Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", (clamped / 100.0).toFixed(2)])
    }
  }

  function toggleAudioMute() {
    if (root.hasPipewireSink) {
      root.audioSink.audio.muted = !root.audioSink.audio.muted
    } else {
      root.fallbackAudioMuted = !root.fallbackAudioMuted
      Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
      Qt.callLater(refreshTelemetry)
    }
  }

  function toggleMicMute() {
    if (root.hasPipewireSource) {
      root.audioSource.audio.muted = !root.audioSource.audio.muted
    } else {
      root.fallbackMicMuted = !root.fallbackMicMuted
      Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-audio-input-mute"])
      Qt.callLater(refreshTelemetry)
    }
  }

  function switchAudioOutput() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-audio-output-switch"])
    Qt.callLater(resolvePhysicalSink)
    Qt.callLater(refreshTelemetry)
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

  function toggleNightlight() {
    Quickshell.execDetached(["sh", "-c", "if pgrep -x hyprsunset >/dev/null; then pkill -x hyprsunset; else hyprsunset -t 4500 & fi"])
    root.nightlightActive = !root.nightlightActive
  }

  function toggleTailscale() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.tailscale", "{}"])
  }

  function toggleBluetooth() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-bluetooth-power"])
    Qt.callLater(refreshTelemetry)
  }

  // Omarchy's idle service treats the stay-awake indicator file as the source of truth,
  // so read it back instead of trusting a local flip.
  function toggleCaffeine() {
    if (caffeineToggleProc.running) return
    root.caffeineActive = !root.caffeineActive
    caffeineToggleProc.running = true
  }

  function refreshCaffeine() {
    if (!caffeineProbe.running) caffeineProbe.running = true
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
    onExited: caffeineStateDirWatcher.reload()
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
    var luaExpr = 'hl.dsp.focus({ workspace = "' + String(n) + '" })'
    Quickshell.execDetached(["hyprctl", "dispatch", luaExpr])
    Qt.callLater(refreshTelemetry)
  }

  function openWifiPanel() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "omarchy.network", "{}"])
  }

  // omarchy-capture-screenrecording starts a region recording, or stops the
  // one in progress, so the tile works as a toggle.
  function toggleScreenRecording() {
    root.screenRecording = !root.screenRecording
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-capture-screenrecording"])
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

  function findActiveMprisPlayer() {
    var players = (Mpris.players && Mpris.players.values) ? Mpris.players.values : []
    for (var i = 0; i < players.length; i++) {
      var p = players[i]
      if (p && p.isPlaying) return p
    }
    for (var j = 0; j < players.length; j++) {
      var p2 = players[j]
      if (!p2) continue
      if (root.mediaPlayer && (p2.identity === root.mediaPlayer || p2.desktopEntry === root.mediaPlayer))
        return p2
    }
    for (var k = 0; k < players.length; k++) {
      var p3 = players[k]
      if (p3 && (p3.trackTitle || p3.trackArtist)) return p3
    }
    return null
  }

  function mediaPlayPause() {
    if (root.mediaPlayer === "cliamp" || !findActiveMprisPlayer()) {
      Quickshell.execDetached(["/usr/bin/cliamp", "toggle"])
      mediaQuickRefresh.restart()
      return
    }
    var mprisPlayer = findActiveMprisPlayer()
    if (mprisPlayer) {
      if (mprisPlayer.canTogglePlaying) mprisPlayer.togglePlaying()
      else if (mprisPlayer.isPlaying && mprisPlayer.canPause) mprisPlayer.pause()
      else if (mprisPlayer.canPlay) mprisPlayer.play()
      mediaQuickRefresh.restart()
    }
  }

  function mediaNext() {
    if (root.mediaPlayer === "cliamp" || !findActiveMprisPlayer()) {
      Quickshell.execDetached(["/usr/bin/cliamp", "next"])
      mediaQuickRefresh.restart()
      return
    }
    var mprisPlayer = findActiveMprisPlayer()
    if (mprisPlayer && mprisPlayer.next) {
      mprisPlayer.next()
      mediaQuickRefresh.restart()
    }
  }

  function mediaPrev() {
    if (root.mediaPlayer === "cliamp" || !findActiveMprisPlayer()) {
      Quickshell.execDetached(["/usr/bin/cliamp", "prev"])
      mediaQuickRefresh.restart()
      return
    }
    var mprisPlayer = findActiveMprisPlayer()
    if (mprisPlayer && mprisPlayer.previous) {
      mprisPlayer.previous()
      mediaQuickRefresh.restart()
    }
  }

  Timer {
    id: mediaQuickRefresh
    interval: 150
    repeat: false
    onTriggered: root.refreshMedia()
  }

  function runCommand(cmdArray) {
    if (!Array.isArray(cmdArray) || cmdArray.length === 0) return
    Quickshell.execDetached(cmdArray)
  }

  function fallbackToMpris() {
    var players = (Mpris.players && Mpris.players.values) ? Mpris.players.values : []
    var active = null
    for (var i = 0; i < players.length; i++) {
      var p = players[i]
      if (p && p.isPlaying) {
        active = p
        break
      }
      if (!active && p && (p.trackTitle || p.trackArtist)) {
        active = p
      }
    }

    if (active) {
      root.mediaPlayer = active.identity || active.desktopEntry || "mpris"
      root.mediaStatus = active.isPlaying ? "Playing" : "Paused"
      root.mediaTitle = active.trackTitle || "No active media"
      root.mediaArtist = active.trackArtist || "MPRIS"
      root.mediaPositionSec = Math.round(Number(active.position) || 0)
      root.mediaDurationSec = Math.round(Number(active.length) || 0)
    } else {
      root.mediaPlayer = ""
      root.mediaStatus = "Stopped"
      root.mediaTitle = "No active media"
      root.mediaArtist = "Idle"
      root.mediaPositionSec = 0
      root.mediaDurationSec = 0
    }
  }

  function refreshMedia() {
    if (mediaPollProc.running) return
    mediaPollProc.running = true
  }

  Process {
    id: mediaPollProc
    property string outBuf: ""
    command: [
      "python3",
      "-c",
      "import socket, os, json\n" +
      "sock = os.path.expanduser('~/.config/cliamp/cliamp.sock')\n" +
      "res = {'active': False}\n" +
      "if os.path.exists(sock):\n" +
      "    try:\n" +
      "        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)\n" +
      "        s.settimeout(0.4)\n" +
      "        s.connect(sock)\n" +
      "        s.sendall(b'{\"version\":2,\"method\":\"runtime.snapshot\"}\\n')\n" +
      "        buf = ''\n" +
      "        while True:\n" +
      "            chunk = s.recv(4096)\n" +
      "            if not chunk: break\n" +
      "            buf += chunk.decode('utf-8', 'replace')\n" +
      "            if '\\n' in buf: break\n" +
      "        s.close()\n" +
      "        snap = json.loads(buf).get('snapshot') or {}\n" +
      "        st = snap.get('state', '').lower()\n" +
      "        if st in ('playing', 'paused'):\n" +
      "            tr = snap.get('track') or {}\n" +
      "            ltr = snap.get('logical_track') or {}\n" +
      "            raw_title = tr.get('title') or ltr.get('title') or ''\n" +
      "            raw_artist = tr.get('artist') or ltr.get('artist') or ''\n" +
      "            if ' - ' in raw_title:\n" +
      "                parts = raw_title.split(' - ', 1)\n" +
      "                artist, title = parts[0].strip(), parts[1].strip()\n" +
      "            else:\n" +
      "                artist = raw_artist if raw_artist else 'cliamp'\n" +
      "                title = raw_title\n" +
      "            res = {\n" +
      "                'active': True,\n" +
      "                'stat': 'Playing' if st == 'playing' else 'Paused',\n" +
      "                'title': title or 'No active media',\n" +
      "                'artist': artist or 'cliamp',\n" +
      "                'pos': int(round(float(snap.get('position') or 0))),\n" +
      "                'dur': int(round(float(snap.get('duration') or 0))),\n" +
      "                'player': 'cliamp'\n" +
      "            }\n" +
      "    except Exception:\n" +
      "        pass\n" +
      "print(json.dumps(res))\n"
    ]

    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        mediaPollProc.outBuf += chunk
      }
    }

    onStarted: {
      mediaPollProc.outBuf = ""
    }

    onExited: function(code) {
      var text = mediaPollProc.outBuf.trim()
      mediaPollProc.outBuf = ""
      if (code === 0 && text) {
        try {
          var d = JSON.parse(text)
          if (d.active) {
            root.mediaPlayer = d.player || "cliamp"
            root.mediaStatus = d.stat || "Stopped"
            root.mediaTitle = d.title || "No active media"
            root.mediaArtist = d.artist || "cliamp"
            root.mediaPositionSec = Number(d.pos) || 0
            root.mediaDurationSec = Number(d.dur) || 0
            return
          }
        } catch (e) {}
      }
      root.fallbackToMpris()
    }
  }

  Timer {
    id: mediaPollTimer
    interval: 1500
    running: true
    repeat: true
    onTriggered: root.refreshMedia()
  }

  // ===========================================================================
  // 5. Persistent Real-Time Event-Driven Backlight & Brightness Watcher
  // ===========================================================================
  Timer {
    id: restartTimer
    interval: 1000
    repeat: false
    onTriggered: brightnessWatcherProc.running = true
  }

  Process {
    id: brightnessWatcherProc
    running: true
    command: [
      "python3",
      "-u",
      "-c",
      "import glob, os, sys, shutil, subprocess, time\n" +
      "def read_pct():\n" +
      "    for b in glob.glob('/sys/class/backlight/*/brightness'):\n" +
      "        m = os.path.join(os.path.dirname(b), 'max_brightness')\n" +
      "        if os.path.exists(m):\n" +
      "            try:\n" +
      "                cur = float(open(b).read().strip())\n" +
      "                mx = float(open(m).read().strip())\n" +
      "                if mx > 0:\n" +
      "                    return int(round(cur * 100.0 / mx))\n" +
      "            except Exception:\n" +
      "                pass\n" +
      "    return None\n" +
      "p = read_pct()\n" +
      "if p is not None:\n" +
      "    print(p, flush=True)\n" +
      "while True:\n" +
      "    files = glob.glob('/sys/class/backlight/*/brightness')\n" +
      "    has_inotify = (shutil.which('inotifywait') is not None) and len(files) > 0\n" +
      "    cmd = ['inotifywait', '-m', '-q', '-e', 'modify,close_write'] + files if has_inotify else ['udevadm', 'monitor', '--udev', '--subsystem-match=backlight']\n" +
      "    try:\n" +
      "        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)\n" +
      "        for line in iter(proc.stdout.readline, ''):\n" +
      "            val = read_pct()\n" +
      "            if val is not None:\n" +
      "                print(val, flush=True)\n" +
      "    except Exception:\n" +
      "        pass\n" +
      "    time.sleep(1)\n"
    ]

    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        var trimmed = line.trim()
        if (!trimmed) return
        var val = parseInt(trimmed, 10)
        if (!isNaN(val) && val >= 0 && val <= 100) {
          root.brightnessPercent = val
        }
      }
    }

    onExited: restartTimer.restart()
  }

  // ===========================================================================
  // 6. System Telemetry & Periodic Sync
  // ===========================================================================
  Process {
    id: telemetryProc
    property string outBuf: ""
    command: [
      "python3",
      "-c",
      "import json, os, subprocess, glob, socket\n" +
      "def sh(cmd):\n" +
      "  try:\n" +
      "    return subprocess.check_output(cmd, shell=True, stderr=subprocess.DEVNULL, timeout=1.5).decode().strip()\n" +
      "  except Exception:\n" +
      "    return ''\n" +
      "vol_raw = sh('wpctl get-volume @DEFAULT_AUDIO_SINK@')\n" +
      "vol = 65\n" +
      "muted = 'MUTED' in vol_raw\n" +
      "for tok in vol_raw.split():\n" +
      "  try:\n" +
      "    vol = int(round(float(tok) * 100)); break\n" +
      "  except Exception: pass\n" +
      "mic_raw = sh('wpctl get-volume @DEFAULT_AUDIO_SOURCE@')\n" +
      "mic_muted = 'MUTED' in mic_raw\n" +
      "br_raw = sh('brightnessctl -m')\n" +
      "br = 80\n" +
      "if ',' in br_raw:\n" +
      "  parts = br_raw.split(',')\n" +
      "  if len(parts) >= 4 and parts[3].endswith('%'):\n" +
      "    try: br = int(parts[3][:-1])\n" +
      "    except Exception: pass\n" +
      "bat_pct, bat_stat = 100, 'AC'\n" +
      "for b in ['BAT0', 'BAT1', 'BATT']:\n" +
      "  cap = f'/sys/class/power_supply/{b}/capacity'\n" +
      "  st = f'/sys/class/power_supply/{b}/status'\n" +
      "  if os.path.exists(cap):\n" +
      "    try:\n" +
      "      bat_pct = int(open(cap).read().strip())\n" +
      "      bat_stat = open(st).read().strip() if os.path.exists(st) else 'OK'\n" +
      "      break\n" +
      "    except Exception: pass\n" +
      "nl = bool(sh('pgrep -x hyprsunset'))\n" +
      "ts = '100.' in sh('tailscale ip -4')\n" +
      "bt = 'Powered: yes' in sh('bluetoothctl show')\n" +
      "rec = bool(sh('pgrep -f \"^gpu-screen-recorder\"'))\n" +
      "mons_raw = sh('hyprctl monitors -j')\n" +
      "ws_uw, ws_surf = 1, 10\n" +
      "try:\n" +
      "  for m in json.loads(mons_raw):\n" +
      "    n = m.get('name', '')\n" +
      "    w = m.get('activeWorkspace', {}).get('id', 1)\n" +
      "    if n == 'eDP-1': ws_surf = int(w)\n" +
      "    else: ws_uw = int(w)\n" +
      "except Exception: pass\n" +
      "w_summary = 'Omarchy'\n" +
      "try:\n" +
      "  cache_dirs = [os.path.expanduser('~/.cache/linecast/weather'), os.path.expanduser('~/.cache'), os.path.expanduser('~/.local/state')]\n" +
      "  w_files = []\n" +
      "  for cd in cache_dirs:\n" +
      "    if os.path.isdir(cd):\n" +
      "      w_files.extend(glob.glob(os.path.join(cd, 'forecast_*.json')))\n" +
      "      w_files.extend(glob.glob(os.path.join(cd, '*weather*.json')))\n" +
      "  if w_files:\n" +
      "    w_files.sort(key=os.path.getmtime, reverse=True)\n" +
      "    loc_name = ''\n" +
      "    loc_file = os.path.expanduser('~/.cache/linecast/weather/location.json')\n" +
      "    if os.path.exists(loc_file):\n" +
      "      try:\n" +
      "        ld = json.load(open(loc_file))\n" +
      "        loc_name = ld.get('address', {}).get('city') or ld.get('name', '').split(',')[0]\n" +
      "      except Exception: pass\n" +
      "    for wf in w_files:\n" +
      "      try:\n" +
      "        wd = json.load(open(wf))\n" +
      "        curr = wd.get('current', {})\n" +
      "        if 'temperature_2m' in curr:\n" +
      "          t = round(curr['temperature_2m'])\n" +
      "          u = wd.get('current_units', {}).get('temperature_2m', '\\u00b0C')\n" +
      "          w_summary = f'{t}{u} {loc_name}'.strip() if loc_name else f'{t}{u}'\n" +
      "          break\n" +
      "      except Exception: pass\n" +
      "except Exception: pass\n" +
      "host_name = ''\n" +
      "try: host_name = socket.gethostname()\n" +
      "except Exception: host_name = sh('hostname')\n" +
      "unraid_host = 'BoeyCorp-Dev-01'\n" +
      "unraid_stat = 'Offline'\n" +
      "unraid_cfg = os.path.expanduser('~/.config/omarchy-unraid/config.json')\n" +
      "if os.path.exists(unraid_cfg):\n" +
      "  try:\n" +
      "    uc = json.load(open(unraid_cfg))\n" +
      "    unraid_host = uc.get('hostname', unraid_host)\n" +
      "    for ep in uc.get('endpoints', []):\n" +
      "      base = ep.get('baseUrl', '')\n" +
      "      h = base.replace('http://', '').replace('https://', '').split('/')[0].split(':')[0]\n" +
      "      if h:\n" +
      "        try:\n" +
      "          s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)\n" +
      "          s.settimeout(0.2)\n" +
      "          if s.connect_ex((h, 80)) == 0:\n" +
      "            unraid_stat = 'Online'\n" +
      "            s.close(); break\n" +
      "          s.close()\n" +
      "        except Exception: pass\n" +
      "  except Exception: pass\n" +
      "print(json.dumps({\n" +
      "  'vol': vol, 'muted': muted, 'micMuted': mic_muted, 'br': br,\n" +
      "  'batPct': bat_pct, 'batStat': bat_stat, 'nightlight': nl, 'tailscale': ts, 'bt': bt, 'rec': rec,\n" +
      "  'activeWsUltrawide': ws_uw, 'activeWsSurface': ws_surf,\n" +
      "  'weatherSummary': w_summary, 'hostname': host_name,\n" +
      "  'unraidHost': unraid_host, 'unraidStatus': unraid_stat\n" +
      "}))\n"
    ]

    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        telemetryProc.outBuf += chunk
      }
    }

    onStarted: {
      telemetryProc.outBuf = ""
    }

    onExited: function(code) {
      var text = telemetryProc.outBuf.trim()
      telemetryProc.outBuf = ""
      if (code !== 0 || !text) return
      try {
        var d = JSON.parse(text)
        root.fallbackVolumePercent = Number(d.vol) || 0
        root.fallbackAudioMuted = d.muted === true
        root.fallbackMicMuted = d.micMuted === true
        if (!brightnessWatcherProc.running) {
          root.brightnessPercent = Number(d.br) || 80
        }
        root.batteryPercent = Number(d.batPct) || 100
        root.batteryStatus = String(d.batStat || "OK")
        root.nightlightActive = d.nightlight === true
        root.tailscaleConnected = d.tailscale === true
        root.bluetoothPowered = d.bt === true
        root.screenRecording = d.rec === true

        if (typeof d.activeWsSurface === "number" && d.activeWsSurface > 0)
          root.fallbackWsSurface = d.activeWsSurface
        if (typeof d.activeWsUltrawide === "number" && d.activeWsUltrawide > 0)
          root.fallbackWsUltrawide = d.activeWsUltrawide

        if (d.weatherSummary)
          root.weatherSummary = String(d.weatherSummary)
        if (d.hostname) {
          root.networkHostname = String(d.hostname)
          root.networkHostStatus = String(d.hostname) + " \u2022 " + String(d.unraidHost || "BoeyCorp-Dev-01") + " (" + String(d.unraidStatus || "Offline") + ")"
        }
        if (d.unraidHost)
          root.unraidHostname = String(d.unraidHost)
        if (d.unraidStatus)
          root.unraidStatus = String(d.unraidStatus)
      } catch (e) {}
    }
  }

  Timer {
    interval: 5000
    running: true
    repeat: true
    onTriggered: root.refreshTelemetry()
  }

  Timer {
    interval: 15000
    running: true
    repeat: true
    onTriggered: root.resolvePhysicalSink()
  }

  Component.onCompleted: {
    if (!brightnessWatcherProc.running) brightnessWatcherProc.running = true
    root.resolvePhysicalSink()
    root.refreshTelemetry()
    root.refreshMedia()
    root.refreshCaffeine()
  }
}
