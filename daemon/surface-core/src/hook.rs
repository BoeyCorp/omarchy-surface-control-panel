//! The one line in `~/.config/hypr/hyprland.lua` that loads `surface.lua`.
//!
//! It uses Omarchy's optional require, so Hyprland still starts if the user
//! removes the plugin and `surface.lua` is gone.

pub const HOOK_MARKER: &str = r#"module("hypr.surface")"#;
const HOOK_MARKER_SINGLE: &str = "module('hypr.surface')";
pub const HOOK_BLOCK: &str = "\n-- Surface accessories (omarchy-surface). Settings: ~/.config/hypr/surface.lua\n\
                              require(\"default.hypr.require_optional\").module(\"hypr.surface\")\n";

/// True if an active (not commented) line loads `hypr.surface`.
pub fn has_hook(content: &str) -> bool {
    content.lines().any(|line| {
        let line = line.trim_start();
        !line.starts_with("--") && (line.contains(HOOK_MARKER) || line.contains(HOOK_MARKER_SINGLE))
    })
}

/// Append the hook at the end of the file, so `surface.lua` wins over earlier
/// `input.tablet` settings. Returns `None` if the hook is already there.
pub fn add_hook(content: &str) -> Option<String> {
    if has_hook(content) {
        return None;
    }
    let mut out = content.to_string();
    if !out.is_empty() && !out.ends_with('\n') {
        out.push('\n');
    }
    out.push_str(HOOK_BLOCK);
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_once() {
        let first = add_hook("require(\"hypr.bindings\")").unwrap();
        assert!(first.starts_with("require(\"hypr.bindings\")\n\n-- Surface"));
        assert!(has_hook(&first));
        assert_eq!(add_hook(&first), None);
    }

    #[test]
    fn commented_hook_does_not_count() {
        let content = "-- require(\"default.hypr.require_optional\").module(\"hypr.surface\")\n";
        assert!(!has_hook(content));
        assert!(add_hook(content).is_some());
    }

    #[test]
    fn single_quoted_hook_counts() {
        let content = "require('default.hypr.require_optional').module('hypr.surface')\n";
        assert!(has_hook(content));
        assert_eq!(add_hook(content), None);
        let commented = "-- require('default.hypr.require_optional').module('hypr.surface')\n";
        assert!(!has_hook(commented));
    }
}
