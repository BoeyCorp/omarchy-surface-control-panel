//! The user config, stored as `~/.config/omarchy-surface/config.toml`.
//!
//! The daemon is the only writer. Clients change values with dotted paths
//! (`pen.output`, `pen.top_button.click.action`), so the panel, the CLI, and a
//! hand-edited file all go through the same validation.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use thiserror::Error;

pub const CONFIG_VERSION: u32 = 1;

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error("unknown setting `{0}`")]
    UnknownPath(String),
    #[error("`{path}` is a group of settings; set one of: {keys}")]
    NotALeaf { path: String, keys: String },
    #[error("invalid value for `{path}`: {reason}")]
    InvalidValue { path: String, reason: String },
    #[error("{0}")]
    Invalid(String),
    #[error(
        "config file is version {found}, but this build reads version {CONFIG_VERSION}; update omarchy-surface"
    )]
    TooNew { found: u32 },
    #[error("cannot parse config file: {0}")]
    Parse(#[from] toml::de::Error),
    #[error("cannot write config file: {0}")]
    Serialize(#[from] toml::ser::Error),
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    pub version: u32,
    pub pen: Pen,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            version: CONFIG_VERSION,
            pen: Pen::default(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Pen {
    /// Monitor name, for example `eDP-1`. Empty maps the pen to all monitors.
    pub output: String,
    /// Hyprland output transform, 0-7. 0-3 are 0°, 90°, 180°, 270°.
    pub transform: u8,
    pub left_handed: bool,
    /// Active area of the digitizer in mm. `[0, 0]` uses the full area.
    pub active_area_size: [f64; 2],
    pub active_area_position: [f64; 2],
    pub top_button: TopButton,
}

impl Default for Pen {
    fn default() -> Self {
        Self {
            output: String::new(),
            transform: 0,
            left_handed: false,
            active_area_size: [0.0, 0.0],
            active_area_position: [0.0, 0.0],
            top_button: TopButton::default(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct TopButton {
    pub click: ButtonAction,
    pub double_click: ButtonAction,
    pub hold: ButtonAction,
}

impl Default for TopButton {
    fn default() -> Self {
        Self {
            click: ButtonAction::new(ActionKind::Screenshot),
            double_click: ButtonAction::new(ActionKind::None),
            hold: ButtonAction::new(ActionKind::None),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ButtonAction {
    pub action: ActionKind,
    /// Shell command. Used only when `action` is `command`.
    pub command: String,
}

impl Default for ButtonAction {
    fn default() -> Self {
        Self::new(ActionKind::None)
    }
}

impl ButtonAction {
    pub fn new(action: ActionKind) -> Self {
        Self {
            action,
            command: String::new(),
        }
    }

    /// The shell command that the Hyprland bind runs, or `None` for no bind.
    pub fn shell_command(&self) -> Option<&str> {
        match self.action {
            ActionKind::None => None,
            ActionKind::Screenshot => Some("omarchy-capture-screenshot"),
            ActionKind::RegionScreenshot => Some("omarchy-capture-screenshot region"),
            ActionKind::OmarchyMenu => Some("omarchy-menu toggle"),
            ActionKind::MediaPlayPause => Some("omarchy-shell media playPause"),
            ActionKind::Command => Some(self.command.as_str()),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum ActionKind {
    None,
    Screenshot,
    RegionScreenshot,
    OmarchyMenu,
    MediaPlayPause,
    Command,
}

impl ActionKind {
    pub const ALL: [ActionKind; 6] = [
        ActionKind::None,
        ActionKind::Screenshot,
        ActionKind::RegionScreenshot,
        ActionKind::OmarchyMenu,
        ActionKind::MediaPlayPause,
        ActionKind::Command,
    ];
}

impl Config {
    pub fn from_toml(text: &str) -> Result<Self, ConfigError> {
        // Read the version first, so a newer file gives a clear error and not
        // a confusing field error.
        #[derive(Deserialize)]
        struct VersionOnly {
            #[serde(default = "default_version")]
            version: u32,
        }
        fn default_version() -> u32 {
            CONFIG_VERSION
        }
        let found = toml::from_str::<VersionOnly>(text)?.version;
        if found > CONFIG_VERSION {
            return Err(ConfigError::TooNew { found });
        }
        let config: Config = toml::from_str(text)?;
        config.validate()?;
        Ok(config)
    }

    pub fn to_toml(&self) -> Result<String, ConfigError> {
        Ok(toml::to_string(self)?)
    }

    pub fn validate(&self) -> Result<(), ConfigError> {
        let pen = &self.pen;
        if pen.transform > 7 {
            return Err(invalid("pen.transform", "must be 0-7"));
        }
        if pen.output.chars().any(|c| c.is_control()) {
            return Err(invalid("pen.output", "must not contain control characters"));
        }
        for (path, area) in [
            ("pen.active_area_size", pen.active_area_size),
            ("pen.active_area_position", pen.active_area_position),
        ] {
            if area.iter().any(|v| !v.is_finite() || *v < 0.0) {
                return Err(invalid(path, "values must be 0 or more"));
            }
        }
        for (name, button) in [
            ("click", &pen.top_button.click),
            ("double_click", &pen.top_button.double_click),
            ("hold", &pen.top_button.hold),
        ] {
            if button.action == ActionKind::Command && button.command.trim().is_empty() {
                return Err(ConfigError::Invalid(format!(
                    "pen.top_button.{name}: action is `command`, but `pen.top_button.{name}.command` is empty"
                )));
            }
        }
        Ok(())
    }

    pub fn to_value(&self) -> Value {
        serde_json::to_value(self).expect("config always serializes")
    }

    /// Read one setting, or the full config when `path` is empty.
    pub fn get_path(&self, path: &str) -> Result<Value, ConfigError> {
        let root = self.to_value();
        if path.is_empty() {
            return Ok(root);
        }
        let mut node = &root;
        for key in path.split('.') {
            node = node
                .get(key)
                .ok_or_else(|| ConfigError::UnknownPath(path.to_string()))?;
        }
        Ok(node.clone())
    }

    /// Return a copy of the config with one setting changed and validated.
    ///
    /// If the current value is a string, any new value is used as its text,
    /// so `set pen.output 1` names a monitor "1" and is not a type error.
    pub fn with_path(&self, path: &str, value: Value) -> Result<Config, ConfigError> {
        if path == "version" {
            return Err(invalid("version", "is read-only"));
        }
        let mut root = self.to_value();
        let keys: Vec<&str> = path.split('.').collect();
        let (leaf, parents) = keys
            .split_last()
            .ok_or_else(|| ConfigError::UnknownPath(path.into()))?;
        let mut node = &mut root;
        for key in parents {
            node = node
                .get_mut(*key)
                .ok_or_else(|| ConfigError::UnknownPath(path.to_string()))?;
        }
        let slot = node
            .get_mut(*leaf)
            .ok_or_else(|| ConfigError::UnknownPath(path.to_string()))?;
        if let Value::Object(map) = slot {
            let keys = map.keys().cloned().collect::<Vec<_>>().join(", ");
            return Err(ConfigError::NotALeaf {
                path: path.to_string(),
                keys,
            });
        }
        *slot = match (&*slot, value) {
            (Value::String(_), Value::String(s)) => Value::String(s),
            (Value::String(_), other) => Value::String(other.to_string()),
            (_, other) => other,
        };
        let config: Config =
            serde_json::from_value(root).map_err(|e| invalid(path, &e.to_string()))?;
        config.validate()?;
        Ok(config)
    }
}

fn invalid(path: &str, reason: &str) -> ConfigError {
    ConfigError::InvalidValue {
        path: path.to_string(),
        reason: reason.to_string(),
    }
}

/// Parse a CLI value: JSON if it is valid JSON, otherwise a plain string.
pub fn parse_cli_value(text: &str) -> Value {
    serde_json::from_str(text).unwrap_or_else(|_| Value::String(text.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn default_round_trips_through_toml() {
        let config = Config::default();
        let text = config.to_toml().unwrap();
        assert_eq!(Config::from_toml(&text).unwrap(), config);
    }

    #[test]
    fn empty_file_gives_defaults() {
        assert_eq!(Config::from_toml("").unwrap(), Config::default());
    }

    #[test]
    fn partial_file_keeps_other_defaults() {
        let config = Config::from_toml("[pen]\noutput = \"eDP-1\"\n").unwrap();
        assert_eq!(config.pen.output, "eDP-1");
        assert_eq!(config.pen.top_button, TopButton::default());
    }

    #[test]
    fn newer_version_is_rejected() {
        assert!(matches!(
            Config::from_toml("version = 2"),
            Err(ConfigError::TooNew { found: 2 })
        ));
    }

    #[test]
    fn set_string_and_bool() {
        let config = Config::default()
            .with_path("pen.output", parse_cli_value("eDP-1"))
            .unwrap()
            .with_path("pen.left_handed", parse_cli_value("true"))
            .unwrap();
        assert_eq!(config.pen.output, "eDP-1");
        assert!(config.pen.left_handed);
    }

    #[test]
    fn set_number_into_string_keeps_text() {
        let config = Config::default()
            .with_path("pen.output", parse_cli_value("1"))
            .unwrap();
        assert_eq!(config.pen.output, "1");
    }

    #[test]
    fn set_action_kind() {
        let config = Config::default()
            .with_path("pen.top_button.hold.action", json!("omarchy-menu"))
            .unwrap();
        assert_eq!(config.pen.top_button.hold.action, ActionKind::OmarchyMenu);
    }

    #[test]
    fn unknown_path_and_group_are_rejected() {
        let config = Config::default();
        assert!(matches!(
            config.with_path("pen.colour", json!(1)),
            Err(ConfigError::UnknownPath(_))
        ));
        assert!(matches!(
            config.with_path("pen", json!(1)),
            Err(ConfigError::NotALeaf { .. })
        ));
        assert!(matches!(
            config.with_path("version", json!(1)),
            Err(ConfigError::InvalidValue { .. })
        ));
    }

    #[test]
    fn wrong_type_and_range_are_rejected() {
        let config = Config::default();
        assert!(config.with_path("pen.left_handed", json!("yes")).is_err());
        assert!(config.with_path("pen.transform", json!(8)).is_err());
        assert!(
            config
                .with_path("pen.active_area_size", json!([-1, 0]))
                .is_err()
        );
        assert!(
            config
                .with_path("pen.top_button.click.action", json!("explode"))
                .is_err()
        );
    }

    #[test]
    fn command_action_needs_a_command() {
        let config = Config::default();
        assert!(
            config
                .with_path("pen.top_button.click.action", json!("command"))
                .is_err()
        );
        let config = config
            .with_path("pen.top_button.click.command", json!("rnote"))
            .unwrap()
            .with_path("pen.top_button.click.action", json!("command"))
            .unwrap();
        assert_eq!(config.pen.top_button.click.shell_command(), Some("rnote"));
    }

    #[test]
    fn get_path_reads_leaf_and_root() {
        let config = Config::default();
        assert_eq!(config.get_path("pen.transform").unwrap(), json!(0));
        assert_eq!(config.get_path("").unwrap(), config.to_value());
        assert!(config.get_path("pen.nope").is_err());
    }
}
