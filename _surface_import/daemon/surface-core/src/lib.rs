//! Shared code for `surfaced` and the `omarchy-surface` CLI: the config model,
//! the socket protocol, the generated Hyprland Lua file, and file paths.

pub mod config;
pub mod devices;
pub mod fsutil;
pub mod hook;
pub mod luagen;
pub mod paths;
pub mod protocol;
pub mod touch;

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
