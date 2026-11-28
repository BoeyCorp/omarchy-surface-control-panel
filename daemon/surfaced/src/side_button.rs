//! The pen side (barrel) button as a right click. iptsd sends the button as
//! `BTN_STYLUS` on its virtual stylus. Hyprland gives pen buttons only to apps
//! that read the tablet protocol (GTK), so browsers and Electron apps never
//! see it. This thread reads the stylus node (it does not grab it: the
//! compositor gets every pen event as before) and presses the right button of
//! a virtual mouse while the side button is down. The pointer is where the
//! pen hovers, so the click lands under the pen.
//!
//! The Surface Pen and third-party pens (Microsoft Pen Protocol) send the
//! button the same way. The virtual mouse needs write access to /dev/uinput,
//! as the Dial scroll mode does.

use std::fs::{File, OpenOptions};
use std::io::{self, Read};
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;
use surface_core::config::{Pen, SideButton};
use surface_core::devices::{self, BTN_STYLUS};

use crate::dial::hw::{BTN_RIGHT, EV_KEY, InputEvent, Wheel};

/// While watching the stylus node: poll interval to notice config changes.
const POLL_INTERVAL: Duration = Duration::from_millis(500);
/// While the stylus node is away or errored: look again this often.
const RETRY: Duration = Duration::from_secs(2);

struct Control {
    enabled: bool,
    generation: u64,
}

#[derive(Clone)]
pub struct SideButtonHandle {
    control: Arc<(Mutex<Control>, Condvar)>,
}

impl SideButtonHandle {
    pub fn configure(&self, pen: &Pen) {
        let (lock, cvar) = &*self.control;
        let mut guard = lock.lock().expect("side-button lock");
        guard.enabled = pen.side_button == SideButton::RightClick;
        guard.generation = guard.generation.wrapping_add(1);
        cvar.notify_all();
    }
}

pub fn spawn(pen: &Pen) -> SideButtonHandle {
    let handle = SideButtonHandle {
        control: Arc::new((
            Mutex::new(Control {
                enabled: false,
                generation: 0,
            }),
            Condvar::new(),
        )),
    };
    handle.configure(pen);
    let control = handle.control.clone();
    std::thread::Builder::new()
        .name("pen-side-button".into())
        .spawn(move || run(&control))
        .expect("spawn pen-side-button thread");
    handle
}

/// The evdev node of the iptsd virtual stylus with `BTN_STYLUS` key capability.
pub(crate) fn find_stylus(root: &Path) -> Option<PathBuf> {
    devices::find_stylus_in(root, "key", &[BTN_STYLUS])
}

/// The virtual mouse, made at the first press.
struct Clicker {
    mouse: Option<Wheel>,
    failed: bool,
    pressed: bool,
}

impl Clicker {
    fn set(&mut self, down: bool) {
        if down == self.pressed {
            return;
        }
        if self.mouse.is_none() && !self.failed {
            match Wheel::create_named(b"omarchy-surface Pen side button", 0x0921) {
                Ok(mouse) => self.mouse = Some(mouse),
                Err(e) => {
                    // Report once until disabled or reconfigured.
                    eprintln!(
                        "surfaced: pen: cannot create the right-click mouse (/dev/uinput): {e}; \
                         copy /usr/share/omarchy-surface/71-surface-dial-uinput.rules to /etc/udev/rules.d/"
                    );
                    self.failed = true;
                }
            }
        }
        if let Some(mouse) = self.mouse.as_mut() {
            match mouse.button(BTN_RIGHT, down) {
                Ok(()) => self.pressed = down,
                Err(e) => {
                    eprintln!("surfaced: pen: right-click write: {e}");
                    self.mouse = None;
                    self.pressed = false;
                }
            }
        }
    }

    fn reset(&mut self) {
        if self.pressed {
            self.set(false);
        }
        self.mouse = None;
        self.failed = false;
        self.pressed = false;
    }
}

fn wait_retry(control: &(Mutex<Control>, Condvar), generation: u64) {
    let (lock, cvar) = control;
    let guard = lock.lock().expect("side-button lock");
    let _ = cvar.wait_timeout_while(guard, RETRY, |c| c.enabled && c.generation == generation);
}

fn run(control: &(Mutex<Control>, Condvar)) {
    let mut clicker = Clicker {
        mouse: None,
        failed: false,
        pressed: false,
    };
    let mut last_generation: Option<u64> = None;
    let mut open_error_logged = false;
    loop {
        let generation = {
            let (lock, cvar) = control;
            let mut guard = lock.lock().expect("side-button lock");
            if !guard.enabled {
                clicker.reset();
                open_error_logged = false;
                guard = cvar
                    .wait_while(guard, |c| !c.enabled)
                    .expect("side-button lock");
            }
            guard.generation
        };
        if last_generation != Some(generation) {
            clicker.reset();
            open_error_logged = false;
            last_generation = Some(generation);
        }
        let Some(path) = find_stylus(Path::new("/sys/class/input")) else {
            wait_retry(control, generation);
            continue;
        };
        match OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
            .open(&path)
        {
            Ok(file) => {
                open_error_logged = false;
                let watch_result = watch(file, control, generation, &mut clicker);
                // Never leave the right button down.
                clicker.set(false);
                if watch_result.is_err() {
                    wait_retry(control, generation);
                }
            }
            Err(e) => {
                if !open_error_logged {
                    eprintln!("surfaced: pen: cannot open {}: {e}", path.display());
                    open_error_logged = true;
                }
                wait_retry(control, generation);
            }
        }
    }
}

/// Read the stylus node until it goes away, the setting turns off, or config reloads.
fn watch(
    mut file: File,
    control: &(Mutex<Control>, Condvar),
    generation: u64,
    clicker: &mut Clicker,
) -> io::Result<()> {
    const SIZE: usize = std::mem::size_of::<InputEvent>();
    let mut buf = [0u8; SIZE * 64];
    loop {
        {
            let guard = control.0.lock().expect("side-button lock");
            if !guard.enabled || guard.generation != generation {
                return Ok(());
            }
        }
        let mut fds = libc::pollfd {
            fd: file.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        // SAFETY: one valid pollfd, and the file lives for the call.
        let n = unsafe { libc::poll(&mut fds, 1, POLL_INTERVAL.as_millis() as libc::c_int) };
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
            if let Some(down) = side_button(&ev) {
                clicker.set(down);
            }
        }
    }
}

/// The new state of the side button, if the event is a side button event.
fn side_button(ev: &InputEvent) -> Option<bool> {
    (ev.kind == EV_KEY && ev.code == BTN_STYLUS).then_some(ev.value != 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_side_button_counts() {
        let ev = |kind, code, value| {
            let mut e = InputEvent::default();
            e.kind = kind;
            e.code = code;
            e.value = value;
            e
        };
        assert_eq!(side_button(&ev(EV_KEY, BTN_STYLUS, 1)), Some(true));
        assert_eq!(side_button(&ev(EV_KEY, BTN_STYLUS, 0)), Some(false));
        assert_eq!(side_button(&ev(EV_KEY, 0x14a, 1)), None); // BTN_TOUCH (the tip)
        assert_eq!(side_button(&ev(0x03, BTN_STYLUS, 1)), None);
    }

    #[test]
    fn the_setting_turns_it_on_and_off() {
        let handle = SideButtonHandle {
            control: Arc::new((
                Mutex::new(Control {
                    enabled: false,
                    generation: 0,
                }),
                Condvar::new(),
            )),
        };
        let mut pen = Pen::default();
        handle.configure(&pen);
        {
            let guard = handle.control.0.lock().unwrap();
            assert!(guard.enabled);
            assert_eq!(guard.generation, 1);
        }
        pen.side_button = SideButton::None;
        handle.configure(&pen);
        {
            let guard = handle.control.0.lock().unwrap();
            assert!(!guard.enabled);
            assert_eq!(guard.generation, 2);
        }
    }

    #[test]
    fn finds_stylus_by_btn_stylus_capability_without_tilt() {
        let dir = std::env::temp_dir().join(format!("surfaced-sidebtn-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        // Touchscreen: no BTN_STYLUS
        let touch_caps = dir.join("event9/device/capabilities");
        std::fs::create_dir_all(&touch_caps).unwrap();
        std::fs::write(
            dir.join("event9/device/name"),
            "IPTSD Virtual Touchscreen 045E:0C1B\n",
        )
        .unwrap();
        std::fs::write(touch_caps.join("key"), "0\n").unwrap();
        // Stylus without tilt (no abs file), but with BTN_STYLUS (0x14b = word 5 bit 11 = 0x800)
        let stylus_caps = dir.join("event10/device/capabilities");
        std::fs::create_dir_all(&stylus_caps).unwrap();
        std::fs::write(
            dir.join("event10/device/name"),
            "IPTSD Virtual Stylus 045E:0C1B\n",
        )
        .unwrap();
        std::fs::write(stylus_caps.join("key"), "800 0 0 0 0 0\n").unwrap();

        assert_eq!(find_stylus(&dir), Some(PathBuf::from("/dev/input/event10")));
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
