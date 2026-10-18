//! File locations. All of them follow the XDG variables, so tests can point
//! `XDG_CONFIG_HOME` and `XDG_RUNTIME_DIR` at a temporary directory.

use std::env;
use std::path::PathBuf;

pub fn config_home() -> PathBuf {
    env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".config"))
}

pub fn config_file() -> PathBuf {
    config_home().join("omarchy-surface").join("config.toml")
}

pub fn hypr_dir() -> PathBuf {
    config_home().join("hypr")
}

pub fn surface_lua() -> PathBuf {
    hypr_dir().join("surface.lua")
}

pub fn hyprland_lua() -> PathBuf {
    hypr_dir().join("hyprland.lua")
}

pub fn runtime_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", uid())))
}

pub fn socket() -> PathBuf {
    runtime_dir().join("omarchy-surface.sock")
}

/// The udev rule can be installed by the package or by hand.
pub const UDEV_RULE_LOCATIONS: [&str; 2] = [
    "/usr/lib/udev/rules.d/70-surface-dial.rules",
    "/etc/udev/rules.d/70-surface-dial.rules",
];

fn home() -> PathBuf {
    env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/"))
}

fn uid() -> u32 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            s.lines()
                .find(|l| l.starts_with("Uid:"))
                .and_then(|l| l.split_whitespace().nth(1).and_then(|v| v.parse().ok()))
        })
        .unwrap_or(0)
}
