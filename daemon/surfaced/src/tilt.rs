//! Pen tilt for the panel's Scratchpad. Qt Quick gives QML the pen pressure,
//! but not the tilt, so the daemon reads the tilt from the evdev node of the
//! iptsd virtual stylus and sends it to the clients that ask (`tilt-watch`).
//!
//! The node is only read, not grabbed: the compositor gets every pen event as
//! before. While no client watches, the thread closes the node and waits.
//! The udev rule `70-surface-dial.rules` gives the logged-in user read access.
//!
//! Each message on the channel is `{x, y}` (degrees, 0 = upright) or
//! `{error: "no-device" | "no-access"}`.

use serde_json::{Value, json};
use std::fs::{File, OpenOptions};
use std::io::{self, Read};
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};
use tokio::sync::broadcast;

use crate::dial::hw::InputEvent;

const STYLUS_NAME: &str = "IPTSD Virtual Stylus";
const EV_SYN: u16 = 0x00;
const EV_ABS: u16 = 0x03;
const SYN_REPORT: u16 = 0;
const ABS_TILT_X: u16 = 0x1a;
const ABS_TILT_Y: u16 = 0x1b;
/// At most 60 tilt messages each second.
const MIN_INTERVAL: Duration = Duration::from_micros(16_667);
/// While a client watches and the stylus is away: look again this often.
const RETRY: Duration = Duration::from_secs(2);
/// While no client watches: check this often for one.
const IDLE: Duration = Duration::from_millis(300);

/// `struct input_absinfo`: value, minimum, maximum, fuzz, flat, resolution.
#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
struct AbsInfo {
    value: i32,
    minimum: i32,
    maximum: i32,
    fuzz: i32,
    flat: i32,
    resolution: i32,
}

/// `EVIOCGABS(axis)`: `_IOR('E', 0x40 + axis, struct input_absinfo)`.
const fn eviocgabs(axis: u16) -> u64 {
    (2 << 30)
        | ((std::mem::size_of::<AbsInfo>() as u64) << 16)
        | ((b'E' as u64) << 8)
        | (0x40 + axis as u64)
}

#[derive(Clone)]
pub struct TiltHandle {
    watchers: Arc<AtomicUsize>,
    pub events: broadcast::Sender<Value>,
}

/// Counts one watching client while it lives.
pub struct TiltGuard(Arc<AtomicUsize>);

impl TiltHandle {
    pub fn watch(&self) -> TiltGuard {
        self.watchers.fetch_add(1, Ordering::Relaxed);
        TiltGuard(self.watchers.clone())
    }
}

impl Drop for TiltGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::Relaxed);
    }
}

pub fn spawn() -> TiltHandle {
    let (events, _) = broadcast::channel(64);
    let handle = TiltHandle {
        watchers: Arc::new(AtomicUsize::new(0)),
        events,
    };
    let worker = handle.clone();
    std::thread::Builder::new()
        .name("pen-tilt".into())
        .spawn(move || run(&worker))
        .expect("spawn pen-tilt thread");
    handle
}

fn watched(handle: &TiltHandle) -> bool {
    handle.watchers.load(Ordering::Relaxed) > 0
}

fn run(handle: &TiltHandle) {
    loop {
        if !watched(handle) {
            std::thread::sleep(IDLE);
            continue;
        }
        let Some(path) = find_stylus(Path::new("/sys/class/input")) else {
            let _ = handle.events.send(json!({ "error": "no-device" }));
            std::thread::sleep(RETRY);
            continue;
        };
        match open(&path) {
            Ok((file, axes)) => {
                // The node went away (iptsd restarts) or no client watches:
                // both end the read, and the loop decides what is next.
                let _ = read(file, axes, handle);
            }
            Err(e) => {
                if e.kind() == io::ErrorKind::PermissionDenied {
                    let _ = handle.events.send(json!({ "error": "no-access" }));
                }
                std::thread::sleep(RETRY);
            }
        }
    }
}

/// The evdev node of the iptsd virtual stylus, if it has both tilt axes.
/// The virtual touchscreen has the same IDs, so match by name.
fn find_stylus(root: &Path) -> Option<PathBuf> {
    let mut nodes: Vec<_> = std::fs::read_dir(root)
        .ok()?
        .filter_map(|e| e.ok().map(|e| e.file_name().to_string_lossy().into_owned()))
        .filter(|n| n.starts_with("event"))
        .collect();
    nodes.sort();
    nodes.into_iter().find_map(|node| {
        let dev = root.join(&node).join("device");
        let name = std::fs::read_to_string(dev.join("name")).ok()?;
        let abs = std::fs::read_to_string(dev.join("capabilities/abs")).ok()?;
        (name.trim().starts_with(STYLUS_NAME) && has_tilt(&abs))
            .then(|| Path::new("/dev/input").join(node))
    })
}

/// The `capabilities/abs` bitmap (hex words of 64 bits, the highest first)
/// has both tilt axes.
fn has_tilt(bitmap: &str) -> bool {
    let words: Vec<u64> = match bitmap
        .split_whitespace()
        .map(|w| u64::from_str_radix(w, 16))
        .collect()
    {
        Ok(words) => words,
        Err(_) => return false,
    };
    let bit = |n: u16| {
        let (word, shift) = ((n / 64) as usize, n % 64);
        words.len() > word && words[words.len() - 1 - word] >> shift & 1 == 1
    };
    bit(ABS_TILT_X) && bit(ABS_TILT_Y)
}

/// Linux gives the tilt resolution in units per radian. Without one, take
/// the axis range as -90..90 degrees. Rounded to 0.1 degree.
fn to_degrees(info: &AbsInfo) -> f64 {
    let deg = if info.resolution > 0 {
        (info.value as f64 / info.resolution as f64).to_degrees()
    } else {
        let span = info.minimum.unsigned_abs().max(info.maximum.unsigned_abs());
        if span == 0 {
            0.0
        } else {
            info.value as f64 * 90.0 / span as f64
        }
    };
    (deg * 10.0).round() / 10.0
}

fn open(path: &Path) -> io::Result<(File, [AbsInfo; 2])> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
        .open(path)?;
    let mut axes = [AbsInfo::default(); 2];
    for (info, axis) in axes.iter_mut().zip([ABS_TILT_X, ABS_TILT_Y]) {
        // SAFETY: EVIOCGABS writes one struct input_absinfo, which AbsInfo matches.
        let r =
            unsafe { libc::ioctl(file.as_raw_fd(), eviocgabs(axis) as _, info as *mut AbsInfo) };
        if r < 0 {
            return Err(io::Error::last_os_error());
        }
    }
    Ok((file, axes))
}

fn read(mut file: File, mut axes: [AbsInfo; 2], handle: &TiltHandle) -> io::Result<()> {
    let tilt = |axes: &[AbsInfo; 2]| (to_degrees(&axes[0]), to_degrees(&axes[1]));
    let send = |t: (f64, f64)| {
        let _ = handle.events.send(json!({ "x": t.0, "y": t.1 }));
    };
    // The values now, so a new client has a reading at once.
    let mut last = tilt(&axes);
    send(last);
    let mut last_time = Instant::now();
    let mut pending: Option<(f64, f64)> = None;
    const SIZE: usize = std::mem::size_of::<InputEvent>();
    let mut buf = [0u8; SIZE * 64];
    loop {
        if !watched(handle) {
            return Ok(());
        }
        // Wait for events. With a sample held back by the rate limit, wait
        // only until it may go out; otherwise check the watchers now and then.
        let timeout = match pending {
            Some(_) => MIN_INTERVAL.saturating_sub(last_time.elapsed()),
            None => Duration::from_millis(250),
        };
        let mut fds = libc::pollfd {
            fd: file.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        // SAFETY: one valid pollfd, and the file lives for the call.
        let n = unsafe { libc::poll(&mut fds, 1, timeout.as_millis() as libc::c_int) };
        if n < 0 {
            let e = io::Error::last_os_error();
            if e.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(e);
        }
        if fds.revents & (libc::POLLERR | libc::POLLHUP | libc::POLLNVAL) != 0 {
            return Err(io::ErrorKind::NotFound.into());
        }
        if n == 0 {
            if let Some(t) = pending.take() {
                send(t);
                last = t;
                last_time = Instant::now();
            }
            continue;
        }
        let got = match file.read(&mut buf) {
            Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
            Ok(got) => got,
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::WouldBlock | io::ErrorKind::Interrupted
                ) =>
            {
                continue;
            }
            Err(e) => return Err(e),
        };
        for chunk in buf[..got].as_chunks::<SIZE>().0 {
            // SAFETY: the kernel writes whole input_event structs.
            let ev: InputEvent = unsafe { std::ptr::read_unaligned(chunk.as_ptr().cast()) };
            match (ev.kind, ev.code) {
                (EV_ABS, ABS_TILT_X) => axes[0].value = ev.value,
                (EV_ABS, ABS_TILT_Y) => axes[1].value = ev.value,
                (EV_SYN, SYN_REPORT) => {
                    let t = tilt(&axes);
                    if t == last {
                        pending = None;
                    } else if last_time.elapsed() >= MIN_INTERVAL {
                        send(t);
                        last = t;
                        last_time = Instant::now();
                        pending = None;
                    } else {
                        pending = Some(t);
                    }
                }
                _ => {}
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tilt_bits() {
        assert!(has_tilt("1000d000003")); // the iptsd stylus: X, Y, pressure, tilt X/Y
        assert!(!has_tilt("273800000000003")); // the touchscreen: no tilt
        assert!(has_tilt("0 c000000")); // two words, tilt in the low word
        assert!(!has_tilt("not hex"));
        assert!(!has_tilt(""));
    }

    #[test]
    fn degrees() {
        let info = |value, resolution| AbsInfo {
            value,
            minimum: -9000,
            maximum: 9000,
            resolution,
            ..AbsInfo::default()
        };
        assert_eq!(to_degrees(&info(5730, 5730)), 57.3); // 1 rad
        assert_eq!(to_degrees(&info(4500, 0)), 45.0); // no resolution: range = ±90°
        assert_eq!(to_degrees(&AbsInfo::default()), 0.0);
    }

    #[test]
    fn finds_the_stylus_not_the_touchscreen() {
        let dir = std::env::temp_dir().join(format!("surfaced-tilt-{}", std::process::id()));
        for (node, name, bits) in [
            (
                "event29",
                "IPTSD Virtual Touchscreen 045E:0C1B",
                "273800000000003",
            ),
            ("event30", "IPTSD Virtual Stylus 045E:0C1B", "1000d000003"),
        ] {
            let caps = dir.join(node).join("device/capabilities");
            std::fs::create_dir_all(&caps).unwrap();
            std::fs::write(dir.join(node).join("device/name"), format!("{name}\n")).unwrap();
            std::fs::write(caps.join("abs"), format!("{bits}\n")).unwrap();
        }
        assert_eq!(find_stylus(&dir), Some(PathBuf::from("/dev/input/event30")));
        assert_eq!(find_stylus(&dir.join("missing")), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
