import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth

// Surface Pen and Dial state: BlueZ (native) for connection and battery, and
// the omarchy-surface daemon socket for the Dial mode. The socket is read
// directly, without a helper process, and only while the panel is open.
Item {
  id: root

  property bool active: true

  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ("/run/user/" + Quickshell.env("UID"))
  readonly property string socketPath: runtimeDir + "/omarchy-surface.sock"

  property bool daemonConnected: false
  property bool daemonDialConnected: false
  property string dialActiveMode: ""

  readonly property var btDevices: Bluetooth.devices ? Bluetooth.devices.values : []

  // BlueZ reports battery 0 for a device that is not connected, so read the
  // battery only from a connected device, and only when it is above 0.
  function btState(keyword) {
    var out = { connected: false, battery: -1 }
    for (var i = 0; i < root.btDevices.length; i++) {
      var dev = root.btDevices[i]
      if (!dev) continue
      var name = String(dev.name || dev.alias || "").toLowerCase()
      if (name.indexOf(keyword) === -1 || dev.connected !== true) continue
      out.connected = true
      var b = Number(dev.battery)
      if (dev.batteryAvailable !== false && b > 0) out.battery = Math.round(b <= 1 ? b * 100 : b)
    }
    return out
  }

  readonly property var penBt: btState("pen")
  readonly property var dialBt: btState("dial")

  readonly property bool penConnected: penBt.connected
  readonly property int penBattery: penBt.battery
  readonly property bool dialConnected: dialBt.connected || daemonDialConnected
  readonly property int dialBattery: dialBt.battery

  function openSurfaceAccessoryPopup() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "boeycorp.surface", "{}"])
  }

  function refreshSurfaceStatus() {
    if (daemonSocket.connected) return
    daemonTimeout.restart()
    daemonSocket.connected = true
  }

  function finishDaemon(result) {
    daemonTimeout.stop()
    if (daemonSocket.connected) daemonSocket.connected = false
    if (!result) {
      root.daemonConnected = false
      root.daemonDialConnected = false
      return
    }
    root.daemonConnected = true
    var dial = result.dial || {}
    var devices = Array.isArray(result.devices) ? result.devices : []
    var hasDial = dial.connected === true
    for (var i = 0; i < devices.length; i++) {
      if (String(devices[i].kind || "").toLowerCase() === "dial") hasDial = true
    }
    root.daemonDialConnected = hasDial
    root.dialActiveMode = String(dial.mode || "")
  }

  Socket {
    id: daemonSocket
    path: root.socketPath
    onConnectedChanged: {
      if (connected) {
        // The daemon answers status only after hello.
        write('{"id":1,"method":"hello","params":{"api":1}}\n{"id":2,"method":"status","params":{}}\n')
        flush()
      }
    }
    onError: root.finishDaemon(null)
    parser: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        try {
          var obj = JSON.parse(line)
          if (obj.id === 2) root.finishDaemon(obj.result || null)
          else if (obj.error) root.finishDaemon(null)
        } catch (e) {}
      }
    }
  }

  Timer {
    id: daemonTimeout
    interval: 800
    onTriggered: root.finishDaemon(null)
  }

  Timer {
    interval: 10000
    running: root.active
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refreshSurfaceStatus()
  }
}
