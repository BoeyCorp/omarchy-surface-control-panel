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
    pub dial: Dial,
    pub touch: Touch,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            version: CONFIG_VERSION,
            pen: Pen::default(),
            dial: Dial::default(),
            touch: Touch::default(),
        }
    }
}

/// Touchscreen settings that Hyprland applies. The iptsd settings (palm
/// rejection) are system-wide and live in `touch.rs`, not here.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Touch {
    /// Monitor name, for example `eDP-1`. Empty lets Hyprland pick the
    /// monitor that the touchscreen belongs to.
    pub output: String,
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
    /// The side (barrel) button: surfaced turns a press into a right click,
    /// for apps that do not read pen buttons.
    pub side_button: SideButton,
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
            side_button: SideButton::RightClick,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum SideButton {
    /// The pen's own button event only (apps that read pen buttons).
    None,
    /// Also a right mouse click at the pointer.
    RightClick,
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

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Dial {
    /// surfaced grabs the Dial and runs the actions. If false, the Dial
    /// sends its raw events to the desktop.
    pub enabled: bool,
    /// The modes, in the order that press and hold goes through them.
    pub modes: Vec<DialMode>,
    /// Detents per full turn. The Dial reports one step per detent.
    pub detents: u16,
    /// A haptic click on each detent, and a buzz on a mode change.
    pub haptics: bool,
    /// Press and hold time in ms that opens the mode menu. 0 turns it off.
    pub hold_ms: u32,
    /// Press and hold shows the radial mode menu. If false, or if the shell
    /// plugin is not running, press and hold goes to the next mode.
    pub menu: bool,
    /// Percent per detent.
    pub volume_step: u8,
    /// Percent per detent.
    pub brightness_step: u8,
    /// Wheel clicks per detent.
    pub scroll_lines: u8,
    pub custom: DialCustom,
    /// Use `app_rules`. If false, the modes are the same in all apps.
    pub app_modes: bool,
    /// A mode for each app, by window class. Used only if `app_modes` is true.
    pub app_rules: Vec<AppRule>,
}

/// When a window of `class` has focus, the Dial uses `mode`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AppRule {
    /// The Hyprland window class, for example `firefox`. Not case-sensitive.
    pub class: String,
    pub mode: DialMode,
}

pub const MAX_APP_RULES: usize = 64;

impl Default for Dial {
    fn default() -> Self {
        Self {
            enabled: true,
            modes: vec![
                DialMode::Volume,
                DialMode::Brightness,
                DialMode::Scroll,
                DialMode::Media,
            ],
            detents: 36,
            haptics: true,
            hold_ms: 500,
            menu: true,
            volume_step: 2,
            brightness_step: 2,
            scroll_lines: 1,
            custom: DialCustom::default(),
            app_modes: false,
            app_rules: Vec::new(),
        }
    }
}

pub const DIAL_DETENTS: std::ops::RangeInclusive<u16> = 6..=360;
pub const DIAL_HOLD_MS: std::ops::RangeInclusive<u32> = 200..=3000;

/// Shell commands for the `custom` mode. An empty command does nothing.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct DialCustom {
    pub clockwise: String,
    pub counterclockwise: String,
    pub press: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum DialMode {
    Volume,
    Brightness,
    Scroll,
    Zoom,
    Workspace,
    Media,
    UndoRedo,
    Custom,
}

impl DialMode {
    pub const ALL: [DialMode; 8] = [
        DialMode::Volume,
        DialMode::Brightness,
        DialMode::Scroll,
        DialMode::Zoom,
        DialMode::Workspace,
        DialMode::Media,
        DialMode::UndoRedo,
        DialMode::Custom,
    ];

    pub fn label(self) -> &'static str {
        match self {
            DialMode::Volume => "Volume",
            DialMode::Brightness => "Brightness",
            DialMode::Scroll => "Scroll",
            DialMode::Zoom => "Zoom",
            DialMode::Workspace => "Workspace",
            DialMode::Media => "Media",
            DialMode::UndoRedo => "Undo / redo",
            DialMode::Custom => "Custom",
        }
    }

    /// A Nerd Font glyph. The Omarchy OSD shows an unknown icon name as text.
    pub fn icon(self) -> &'static str {
        match self {
            DialMode::Volume => "\u{f057e}",
            DialMode::Brightness => "\u{f00e0}",
            DialMode::Scroll => "\u{f037d}",
            DialMode::Zoom => "\u{f0349}",
            DialMode::Workspace => "\u{f056e}",
            DialMode::Media => "\u{f075a}",
            DialMode::UndoRedo => "\u{f054c}",
            DialMode::Custom => "\u{f0493}",
        }
    }
}

impl Dial {
    /// The mode of the rule for `class`, if app modes are on.
    pub fn app_mode(&self, class: &str) -> Option<DialMode> {
        if !self.app_modes {
            return None;
        }
        let class = class.trim();
        self.app_rules
            .iter()
            .find(|r| r.class.trim().eq_ignore_ascii_case(class))
            .map(|r| r.mode)
    }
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
        if found == 0 {
            return Err(invalid("version", "must be 1 or more"));
        }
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
        if self.version == 0 {
            return Err(invalid("version", "must be 1 or more"));
        }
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
            if button.command.contains('\0') {
                return Err(invalid(
                    &format!("pen.top_button.{name}.command"),
                    "must not contain NUL characters",
                ));
            }
            if button.action == ActionKind::Command && button.command.trim().is_empty() {
                return Err(ConfigError::Invalid(format!(
                    "pen.top_button.{name}: action is `command`, but `pen.top_button.{name}.command` is empty"
                )));
            }
        }
        if self.touch.output.chars().any(|c| c.is_control()) {
            return Err(invalid(
                "touch.output",
                "must not contain control characters",
            ));
        }
        self.validate_dial()
    }

    fn validate_dial(&self) -> Result<(), ConfigError> {
        let dial = &self.dial;
        if dial.modes.is_empty() {
            return Err(invalid("dial.modes", "needs at least one mode"));
        }
        for (i, mode) in dial.modes.iter().enumerate() {
            if dial.modes[..i].contains(mode) {
                return Err(invalid(
                    "dial.modes",
                    &format!("`{}` is in the list two times", mode_name(*mode)),
                ));
            }
        }
        if !DIAL_DETENTS.contains(&dial.detents) {
            return Err(invalid("dial.detents", "must be 6-360"));
        }
        if dial.hold_ms != 0 && !DIAL_HOLD_MS.contains(&dial.hold_ms) {
            return Err(invalid("dial.hold_ms", "must be 0 (off) or 200-3000"));
        }
        for (path, value) in [
            ("dial.volume_step", dial.volume_step),
            ("dial.brightness_step", dial.brightness_step),
        ] {
            if !(1..=25).contains(&value) {
                return Err(invalid(path, "must be 1-25"));
            }
        }
        if !(1..=10).contains(&dial.scroll_lines) {
            return Err(invalid("dial.scroll_lines", "must be 1-10"));
        }
        if dial.app_rules.len() > MAX_APP_RULES {
            return Err(invalid("dial.app_rules", "has more than 64 rules"));
        }
        for (i, rule) in dial.app_rules.iter().enumerate() {
            let class = rule.class.trim();
            if class.is_empty() || class.chars().any(char::is_control) {
                return Err(invalid(
                    "dial.app_rules",
                    "each rule needs a window class with no control characters",
                ));
            }
            if dial.app_rules[..i]
                .iter()
                .any(|r| r.class.trim().eq_ignore_ascii_case(class))
            {
                return Err(invalid(
                    "dial.app_rules",
                    &format!("`{class}` has two rules"),
                ));
            }
        }
        let custom_in_use = dial.modes.contains(&DialMode::Custom)
            || (dial.app_modes && dial.app_rules.iter().any(|r| r.mode == DialMode::Custom));
        let custom = &dial.custom;
        for (name, cmd) in [
            ("clockwise", &custom.clockwise),
            ("counterclockwise", &custom.counterclockwise),
            ("press", &custom.press),
        ] {
            if cmd.contains('\0') {
                return Err(invalid(
                    &format!("dial.custom.{name}"),
                    "must not contain NUL characters",
                ));
            }
        }
        if custom_in_use
            && [&custom.clockwise, &custom.counterclockwise, &custom.press]
                .iter()
                .all(|c| c.trim().is_empty())
        {
            return Err(ConfigError::Invalid(
                "the custom mode is in use, but all `dial.custom` commands are empty".into(),
            ));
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
    /// If the current value is a string, a number or boolean is used as its
    /// text, so `set pen.output 1` names a monitor "1" and is not a type error.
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
            (Value::String(_), Value::Number(n)) => Value::String(n.to_string()),
            (Value::String(_), Value::Bool(b)) => Value::String(b.to_string()),
            (Value::String(_), _) => return Err(invalid(path, "expected a string")),
            (_, other) => other,
        };
        let config: Config =
            serde_json::from_value(root).map_err(|e| invalid(path, &e.to_string()))?;
        config.validate()?;
        Ok(config)
    }
}

fn mode_name(mode: DialMode) -> String {
    serde_json::to_value(mode)
        .ok()
        .and_then(|v| v.as_str().map(str::to_string))
        .unwrap_or_default()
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
    fn set_touch_output() {
        let config = Config::default()
            .with_path("touch.output", parse_cli_value("eDP-1"))
            .unwrap();
        assert_eq!(config.touch.output, "eDP-1");
        assert!(
            Config::default()
                .with_path("touch.output", Value::String("a\nb".into()))
                .is_err()
        );
    }

    #[test]
    fn set_action_kind() {
        let config = Config::default()
            .with_path("pen.top_button.hold.action", json!("omarchy-menu"))
            .unwrap();
        assert_eq!(config.pen.top_button.hold.action, ActionKind::OmarchyMenu);
    }

    #[test]
    fn side_button_defaults_to_right_click() {
        assert_eq!(Config::default().pen.side_button, SideButton::RightClick);
        let config = Config::default()
            .with_path("pen.side_button", json!("none"))
            .unwrap();
        assert_eq!(config.pen.side_button, SideButton::None);
        assert!(
            Config::default()
                .with_path("pen.side_button", json!("left-click"))
                .is_err()
        );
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

    #[test]
    fn dial_defaults_and_modes() {
        let config = Config::from_toml("[dial]\nmodes = [\"zoom\", \"undo-redo\"]\n").unwrap();
        assert_eq!(config.dial.modes, vec![DialMode::Zoom, DialMode::UndoRedo]);
        assert_eq!(config.dial.detents, 36);
        let config = config
            .with_path("dial.modes", json!(["workspace"]))
            .unwrap();
        assert_eq!(config.dial.modes, vec![DialMode::Workspace]);
    }

    #[test]
    fn dial_values_are_checked() {
        let config = Config::default();
        assert!(config.with_path("dial.modes", json!([])).is_err());
        assert!(
            config
                .with_path("dial.modes", json!(["zoom", "zoom"]))
                .is_err()
        );
        assert!(config.with_path("dial.modes", json!(["spin"])).is_err());
        assert!(config.with_path("dial.detents", json!(5)).is_err());
        assert!(config.with_path("dial.hold_ms", json!(100)).is_err());
        assert!(config.with_path("dial.hold_ms", json!(0)).is_ok());
        assert!(config.with_path("dial.volume_step", json!(0)).is_err());
        assert!(config.with_path("dial.modes", json!(["custom"])).is_err());
        let config = config
            .with_path("dial.custom.press", json!("notify-send hi"))
            .unwrap();
        assert!(config.with_path("dial.modes", json!(["custom"])).is_ok());
    }

    #[test]
    fn every_dial_mode_has_a_label_and_icon() {
        for mode in DialMode::ALL {
            assert!(!mode.label().is_empty());
            assert!(!mode.icon().is_empty());
            assert!(!mode_name(mode).is_empty());
        }
    }

    #[test]
    fn app_rules_are_off_by_default_and_match_without_case() {
        let config = Config::default();
        assert!(!config.dial.app_modes);
        let config = config
            .with_path(
                "dial.app_rules",
                json!([{ "class": "firefox", "mode": "scroll" }]),
            )
            .unwrap();
        assert_eq!(config.dial.app_mode("firefox"), None);
        let config = config.with_path("dial.app_modes", json!(true)).unwrap();
        assert_eq!(config.dial.app_mode("Firefox"), Some(DialMode::Scroll));
        assert_eq!(config.dial.app_mode("kitty"), None);
    }

    #[test]
    fn app_rules_are_checked() {
        let config = Config::default();
        let rules = |v| config.with_path("dial.app_rules", v);
        assert!(rules(json!([{ "class": " ", "mode": "zoom" }])).is_err());
        assert!(rules(json!([{ "class": "a", "mode": "spin" }])).is_err());
        assert!(
            rules(
                json!([{ "class": "Gimp", "mode": "zoom" }, { "class": "gimp", "mode": "scroll" }])
            )
            .is_err()
        );
        let custom = config
            .with_path("dial.app_modes", json!(true))
            .unwrap()
            .with_path(
                "dial.app_rules",
                json!([{ "class": "x", "mode": "custom" }]),
            );
        assert!(custom.is_err());
    }

    #[test]
    fn version_zero_is_rejected() {
        assert!(matches!(
            Config::from_toml("version = 0"),
            Err(ConfigError::InvalidValue { ref path, .. }) if path == "version"
        ));
    }

    #[test]
    fn nul_characters_in_commands_are_rejected() {
        let config = Config::default();
        assert!(
            config
                .with_path("pen.top_button.click.command", json!("echo\0hi"))
                .is_err()
        );
        assert!(
            config
                .with_path("pen.top_button.double_click.command", json!("a\0b"))
                .is_err()
        );
        assert!(
            config
                .with_path("pen.top_button.hold.command", json!("\0"))
                .is_err()
        );
        assert!(
            config
                .with_path("dial.custom.clockwise", json!("vol\0up"))
                .is_err()
        );
        assert!(
            config
                .with_path("dial.custom.counterclockwise", json!("vol\0down"))
                .is_err()
        );
        assert!(
            config
                .with_path("dial.custom.press", json!("mute\0"))
                .is_err()
        );
    }

    #[test]
    fn non_scalar_json_into_string_field_is_rejected() {
        let config = Config::default();
        assert!(config.with_path("pen.output", json!(null)).is_err());
        assert!(config.with_path("pen.output", json!(["eDP-1"])).is_err());
        assert!(
            config
                .with_path("pen.output", json!({ "name": "eDP-1" }))
                .is_err()
        );
        // Numbers and booleans still coerce into string fields.
        assert_eq!(
            config
                .with_path("pen.output", json!(true))
                .unwrap()
                .pen
                .output,
            "true"
        );
    }
}
