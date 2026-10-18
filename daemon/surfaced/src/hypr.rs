//! A small client for the Hyprland command socket (`.socket.sock`).
//!
//! The daemon does not trust `HYPRLAND_INSTANCE_SIGNATURE` from the systemd
//! environment: it goes stale when Hyprland restarts. It tries that instance
//! first, then every other instance in `$XDG_RUNTIME_DIR/hypr`.

use anyhow::{Context, Result, anyhow};
use serde::Serialize;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;
use surface_core::paths;

const TIMEOUT: Duration = Duration::from_secs(5);

fn candidate_sockets() -> Vec<PathBuf> {
    let base = paths::runtime_dir().join("hypr");
    let mut sockets = Vec::new();
    if let Some(sig) = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE") {
        sockets.push(base.join(sig).join(".socket.sock"));
    }
    if let Ok(entries) = std::fs::read_dir(&base) {
        let mut others: Vec<_> = entries
            .filter_map(Result::ok)
            .map(|e| e.path().join(".socket.sock"))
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
    let mut last_error = anyhow!(
        "Hyprland is not running (no socket in {})",
        paths::runtime_dir().join("hypr").display()
    );
    for socket in candidate_sockets() {
        match request_at(&socket, command) {
            Ok(answer) => return Ok(answer),
            Err(e) => last_error = e,
        }
    }
    Err(last_error)
}

fn request_at(socket: &PathBuf, command: &str) -> Result<String> {
    let mut stream =
        UnixStream::connect(socket).with_context(|| format!("connect {}", socket.display()))?;
    stream.set_read_timeout(Some(TIMEOUT))?;
    stream.set_write_timeout(Some(TIMEOUT))?;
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

/// The pointer, in logical pixels relative to the monitor that holds it.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Pointer {
    pub monitor: String,
    pub x: f64,
    pub y: f64,
}

pub fn pointer() -> Result<Pointer> {
    let cursor: serde_json::Value =
        serde_json::from_str(&request("j/cursorpos")?).context("parse cursor position")?;
    let monitors: Vec<serde_json::Value> =
        serde_json::from_str(&request("j/monitors")?).context("parse monitor list")?;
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
