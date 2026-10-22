//! The socket protocol between `surfaced` and its clients (the shell plugin and
//! the CLI). One JSON object per line, in both directions.
//!
//! Client → daemon: `{"id": 1, "method": "hello", "params": {"api": 1}}`
//! Daemon → client: `{"id": 1, "result": {...}}` or `{"id": 1, "error": "..."}`
//! Daemon → client, after `subscribe`: `{"event": "config", "data": {...}}`
//!
//! The first request must be `hello`. If the API versions differ, the daemon
//! answers with an error and the client must not send other requests.
//!
//! Methods:
//! - `hello {api}` → `{api, version}`
//! - `status` → `{version, api, config_path, surface_lua, hook_installed, hyprland, devices, dial}`
//! - `get {path?}` → the value at `path`, or the full config
//! - `set {path, value}` → `{config, applied}`; saves, regenerates, reloads
//! - `apply` → `{config, applied}`; reads the file again, adds the hook, reloads
//! - `monitors` → `[{name, description, width, height}]`
//! - `dial` → `{connected, haptics_available, mode, modes, app_mode, window_class, error}`
//! - `dial-mode {mode}` → the `dial` result after the change
//! - `touch` → `{settings: {touchscreen, disable_on_palm, disable_on_stylus},
//!   file, file_exists, iptsd_installed, iptsd_running, helper, helper_installed}`.
//!   Clients change the settings with `pkexec surface-iptsd-helper`, because
//!   polkit needs a caller in the login session.
//! - `test-haptic` → `{}`; one haptic pulse, or an error if the Dial is away
//! - `dial-input {rotate} | {button}` → `{}`; a fake Dial event, for tests
//!   without hardware
//! - `subscribe {overlay?}` → `{}`; then `config`, `devices`, `dial`, and
//!   `dial-menu` events. `overlay: true` says that the client shows the Dial
//!   mode menu. While no such client is connected, press and hold goes to the
//!   next mode.
//!
//! - `tilt-watch {on}` → `{}`; `on: true` sends `tilt` events to this client:
//!   `{x, y}` (the pen tilt in degrees, 0 = upright, at most 60 each second)
//!   or `{error: "no-device" | "no-access"}`. `on: false` stops them. The
//!   daemon reads the stylus only while a client watches.
//!
//! The `dial-menu` event: `{open, selected, mode, modes: [{id, label, icon}],
//! pointer: {monitor, x, y} | null}`. `pointer` is in logical pixels relative to
//! the monitor, taken when the menu opened.

use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const API_VERSION: u32 = 1;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Request {
    pub id: u64,
    pub method: String,
    #[serde(default)]
    pub params: Value,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Response {
    pub id: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl Response {
    pub fn ok(id: u64, result: Value) -> Self {
        Self {
            id,
            result: Some(result),
            error: None,
        }
    }

    pub fn err(id: u64, error: impl Into<String>) -> Self {
        Self {
            id,
            result: None,
            error: Some(error.into()),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Event {
    pub event: String,
    pub data: Value,
}

/// The result of `set` and `apply`.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Applied {
    /// `surface.lua` changed on disk.
    pub written: bool,
    /// The hook line was added to `hyprland.lua` (only `apply` adds it).
    pub hook_added: bool,
    /// Backup of `hyprland.lua`, made before the hook was added.
    pub backup: Option<String>,
    /// Hyprland reloaded its config.
    pub reloaded: bool,
    /// Problems that did not stop the change, for example "Hyprland not running".
    pub warnings: Vec<String>,
}
