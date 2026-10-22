import QtQuick 6.11
import Quickshell
import Quickshell.Io

// Client for the surfaced socket API: one JSON object per line. The messages
// are documented in daemon/surface-core/src/protocol.rs. The client says hello,
// subscribes to events, and connects again every 2 s while surfaced is down.
Item {
  id: root

  readonly property int apiVersion: 1
  property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000") + "/omarchy-surface.sock"
  property bool active: true
  // Tell surfaced that this client shows the Dial mode menu.
  property bool overlay: false
  // Fetch the config, status, and monitors after `hello`. The overlay needs
  // only the events.
  property bool loadState: true

  readonly property bool connected: socket.connected
  // True after surfaced accepted `hello`. Send no other request before this.
  property bool ready: false
  property string daemonVersion: ""
  // Set when surfaced refuses the API version. The panel must not send requests.
  property string apiError: ""

  property var config: null
  property var status: null
  property var devices: []
  property var monitors: []
  property string lastError: ""
  property var warnings: []
  // The last `dial` event: {connected, haptics_available, mode, modes, error}.
  property var dial: null
  // The last `dial-menu` event: {open, selected, mode, modes: [{id, label, icon}]}.
  property var dialMenu: null
  // Pen tilt: while tiltWanted is true, surfaced sends `tilt` events, and
  // `tilt` holds the last one: {x, y} in degrees or {error}. tiltWatchError
  // is set if surfaced refuses `tilt-watch` (a daemon older than 0.2.2).
  property bool tiltWanted: false
  property var tilt: null
  property string tiltWatchError: ""

  onTiltWantedChanged: _syncTilt()

  function _syncTilt() {
    if (!root.ready) return
    call("tilt-watch", { on: root.tiltWanted }, function(result, error) {
      root.tiltWatchError = error || ""
    })
  }

  property int _nextId: 1
  property var _pending: ({})

  // callback(result, error): error is "" on success.
  function call(method, params, callback) {
    if (!socket.connected) {
      if (callback) callback(null, "surfaced is not running")
      return
    }
    var id = _nextId++
    _pending[id] = callback || null
    socket.write(JSON.stringify({ id: id, method: method, params: params || {} }) + "\n")
    socket.flush()
  }

  function set(path, value, callback) {
    call("set", { path: path, value: value }, function(result, error) {
      root._takeApplied(result, error)
      if (callback) callback(result, error)
    })
  }

  function apply(callback) {
    call("apply", {}, function(result, error) {
      root._takeApplied(result, error)
      root.refreshStatus()
      if (callback) callback(result, error)
    })
  }

  function refreshStatus() {
    call("status", {}, function(result, error) {
      if (error) return
      root.status = result
      root.devices = result.devices || []
      if (result.dial) root.dial = result.dial
    })
  }

  function refreshMonitors() {
    call("monitors", {}, function(result, error) {
      if (!error) root.monitors = result || []
    })
  }

  function refresh() {
    if (!root.ready) {
      socket.connected = true
      return
    }
    refreshStatus()
    refreshMonitors()
  }

  function _takeApplied(result, error) {
    if (error) {
      root.lastError = error
      return
    }
    root.lastError = ""
    if (result && result.config) root.config = result.config
    root.warnings = result && result.applied && result.applied.warnings ? result.applied.warnings : []
  }

  function _handle(line) {
    var msg
    try {
      msg = JSON.parse(line)
    } catch (e) {
      return
    }
    if (msg.event !== undefined) {
      if (msg.event === "config") root.config = msg.data
      else if (msg.event === "devices") root.devices = msg.data || []
      else if (msg.event === "dial") root.dial = msg.data
      else if (msg.event === "dial-menu") root.dialMenu = msg.data
      else if (msg.event === "tilt") root.tilt = msg.data
      return
    }
    if (!(msg.id in _pending)) return
    var callback = _pending[msg.id]
    delete _pending[msg.id]
    if (callback) callback(msg.result === undefined ? null : msg.result, msg.error || "")
  }

  function _onConnected() {
    _pending = ({})
    ready = false
    apiError = ""
    call("hello", { api: apiVersion }, function(result, error) {
      if (error) {
        root.apiError = error
        return
      }
      root.daemonVersion = result.version || ""
      root.ready = true
      root.lastError = ""
      root.call("subscribe", { overlay: root.overlay }, null)
      // A new connection starts without the tilt watch: ask again.
      if (root.tiltWanted) root._syncTilt()
      if (!root.loadState) return
      root.call("get", { path: "" }, function(r, e) { if (!e) root.config = r })
      root.refreshStatus()
      root.refreshMonitors()
    })
  }

  function _onDisconnected() {
    var waiting = _pending
    _pending = ({})
    ready = false
    dialMenu = null
    // surfaced is gone: its device and Dial state is no longer true.
    status = null
    devices = []
    dial = null
    for (var id in waiting)
      if (waiting[id]) waiting[id](null, "surfaced closed the connection")
  }

  Socket {
    id: socket
    path: root.socketPath
    parser: SplitParser {
      onRead: function(data) { root._handle(data) }
    }
    onConnectionStateChanged: connected ? root._onConnected() : root._onDisconnected()
  }

  Timer {
    interval: 2000
    repeat: true
    triggeredOnStart: true
    running: root.active && !socket.connected
    onTriggered: socket.connected = true
  }
}
