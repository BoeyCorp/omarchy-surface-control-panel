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

/// The two device nodes of a connected Dial.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DialNodes {
    /// The event node that sends `REL_DIAL` and `BTN_0`.
    pub event: String,
    /// The hidraw node for the haptic and resolution reports.
    pub hidraw: Option<String>,
}

const REL_DIAL: u32 = 0x07;
const DIAL_HID_ID: &str = ":045E:091B.";

pub fn dial_nodes() -> Option<DialNodes> {
    dial_nodes_in(
        Path::new("/sys/class/input"),
        Path::new("/sys/class/hidraw"),
    )
}

pub fn dial_nodes_in(input_dir: &Path, hidraw_dir: &Path) -> Option<DialNodes> {
    let event = scan_in(input_dir)
        .into_iter()
        .filter(|d| d.kind == DeviceKind::Dial)
        .find(|d| {
            let node = d.devnode.rsplit('/').next().unwrap_or_default();
            fs::read_to_string(input_dir.join(node).join("device/capabilities/rel"))
                .map(|caps| has_bit(&caps, REL_DIAL))
                .unwrap_or(false)
        })?
        .devnode;
    // The class entry is a symlink into the HID device, for example
    // `.../0005:045E:091B.0007/hidraw/hidraw13`.
    let hidraw = fs::read_dir(hidraw_dir).ok().and_then(|entries| {
        let mut nodes: Vec<String> = entries
            .filter_map(Result::ok)
            .filter(|e| {
                fs::read_link(e.path())
                    .map(|target| {
                        target
                            .to_string_lossy()
                            .to_uppercase()
                            .contains(DIAL_HID_ID)
                    })
                    .unwrap_or(false)
            })
            .map(|e| format!("/dev/{}", e.file_name().to_string_lossy()))
            .collect();
        nodes.sort();
        nodes.pop()
    });
    Some(DialNodes { event, hidraw })
}

/// Test one bit in a sysfs capability mask: hex words, the highest word first.
fn has_bit(mask: &str, bit: u32) -> bool {
    let words: Vec<&str> = mask.split_whitespace().collect();
    let index = (bit / 64) as usize;
    let Some(word) = words.len().checked_sub(index + 1).map(|i| words[i]) else {
        return false;
    };
    u64::from_str_radix(word, 16)
        .map(|w| w & (1 << (bit % 64)) != 0)
        .unwrap_or(false)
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

    #[test]
    fn capability_bits() {
        assert!(has_bit("80\n", REL_DIAL));
        assert!(!has_bit("3\n", REL_DIAL));
        assert!(has_bit("1 0", 64));
        assert!(!has_bit("", 0));
    }

    #[test]
    fn finds_dial_event_and_hidraw_nodes() {
        let root = std::env::temp_dir().join(format!("surface-dial-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let input = root.join("input");
        let hidraw = root.join("hidraw");
        fake(
            &input,
            "event20",
            "045e",
            "091b",
            "Surface Dial System Control",
        );
        fs::create_dir_all(input.join("event20/device/capabilities")).unwrap();
        fs::write(input.join("event20/device/capabilities/rel"), "0\n").unwrap();
        fake(
            &input,
            "event21",
            "045e",
            "091b",
            "Surface Dial System Multi Axis",
        );
        fs::create_dir_all(input.join("event21/device/capabilities")).unwrap();
        fs::write(input.join("event21/device/capabilities/rel"), "80\n").unwrap();
        fs::create_dir_all(&hidraw).unwrap();
        let target = root.join("devices/0005:045E:091B.0007/hidraw/hidraw13");
        fs::create_dir_all(&target).unwrap();
        std::os::unix::fs::symlink(&target, hidraw.join("hidraw13")).unwrap();
        let other = root.join("devices/0003:046D:4082.0001/hidraw/hidraw2");
        fs::create_dir_all(&other).unwrap();
        std::os::unix::fs::symlink(&other, hidraw.join("hidraw2")).unwrap();
        let nodes = dial_nodes_in(&input, &hidraw);
        fs::remove_dir_all(&root).unwrap();
        assert_eq!(
            nodes,
            Some(DialNodes {
                event: "/dev/input/event21".into(),
                hidraw: Some("/dev/hidraw13".into()),
            })
        );
    }
}
