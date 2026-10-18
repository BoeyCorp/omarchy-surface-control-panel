//! The daemon state: the config, and the steps that save it and apply it.

use anyhow::{Context, Result};
use serde_json::{Value, json};
use std::fs;
use std::io::ErrorKind;
use surface_core::config::Config;
use surface_core::protocol::{API_VERSION, Applied};
use surface_core::{VERSION, devices, fsutil, hook, luagen, paths};

use crate::hypr;

pub struct State {
    pub config: Config,
}

impl State {
    pub fn load() -> Result<Self> {
        Ok(Self {
            config: read_config()?,
        })
    }

    /// Change one setting, save the file, and apply it.
    pub fn set(&mut self, path: &str, value: Value) -> Result<Applied> {
        let config = self.config.with_path(path, value)?;
        fsutil::write_atomic(&paths::config_file(), &config.to_toml()?)
            .with_context(|| format!("write {}", paths::config_file().display()))?;
        self.config = config;
        apply(&self.config, false)
    }

    /// Read the file again (it can have hand edits), add the hook, and apply.
    pub fn apply(&mut self) -> Result<Applied> {
        self.config = read_config()?;
        apply(&self.config, true)
    }

    /// The startup step: regenerate `surface.lua`, but do not touch
    /// `hyprland.lua`. Reload Hyprland only if the file changed.
    pub fn sync(&self) -> Result<Applied> {
        apply(&self.config, false)
    }

    pub fn status(&self) -> Value {
        let hook_installed = fs::read_to_string(paths::hyprland_lua())
            .map(|c| hook::has_hook(&c))
            .unwrap_or(false);
        json!({
            "version": VERSION,
            "api": API_VERSION,
            "config_path": paths::config_file(),
            "surface_lua": paths::surface_lua(),
            "hook_installed": hook_installed,
            "hyprland": hypr::request("version").is_ok(),
            "devices": devices::scan(),
        })
    }
}

fn read_config() -> Result<Config> {
    let path = paths::config_file();
    match fs::read_to_string(&path) {
        Ok(text) => Config::from_toml(&text).with_context(|| format!("read {}", path.display())),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(Config::default()),
        Err(e) => Err(e).with_context(|| format!("read {}", path.display())),
    }
}

fn apply(config: &Config, add_hook: bool) -> Result<Applied> {
    let mut applied = Applied::default();
    let lua_path = paths::surface_lua();
    applied.written = fsutil::write_if_changed(&lua_path, &luagen::generate(config))
        .with_context(|| format!("write {}", lua_path.display()))?;

    let hypr_path = paths::hyprland_lua();
    match fs::read_to_string(&hypr_path) {
        Ok(content) => match hook::add_hook(&content) {
            Some(new_content) if add_hook => {
                let backup = fsutil::backup(&hypr_path)
                    .with_context(|| format!("back up {}", hypr_path.display()))?;
                fsutil::write_atomic(&hypr_path, &new_content)
                    .with_context(|| format!("write {}", hypr_path.display()))?;
                applied.backup = Some(backup.display().to_string());
                applied.hook_added = true;
            }
            Some(_) => applied.warnings.push(format!(
                "{} does not load surface.lua; run `omarchy-surface apply` to add the hook",
                hypr_path.display()
            )),
            None => {}
        },
        Err(e) => applied
            .warnings
            .push(format!("cannot read {}: {e}", hypr_path.display())),
    }

    if applied.written || applied.hook_added {
        match hypr::reload() {
            Ok(()) => {
                applied.reloaded = true;
                if let Ok(errors) = hypr::config_errors() {
                    applied
                        .warnings
                        .extend(errors.into_iter().map(|e| format!("Hyprland: {e}")));
                }
            }
            Err(e) => applied.warnings.push(format!("{e:#}")),
        }
    }
    Ok(applied)
}
