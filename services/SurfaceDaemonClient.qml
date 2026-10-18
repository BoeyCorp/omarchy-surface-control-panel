import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth

Item {
  id: root

  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ("/run/user/" + Quickshell.env("UID"))
  readonly property string socketPath: runtimeDir + "/surfaced.sock"

  property bool daemonConnected: false
  property bool penConnected: false
  property int penBattery: -1
  property bool dialConnected: false
  property int dialBattery: -1
  property string dialActiveMode: "Volume / Scroll"
  property string touchMode: "Multitouch + Stylus"

  readonly property var btDevices: Bluetooth.devices ? Bluetooth.devices.values : []

  function refreshSurfaceStatus() {
    // 1. Read BlueZ Bluetooth devices
    var list = root.btDevices || []
    var btPen = false
    var btDial = false
    var btPenBat = -1
    var btDialBat = -1

    for (var i = 0; i < list.length; i++) {
      var dev = list[i]
      if (!dev) continue
      var name = String(dev.name || dev.alias || "").toLowerCase()
      var pct = typeof dev.battery === "number" && dev.battery >= 0
        ? (dev.battery <= 1 ? Math.round(dev.battery * 100) : Math.round(dev.battery))
        : -1
      if (name.indexOf("pen") !== -1) {
        if (dev.connected === true) btPen = true
        if (pct >= 0) btPenBat = pct
      } else if (name.indexOf("dial") !== -1) {
        if (dev.connected === true) btDial = true
        if (pct >= 0) btDialBat = pct
      }
    }

    // Apply baseline BlueZ state
    if (!root.daemonConnected) {
      root.penConnected = btPen
      root.dialConnected = btDial
      if (btPenBat >= 0) root.penBattery = btPenBat
      if (btDialBat >= 0) root.dialBattery = btDialBat
    }

    // 2. Poll surfaced UNIX socket if process is idle
    if (!daemonProc.running) {
      daemonProc.running = true
    }
  }

  function cycleTouchMode() {
    if (root.touchMode === "Multitouch + Stylus") {
      root.touchMode = "Stylus Only (Palm Reject)"
      Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-toggle-touchscreen", "on"])
    } else if (root.touchMode === "Stylus Only (Palm Reject)") {
      root.touchMode = "Touch Disabled"
      Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-toggle-touchscreen", "off"])
    } else {
      root.touchMode = "Multitouch + Stylus"
      Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-toggle-touchscreen", "on"])
    }
  }

  function openSurfaceAccessoryPopup() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "boeycorp.surface", "{}"])
  }

  Process {
    id: daemonProc
    property string outBuf: ""
    command: [
      "python3",
      "-c",
      "import socket, json, os\n" +
      "rt = os.environ.get('XDG_RUNTIME_DIR') or f'/run/user/{os.getuid()}'\n" +
      "socks = [os.path.join(rt, 'surfaced.sock'), os.path.join(rt, 'omarchy-surface.sock')]\n" +
      "sp = next((p for p in socks if os.path.exists(p)), None)\n" +
      "out = {'daemonConnected': False, 'dialConnected': False, 'dialBattery': -1, 'dialActiveMode': '', 'penConnected': False, 'penBattery': -1}\n" +
      "if sp:\n" +
      "  try:\n" +
      "    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)\n" +
      "    s.settimeout(0.5)\n" +
      "    s.connect(sp)\n" +
      "    s.sendall(b'{\"cmd\":\"status\"}\\n{\"id\":1,\"method\":\"hello\",\"params\":{\"api\":1}}\\n{\"id\":2,\"method\":\"status\",\"params\":{}}\\n')\n" +
      "    buf = b''\n" +
      "    while True:\n" +
      "      try:\n" +
      "        c = s.recv(4096)\n" +
      "        if not c: break\n" +
      "        buf += c\n" +
      "        if b'\"devices\"' in buf or b'\"dial\"' in buf: break\n" +
      "      except Exception: break\n" +
      "    s.close()\n" +
      "    for line in buf.decode(errors='ignore').strip().split('\\n'):\n" +
      "      try:\n" +
      "        obj = json.loads(line)\n" +
      "        res = obj.get('result', obj)\n" +
      "        if isinstance(res, dict) and ('devices' in res or 'dial' in res):\n" +
      "          out['daemonConnected'] = True\n" +
      "          d_info = res.get('dial', {})\n" +
      "          if d_info:\n" +
      "            out['dialConnected'] = bool(d_info.get('connected', False))\n" +
      "            out['dialActiveMode'] = str(d_info.get('mode', ''))\n" +
      "          for dev in res.get('devices', []):\n" +
      "            k = (dev.get('kind') or '').lower()\n" +
      "            n = (dev.get('name') or '').lower()\n" +
      "            if 'dial' in k or 'dial' in n: out['dialConnected'] = True\n" +
      "            if 'pen' in k or 'pen' in n: out['penConnected'] = True\n" +
      "      except Exception: pass\n" +
      "  except Exception: pass\n" +
      "print(json.dumps(out))\n"
    ]

    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        daemonProc.outBuf += chunk
      }
    }

    onStarted: {
      daemonProc.outBuf = ""
    }

    onExited: function(code) {
      var text = daemonProc.outBuf.trim()
      daemonProc.outBuf = ""
      if (code !== 0 || !text) return

      try {
        var d = JSON.parse(text)
        var list = root.btDevices || []
        var btPen = false
        var btDial = false
        var btPenBat = -1
        var btDialBat = -1

        for (var i = 0; i < list.length; i++) {
          var dev = list[i]
          if (!dev) continue
          var name = String(dev.name || dev.alias || "").toLowerCase()
          var pct = typeof dev.battery === "number" && dev.battery >= 0
            ? (dev.battery <= 1 ? Math.round(dev.battery * 100) : Math.round(dev.battery))
            : -1
          if (name.indexOf("pen") !== -1) {
            if (dev.connected === true) btPen = true
            if (pct >= 0) btPenBat = pct
          } else if (name.indexOf("dial") !== -1) {
            if (dev.connected === true) btDial = true
            if (pct >= 0) btDialBat = pct
          }
        }

        if (d.daemonConnected === true) {
          root.daemonConnected = true
          root.penConnected = (d.penConnected === true) || btPen
          root.dialConnected = (d.dialConnected === true) || btDial
          if (typeof d.penBattery === "number" && d.penBattery >= 0) {
            root.penBattery = d.penBattery
          } else if (btPenBat >= 0) {
            root.penBattery = btPenBat
          }
          if (typeof d.dialBattery === "number" && d.dialBattery >= 0) {
            root.dialBattery = d.dialBattery
          } else if (btDialBat >= 0) {
            root.dialBattery = btDialBat
          }
          if (d.dialActiveMode) {
            root.dialActiveMode = String(d.dialActiveMode)
          }
        } else {
          // Graceful fallback to BlueZ
          root.daemonConnected = false
          root.penConnected = btPen
          root.dialConnected = btDial
          if (btPenBat >= 0) root.penBattery = btPenBat
          if (btDialBat >= 0) root.dialBattery = btDialBat
        }
      } catch (e) {}
    }
  }

  Timer {
    interval: 10000
    running: true
    repeat: true
    onTriggered: root.refreshSurfaceStatus()
  }

  Component.onCompleted: root.refreshSurfaceStatus()
}
