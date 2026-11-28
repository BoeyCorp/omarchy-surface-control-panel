//! A small client for the Hyprland command socket (`.socket.sock`).
//!
//! The daemon does not trust `HYPRLAND_INSTANCE_SIGNATURE` from the systemd
//! environment: it goes stale when Hyprland restarts. It tries that instance
//! first, then every other instance in `$XDG_RUNTIME_DIR/hypr`.

use anyhow::{Context, Result, anyhow};
use serde::Serialize;
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;
use surface_core::paths;

const TIMEOUT: Duration = Duration::from_secs(5);
const POINTER_TIMEOUT: Duration = Duration::from_millis(250);

fn candidate_sockets() -> Vec<PathBuf> {
    candidates(".socket.sock")
}

/// `name` in each Hyprland instance directory: the env instance first, then
/// the newest other instance.
fn candidates(name: &str) -> Vec<PathBuf> {
    let base = paths::runtime_dir().join("hypr");
    let mut sockets = Vec::new();
    if let Some(sig) = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").filter(|s| !s.is_empty()) {
        sockets.push(base.join(sig).join(name));
    }
    if let Ok(entries) = std::fs::read_dir(&base) {
        let mut others: Vec<_> = entries
            .filter_map(Result::ok)
            .map(|e| e.path().join(name))
            .filter(|p| p.exists() && !sockets.contains(p))
            .collect();
        // Newest instance first.
        others.sort_by_key(|p| std::cmp::Reverse(p.metadata().and_then(|m| m.modified()).ok()));
        sockets.extend(others);
    }
    sockets
}

/// Send one command and return the full answer.
pub fn request(command: &str) -> Result<String> {
    request_with_timeout(command, TIMEOUT)
}

/// Send one command with an explicit socket timeout.
pub fn request_with_timeout(command: &str, timeout: Duration) -> Result<String> {
    let mut last_error = anyhow!(
        "Hyprland is not running (no socket in {})",
        paths::runtime_dir().join("hypr").display()
    );
    for socket in candidate_sockets() {
        match request_at(&socket, command, timeout) {
            Ok(answer) => return Ok(answer),
            Err(e) => last_error = e,
        }
    }
    Err(last_error)
}

fn request_at(socket: &Path, command: &str, timeout: Duration) -> Result<String> {
    let mut stream =
        UnixStream::connect(socket).with_context(|| format!("connect {}", socket.display()))?;
    stream.set_read_timeout(Some(timeout))?;
    stream.set_write_timeout(Some(timeout))?;
    stream.write_all(command.as_bytes())?;
    let mut answer = String::new();
    stream.read_to_string(&mut answer)?;
    Ok(answer)
}

pub fn reload() -> Result<()> {
    let answer = request("reload")?;
    if answer.trim() == "ok" {
        Ok(())
    } else {
        Err(anyhow!("Hyprland reload: {}", answer.trim()))
    }
}

/// Config errors that Hyprland reports after a reload.
pub fn config_errors() -> Result<Vec<String>> {
    let answer = request("j/configerrors")?;
    let errors: Vec<String> = serde_json::from_str(&answer).unwrap_or_default();
    Ok(errors
        .into_iter()
        .filter(|e| !e.trim().is_empty())
        .collect())
}

#[derive(Debug, Serialize)]
pub struct Monitor {
    pub name: String,
    pub description: String,
    pub width: i64,
    pub height: i64,
}

pub fn monitors() -> Result<Vec<Monitor>> {
    let answer = request("j/monitors all")?;
    let list: Vec<serde_json::Value> =
        serde_json::from_str(&answer).context("parse monitor list")?;
    Ok(list
        .iter()
        .map(|m| Monitor {
            name: m["name"].as_str().unwrap_or_default().to_string(),
            description: m["description"].as_str().unwrap_or_default().to_string(),
            width: m["width"].as_i64().unwrap_or_default(),
            height: m["height"].as_i64().unwrap_or_default(),
        })
        .collect())
}

/// The class of the focused window on a specific Hyprland command socket,
/// or "" if no window has focus.
fn active_class_at(socket: &Path) -> Result<String> {
    let window: serde_json::Value =
        serde_json::from_str(&request_at(socket, "j/activewindow", TIMEOUT)?)
            .context("parse active window")?;
    Ok(window["class"].as_str().unwrap_or_default().to_string())
}

/// The class in an `activewindow>>CLASS,TITLE` event line.
fn focus_event_class(line: &str) -> Option<&str> {
    let data = line.strip_prefix("activewindow>>")?;
    Some(data.split_once(',').map_or(data, |(class, _)| class))
}

/// Watch the focused window on the Hyprland event socket, and call
/// `on_focus` with its class: once at each connection, then on each change.
/// Emits `""` when the event socket disconnects. If Hyprland is not running
/// or restarts, try again every 2 s.
pub fn spawn_focus_watch(on_focus: impl Fn(String) + Send + 'static) {
    std::thread::Builder::new()
        .name("hypr-focus".into())
        .spawn(move || {
            loop {
                for socket in candidates(".socket2.sock") {
                    if let Ok(stream) = UnixStream::connect(&socket) {
                        let cmd_socket = socket.with_file_name(".socket.sock");
                        if let Ok(class) = active_class_at(&cmd_socket) {
                            on_focus(class);
                        }
                        let mut reader = BufReader::new(stream);
                        let mut buf = Vec::new();
                        loop {
                            buf.clear();
                            match reader.read_until(b'\n', &mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(_) => {
                                    let line = String::from_utf8_lossy(&buf);
                                    let line = line.trim_end_matches(['\r', '\n']);
                                    if let Some(class) = focus_event_class(line) {
                                        on_focus(class.to_string());
                                    }
                                }
                            }
                        }
                        on_focus(String::new());
                        break;
                    }
                }
                std::thread::sleep(Duration::from_secs(2));
            }
        })
        .expect("spawn Hyprland focus thread");
}

/// The pointer, in logical pixels relative to the monitor that holds it.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Pointer {
    pub monitor: String,
    pub x: f64,
    pub y: f64,
}

pub fn pointer() -> Result<Pointer> {
    let cursor: serde_json::Value =
        serde_json::from_str(&request_with_timeout("j/cursorpos", POINTER_TIMEOUT)?)
            .context("parse cursor position")?;
    let monitors: Vec<serde_json::Value> =
        serde_json::from_str(&request_with_timeout("j/monitors", POINTER_TIMEOUT)?)
            .context("parse monitor list")?;
    let (x, y) = (
        cursor["x"].as_f64().unwrap_or_default(),
        cursor["y"].as_f64().unwrap_or_default(),
    );
    locate(x, y, &monitors).ok_or_else(|| anyhow!("the pointer is on no monitor"))
}

/// Find the monitor that holds the global point `(x, y)`. Monitor positions
/// are logical; sizes are physical, so divide them by the scale, and swap
/// them for a 90° or 270° transform.
fn locate(x: f64, y: f64, monitors: &[serde_json::Value]) -> Option<Pointer> {
    monitors.iter().find_map(|m| {
        let scale = m["scale"].as_f64().filter(|s| *s > 0.0).unwrap_or(1.0);
        let (mut w, mut h) = (m["width"].as_f64()? / scale, m["height"].as_f64()? / scale);
        if m["transform"].as_i64().unwrap_or(0) % 2 == 1 {
            std::mem::swap(&mut w, &mut h);
        }
        let (left, top) = (m["x"].as_f64()?, m["y"].as_f64()?);
        let inside = x >= left && x < left + w && y >= top && y < top + h;
        inside.then(|| Pointer {
            monitor: m["name"].as_str().unwrap_or_default().to_string(),
            x: x - left,
            y: y - top,
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn focus_events_give_the_class() {
        assert_eq!(
            focus_event_class("activewindow>>firefox,Mozilla, Firefox"),
            Some("firefox")
        );
        assert_eq!(focus_event_class("activewindow>>,"), Some(""));
        assert_eq!(focus_event_class("activewindowv2>>0x55"), None);
        assert_eq!(focus_event_class("workspace>>2"), None);
    }

    #[test]
    fn locate_uses_logical_sizes() {
        let monitors = vec![
            json!({"name": "eDP-1", "x": 3440, "y": 440, "width": 2400, "height": 1600, "scale": 1.6, "transform": 0}),
            json!({"name": "DP-1", "x": 0, "y": 0, "width": 3440, "height": 1440, "scale": 1, "transform": 0}),
        ];
        let p = locate(2754.0, 508.0, &monitors).unwrap();
        assert_eq!((p.monitor.as_str(), p.x, p.y), ("DP-1", 2754.0, 508.0));
        let p = locate(3440.0 + 1499.0, 440.0 + 999.0, &monitors).unwrap();
        assert_eq!((p.monitor.as_str(), p.x, p.y), ("eDP-1", 1499.0, 999.0));
        // eDP-1 is 1500 logical pixels wide, so x = 1500 is past its edge.
        assert!(locate(3440.0 + 1500.0, 500.0, &monitors).is_none());
    }

    #[test]
    fn locate_swaps_sizes_for_a_rotated_monitor() {
        let monitors = vec![
            json!({"name": "eDP-1", "x": 0, "y": 0, "width": 2400, "height": 1600, "scale": 1, "transform": 1}),
        ];
        assert!(locate(1500.0, 2000.0, &monitors).is_some());
        assert!(locate(2000.0, 100.0, &monitors).is_none());
    }
}
