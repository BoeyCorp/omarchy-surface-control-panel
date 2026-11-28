//! Finds Surface accessories in `/sys/class/input`.
//!
//! The Dial and the Pen disconnect when idle and get new event node numbers
//! on each connection, so callers scan again on each udev change and never
//! store node paths.

use serde::Serialize;
use std::cmp::Ordering;
use std::fs;
use std::path::{Path, PathBuf};

pub const MICROSOFT_VENDOR: &str = "045e";
/// `BUS_VIRTUAL`: uinput devices, such as surfaced's own virtual mice, which
/// use the Microsoft IDs.
const BUS_VIRTUAL: &str = "0006";
pub const STYLUS_NAME: &str = "IPTSD Virtual Stylus";
pub const ABS_TILT_X: u16 = 0x1a;
pub const ABS_TILT_Y: u16 = 0x1b;
pub const BTN_STYLUS: u16 = 0x14b;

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
            if read("id/vendor")? != MICROSOFT_VENDOR
                || read("id/bustype").as_deref() == Some(BUS_VIRTUAL)
            {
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
    found.sort_by(|a, b| cmp_devnode(&a.devnode, &b.devnode));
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

const REL_DIAL: u16 = 0x07;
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
                .map(|caps| has_capability_bit(&caps, REL_DIAL))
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
        nodes.sort_by(|a, b| cmp_devnode(a, b));
        nodes.pop()
    });
    Some(DialNodes { event, hidraw })
}

/// Compare two device node names or paths numerically by their trailing number
/// (`event2` < `event10`, `hidraw9` < `hidraw10`).
pub fn cmp_devnode(a: &str, b: &str) -> Ordering {
    let (ap, an) = split_numeric_suffix(a);
    let (bp, bn) = split_numeric_suffix(b);
    ap.cmp(bp).then_with(|| an.cmp(&bn)).then_with(|| a.cmp(b))
}

fn split_numeric_suffix(s: &str) -> (&str, Option<u64>) {
    let digit_start = s
        .bytes()
        .rposition(|b| !b.is_ascii_digit())
        .map_or(0, |i| i + 1);
    let (prefix, digits) = s.split_at(digit_start);
    if digits.is_empty() {
        (s, None)
    } else {
        (prefix, digits.parse::<u64>().ok())
    }
}

/// Test one bit in a sysfs capability bitmap: space-separated 64-bit hex words,
/// highest word first.
pub fn has_capability_bit(mask: &str, bit: u16) -> bool {
    let words: Vec<u64> = match mask
        .split_whitespace()
        .map(|w| u64::from_str_radix(w, 16))
        .collect()
    {
        Ok(words) => words,
        Err(_) => return false,
    };
    let index = (bit / 64) as usize;
    let shift = bit % 64;
    words
        .len()
        .checked_sub(index + 1)
        .is_some_and(|i| (words[i] >> shift) & 1 == 1)
}

/// Find the first `IPTSD Virtual Stylus` event node in `root` whose
/// `device/capabilities/{cap_file}` bitmap has all `required_bits`.
pub fn find_stylus_in(root: &Path, cap_file: &str, required_bits: &[u16]) -> Option<PathBuf> {
    let mut nodes: Vec<_> = fs::read_dir(root)
        .ok()?
        .filter_map(|e| e.ok().map(|e| e.file_name().to_string_lossy().into_owned()))
        .filter(|n| n.starts_with("event"))
        .collect();
    nodes.sort_by(|a, b| cmp_devnode(a, b));
    nodes.into_iter().find_map(|node| {
        let dev = root.join(&node).join("device");
        let name = fs::read_to_string(dev.join("name")).ok()?;
        if !name.trim().starts_with(STYLUS_NAME) {
            return None;
        }
        let caps = fs::read_to_string(dev.join("capabilities").join(cap_file)).ok()?;
        required_bits
            .iter()
            .all(|&bit| has_capability_bit(&caps, bit))
            .then(|| Path::new("/dev/input").join(node))
    })
}

/// All `IPTSD Virtual Stylus` event nodes in `/sys/class/input`.
pub fn stylus_nodes() -> Vec<PathBuf> {
    stylus_nodes_in(Path::new("/sys/class/input"))
}

pub fn stylus_nodes_in(root: &Path) -> Vec<PathBuf> {
    let Ok(entries) = fs::read_dir(root) else {
        return Vec::new();
    };
    let mut nodes: Vec<_> = entries
        .filter_map(|e| e.ok().map(|e| e.file_name().to_string_lossy().into_owned()))
        .filter(|n| n.starts_with("event"))
        .filter(|node| {
            fs::read_to_string(root.join(node).join("device/name"))
                .map(|name| name.trim().starts_with(STYLUS_NAME))
                .unwrap_or(false)
        })
        .collect();
    nodes.sort_by(|a, b| cmp_devnode(a, b));
    nodes
        .into_iter()
        .map(|node| Path::new("/dev/input").join(node))
        .collect()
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
        fake(
            &root,
            "event267",
            "045e",
            "0921",
            "omarchy-surface Pen side button",
        );
        fs::write(root.join("event267/device/id/bustype"), "0006\n").unwrap();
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
        assert!(has_capability_bit("80\n", REL_DIAL));
        assert!(!has_capability_bit("3\n", REL_DIAL));
        assert!(has_capability_bit("1 0", 64));
        assert!(!has_capability_bit("", 0));
        assert!(!has_capability_bit("not hex", 0));
        // BTN_STYLUS = 0x14b = 331 -> word 5 (331/64 = 5), bit 11 (331%64 = 11) -> 0x800
        assert!(has_capability_bit("800 0 0 0 0 0", BTN_STYLUS));
        assert!(!has_capability_bit("400 0 0 0 0 0", BTN_STYLUS));
    }

    #[test]
    fn numeric_devnode_sorting() {
        let mut nodes = vec![
            "/dev/hidraw10",
            "/dev/hidraw2",
            "/dev/hidraw9",
            "/dev/hidraw1",
        ];
        nodes.sort_by(|a, b| cmp_devnode(a, b));
        assert_eq!(
            nodes,
            vec![
                "/dev/hidraw1",
                "/dev/hidraw2",
                "/dev/hidraw9",
                "/dev/hidraw10",
            ]
        );

        let mut events = vec!["event10", "event2", "event9", "event100"];
        events.sort_by(|a, b| cmp_devnode(a, b));
        assert_eq!(events, vec!["event2", "event9", "event10", "event100"]);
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
        let target9 = root.join("devices/0005:045E:091B.0006/hidraw/hidraw9");
        fs::create_dir_all(&target9).unwrap();
        std::os::unix::fs::symlink(&target9, hidraw.join("hidraw9")).unwrap();
        let target13 = root.join("devices/0005:045E:091B.0007/hidraw/hidraw13");
        fs::create_dir_all(&target13).unwrap();
        std::os::unix::fs::symlink(&target13, hidraw.join("hidraw13")).unwrap();
        let other = root.join("devices/0003:046D:4082.0001/hidraw/hidraw2");
        fs::create_dir_all(&other).unwrap();
        std::os::unix::fs::symlink(&other, hidraw.join("hidraw2")).unwrap();
        let nodes = dial_nodes_in(&input, &hidraw);
        fs::remove_dir_all(&root).unwrap();
        assert_eq!(
            nodes,
            Some(DialNodes {
                event: "/dev/input/event21".into(),
                // hidraw13 > hidraw9 numerically (lexicographically "hidraw9" would win).
                hidraw: Some("/dev/hidraw13".into()),
            })
        );
    }
}
