import QtQuick 6.11
import Quickshell
import Quickshell.Io

// Client for the surfaced socket API: one JSON object per line. The messages
// are documented in daemon/surface-core/src/protocol.rs. The client says hello,
// subscribes to events, and connects again every 2 s while surfaced is down.
Item {
  id: root

  readonly property int apiVersion: 1
  readonly property string _runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ""
  property string socketPath: _runtimeDir ? (_runtimeDir + "/omarchy-surface.sock") : ""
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
  readonly property var _backoffSchedule: [2000, 4000, 8000, 16000, 30000]
  property int _backoffIndex: 0

  // callback(result, error): error is "" on success.
  function call(method, params, callback) {
    if (root.socketPath === "") {
      if (callback) callback(null, root.lastError || "XDG_RUNTIME_DIR is not set")
      return
    }
    if (!socket.connected) {
      if (callback) callback(null, "surfaced is not running")
      return
    }
    if (method !== "hello" && (!root.ready || root.apiError !== "")) {
      if (callback) callback(null, root.apiError || "surfaced is not ready")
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
    root._backoffIndex = 0
    if (!root.ready) {
      if (root.socketPath === "") {
        root.lastError = "XDG_RUNTIME_DIR is not set"
        return
      }
      reconnectTimer.stop()
      socket.connected = true
      if (!socket.connected && root.active) reconnectTimer.restart()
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
    root._backoffIndex = 0
    reconnectTimer.stop()
    _pending = ({})
    ready = false
    apiError = ""
    call("hello", { api: apiVersion }, function(result, error) {
      if (error) {
        root.apiError = error
        return
      }
      root.daemonVersion = (result && result.version) ? String(result.version) : ""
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
    // surfaced is gone: its device, Dial, and tilt state is no longer true.
    status = null
    devices = []
    dial = null
    tilt = null
    tiltWatchError = ""
    for (var id in waiting)
      if (waiting[id]) waiting[id](null, "surfaced closed the connection")
    if (root.active && root.socketPath !== "") reconnectTimer.restart()
  }

  onActiveChanged: {
    if (active) {
      root._backoffIndex = 0
      if (!socket.connected && root.socketPath !== "") {
        reconnectTimer.stop()
        socket.connected = true
        if (!socket.connected) reconnectTimer.restart()
      }
    } else {
      reconnectTimer.stop()
    }
  }

  Component.onCompleted: {
    if (root.socketPath === "") {
      root.lastError = "XDG_RUNTIME_DIR is not set"
    } else if (root.active) {
      socket.connected = true
      if (!socket.connected) reconnectTimer.restart()
    }
  }

  Socket {
    id: socket
    path: root.socketPath
    parser: SplitParser {
      onRead: function(data) { root._handle(data) }
    }
    onConnectionStateChanged: connected ? root._onConnected() : root._onDisconnected()
    onError: {
      if (root.active && !socket.connected && root.socketPath !== "") reconnectTimer.restart()
    }
  }

  Timer {
    id: reconnectTimer
    interval: root._backoffSchedule[Math.min(root._backoffIndex, root._backoffSchedule.length - 1)]
    repeat: false
    onTriggered: {
      if (!root.active || socket.connected || root.socketPath === "") return
      if (root._backoffIndex < root._backoffSchedule.length - 1) root._backoffIndex++
      socket.connected = true
      if (!socket.connected) reconnectTimer.restart()
    }
  }
}
