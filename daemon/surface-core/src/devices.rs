//! Finds Surface accessories in `/sys/class/input`.
//!
//! The Dial and the Pen disconnect when idle and get new event node numbers
//! on each connection, so callers scan again on each udev change and never
//! store node paths.

use serde::Serialize;
use std::fs;
use std::path::Path;

pub const MICROSOFT_VENDOR: &str = "045e";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum DeviceKind {
    Dial,
    Pen,
}

impl DeviceKind {
    pub fn from_product(product: &str) -> Option<Self> {
        match product {
            "091b" => Some(DeviceKind::Dial),
            "0921" => Some(DeviceKind::Pen),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct InputDevice {
    pub kind: DeviceKind,
    pub name: String,
    pub devnode: String,
}

pub fn scan() -> Vec<InputDevice> {
    scan_in(Path::new("/sys/class/input"))
}

pub fn scan_in(class_dir: &Path) -> Vec<InputDevice> {
    let Ok(entries) = fs::read_dir(class_dir) else {
        return Vec::new();
    };
    let mut found: Vec<InputDevice> = entries
        .filter_map(Result::ok)
        .filter(|e| e.file_name().to_string_lossy().starts_with("event"))
        .filter_map(|e| {
            let device = e.path().join("device");
            let read = |p: &str| {
                fs::read_to_string(device.join(p))
                    .ok()
                    .map(|s| s.trim().to_string())
            };
            if read("id/vendor")? != MICROSOFT_VENDOR {
                return None;
            }
            let kind = DeviceKind::from_product(&read("id/product")?)?;
            Some(InputDevice {
                kind,
                name: read("name").unwrap_or_default(),
                devnode: format!("/dev/input/{}", e.file_name().to_string_lossy()),
            })
        })
        .collect();
    found.sort_by(|a, b| a.devnode.cmp(&b.devnode));
    found
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    fn fake(root: &Path, event: &str, vendor: &str, product: &str, name: &str) {
        let dev = root.join(event).join("device");
        fs::create_dir_all(dev.join("id")).unwrap();
        fs::write(dev.join("id/vendor"), format!("{vendor}\n")).unwrap();
        fs::write(dev.join("id/product"), format!("{product}\n")).unwrap();
        fs::write(dev.join("name"), format!("{name}\n")).unwrap();
    }

    #[test]
    fn finds_dial_and_pen_only() {
        let root = std::env::temp_dir().join(format!("surface-scan-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fake(
            &root,
            "event262",
            "045e",
            "091b",
            "Surface Dial System Multi Axis",
        );
        fake(&root, "event264", "045e", "0921", "Surface Pen Keyboard");
        fake(&root, "event3", "046d", "4082", "MX Master 3");
        fs::create_dir_all(root.join("mouse0")).unwrap();
        let found = scan_in(&root);
        fs::remove_dir_all(&root).unwrap();
        assert_eq!(found.len(), 2);
        assert_eq!(found[0].kind, DeviceKind::Dial);
        assert_eq!(found[1].name, "Surface Pen Keyboard");
        assert_eq!(found[1].devnode, "/dev/input/event264");
    }
}
