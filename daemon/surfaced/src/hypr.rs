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
