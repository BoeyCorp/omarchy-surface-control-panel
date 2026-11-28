//! Raw device access: the Dial event node (evdev), the Dial hidraw node, and a
//! uinput mouse (the Dial scroll mode, the pen side button). The HID report layout is in
//! `docs/phase0-results.md`.

use std::fs::{File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::fs::OpenOptionsExt;

pub const EV_SYN: u16 = 0x00;
pub const EV_KEY: u16 = 0x01;
pub const EV_REL: u16 = 0x02;
pub const BTN_0: u16 = 0x100;
pub const REL_DIAL: u16 = 0x07;
const REL_X: u16 = 0x00;
const REL_Y: u16 = 0x01;
const REL_HWHEEL: u16 = 0x06;
const REL_WHEEL: u16 = 0x08;
const REL_WHEEL_HI_RES: u16 = 0x0b;
const BTN_LEFT: u16 = 0x110;
pub const BTN_RIGHT: u16 = 0x111;
const BTN_MIDDLE: u16 = 0x112;
const BUS_VIRTUAL: u16 = 0x06;

/// `_IOC(dir, type, nr, size)` from `<asm-generic/ioctl.h>`.
const fn ioc(dir: u64, kind: u8, nr: u8, size: usize) -> u64 {
    (dir << 30) | ((size as u64) << 16) | ((kind as u64) << 8) | nr as u64
}
const IOC_WRITE: u64 = 1;
const IOC_READ: u64 = 2;
const EVIOCGRAB: u64 = ioc(IOC_WRITE, b'E', 0x90, 4);
const fn hidiocsfeature(len: usize) -> u64 {
    ioc(IOC_WRITE | IOC_READ, b'H', 0x06, len)
}
const UI_DEV_CREATE: u64 = ioc(0, b'U', 1, 0);
const UI_DEV_DESTROY: u64 = ioc(0, b'U', 2, 0);
const UI_DEV_SETUP: u64 = ioc(IOC_WRITE, b'U', 3, std::mem::size_of::<UinputSetup>());
const UI_SET_EVBIT: u64 = ioc(IOC_WRITE, b'U', 100, 4);
const UI_SET_KEYBIT: u64 = ioc(IOC_WRITE, b'U', 101, 4);
const UI_SET_RELBIT: u64 = ioc(IOC_WRITE, b'U', 102, 4);

fn ioctl(fd: RawFd, request: u64, arg: libc::c_ulong) -> io::Result<libc::c_int> {
    // SAFETY: the callers pass a request number and an argument of the type
    // that the kernel expects for that request.
    let r = unsafe { libc::ioctl(fd, request as _, arg) };
    if r < 0 {
        Err(io::Error::last_os_error())
    } else {
        Ok(r)
    }
}

/// `struct input_event` on 64-bit Linux: a timeval, then type, code, value.
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct InputEvent {
    _sec: i64,
    _usec: i64,
    pub kind: u16,
    pub code: u16,
    pub value: i32,
}
const EVENT_SIZE: usize = std::mem::size_of::<InputEvent>();

fn input_event(kind: u16, code: u16, value: i32) -> InputEvent {
    InputEvent {
        kind,
        code,
        value,
        ..InputEvent::default()
    }
}

fn as_bytes(events: &[InputEvent]) -> &[u8] {
    // SAFETY: InputEvent is repr(C) plain data with no padding on 64-bit.
    unsafe { std::slice::from_raw_parts(events.as_ptr().cast(), std::mem::size_of_val(events)) }
}

/// The Dial event node, grabbed, so the desktop does not also see its events.
pub struct EventNode {
    file: File,
}

impl EventNode {
    pub fn open(path: &str) -> io::Result<Self> {
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
            .open(path)?;
        ioctl(file.as_raw_fd(), EVIOCGRAB, 1)?;
        Ok(Self { file })
    }

    pub fn fd(&self) -> RawFd {
        self.file.as_raw_fd()
    }

    /// Read all queued events. `Ok(empty)` means that no event is ready.
    pub fn read(&mut self) -> io::Result<Vec<InputEvent>> {
        let mut events = Vec::new();
        let mut buf = [0u8; EVENT_SIZE * 64];
        loop {
            match self.file.read(&mut buf) {
                Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
                Ok(n) => {
                    for chunk in buf[..n].as_chunks::<EVENT_SIZE>().0 {
                        // SAFETY: the kernel writes whole input_event structs.
                        events.push(unsafe { std::ptr::read_unaligned(chunk.as_ptr().cast()) });
                    }
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => return Ok(events),
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(e) => return Err(e),
            }
        }
    }
}

/// The Dial hidraw node: detents per turn and haptics.
pub struct Haptics {
    file: File,
}

/// Haptic waveform ordinal 3 is a click (feature report 2).
const WAVEFORM_CLICK: u8 = 0x03;
const AUTO_TRIGGER_CLICK: u8 = 0x03;
const AUTO_TRIGGER_OFF: u8 = 0x02;

impl Haptics {
    pub fn open(path: &str) -> io::Result<Self> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .custom_flags(libc::O_CLOEXEC)
            .open(path)?;
        Ok(Self { file })
    }

    /// Feature report 1: Resolution Multiplier (detents per turn), Repeat
    /// Count, Auto Trigger, Waveform Cutoff Time, Retrigger Period.
    pub fn configure(&mut self, detents: u16, click_each_detent: bool) -> io::Result<()> {
        let [lo, hi] = detents.to_le_bytes();
        let auto = if click_each_detent {
            AUTO_TRIGGER_CLICK
        } else {
            AUTO_TRIGGER_OFF
        };
        let mut report = [0x01, lo, hi, 0x00, auto, 0x00, 0x00, 0x00];
        ioctl(
            self.file.as_raw_fd(),
            hidiocsfeature(report.len()),
            report.as_mut_ptr() as libc::c_ulong,
        )?;
        Ok(())
    }

    /// Output report 1: Repeat Count, Manual Trigger, Retrigger Period.
    pub fn buzz(&mut self, repeat: u8) -> io::Result<()> {
        self.file
            .write_all(&[0x01, repeat, WAVEFORM_CLICK, 0x00, 0x00])
    }
}

#[repr(C)]
struct UinputSetup {
    bustype: u16,
    vendor: u16,
    product: u16,
    version: u16,
    name: [u8; 80],
    ff_effects_max: u32,
}

/// A virtual mouse that scrolls (the Dial) or clicks (the pen side button).
/// It never moves: libinput needs the X/Y axes to treat it as a pointer, so
/// it has them, but never sends them.
pub struct Wheel {
    file: File,
}

impl Wheel {
    /// The Dial scroll wheel.
    pub fn create() -> io::Result<Self> {
        Self::create_named(b"omarchy-surface Dial wheel", 0x091b)
    }

    /// A virtual mouse with this name (at most 79 bytes) and product ID.
    pub fn create_named(name: &[u8], product: u16) -> io::Result<Self> {
        let file = OpenOptions::new()
            .write(true)
            .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
            .open("/dev/uinput")?;
        let fd = file.as_raw_fd();
        ioctl(fd, UI_SET_EVBIT, EV_KEY.into())?;
        for button in [BTN_LEFT, BTN_RIGHT, BTN_MIDDLE] {
            ioctl(fd, UI_SET_KEYBIT, button.into())?;
        }
        ioctl(fd, UI_SET_EVBIT, EV_REL.into())?;
        for axis in [REL_X, REL_Y, REL_WHEEL, REL_WHEEL_HI_RES, REL_HWHEEL] {
            ioctl(fd, UI_SET_RELBIT, axis.into())?;
        }
        let mut setup = UinputSetup {
            bustype: BUS_VIRTUAL,
            vendor: 0x045e,
            product,
            version: 1,
            name: [0; 80],
            ff_effects_max: 0,
        };
        let len = name.len().min(setup.name.len() - 1);
        setup.name[..len].copy_from_slice(&name[..len]);
        ioctl(
            fd,
            UI_DEV_SETUP,
            &setup as *const UinputSetup as libc::c_ulong,
        )?;
        ioctl(fd, UI_DEV_CREATE, 0)?;
        Ok(Self { file })
    }

    /// Scroll by wheel clicks. Positive scrolls up.
    pub fn scroll(&mut self, clicks: i32) -> io::Result<()> {
        let events = [
            input_event(EV_REL, REL_WHEEL, clicks),
            input_event(EV_REL, REL_WHEEL_HI_RES, clicks.saturating_mul(120)),
            input_event(EV_SYN, 0, 0),
        ];
        self.file.write_all(as_bytes(&events))
    }

    /// Press (`down`) or release a mouse button, for example `BTN_RIGHT`.
    pub fn button(&mut self, code: u16, down: bool) -> io::Result<()> {
        let events = [
            input_event(EV_KEY, code, i32::from(down)),
            input_event(EV_SYN, 0, 0),
        ];
        self.file.write_all(as_bytes(&events))
    }
}

impl Drop for Wheel {
    fn drop(&mut self) {
        let _ = ioctl(self.file.as_raw_fd(), UI_DEV_DESTROY, 0);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ioctl_numbers_match_the_kernel_headers() {
        assert_eq!(EVIOCGRAB, 0x4004_4590);
        assert_eq!(hidiocsfeature(8), 0xC008_4806);
        assert_eq!(UI_DEV_CREATE, 0x5501);
        assert_eq!(UI_DEV_SETUP, 0x405C_5503);
        assert_eq!(UI_SET_RELBIT, 0x4004_5566);
        assert_eq!(EVENT_SIZE, 24);
    }
}
