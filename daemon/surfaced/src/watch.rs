//! Watches udev for input devices that come and go, and publishes the list of
//! connected Surface accessories.

use std::os::fd::AsRawFd;
use std::time::{Duration, Instant};
use surface_core::devices::{self, InputDevice};
use tokio::sync::watch;

/// One device makes a burst of udev events. Wait this long after the last one
/// before the scan. The monitor gets the events after the udev rules ran, so
/// the nodes and their permissions are ready. Keep it short: a sleeping Dial
/// wakes on the first turn, and the scan delays its first action.
const SETTLE: Duration = Duration::from_millis(30);
/// Bound the settle wait so a continuous stream of udev events cannot starve scans.
const MAX_SETTLE: Duration = Duration::from_millis(300);

pub fn spawn() -> watch::Receiver<Vec<InputDevice>> {
    let (tx, rx) = watch::channel(devices::scan());
    std::thread::Builder::new()
        .name("udev-watch".into())
        .spawn(move || {
            if let Err(e) = run(&tx) {
                eprintln!("surfaced: udev watch stopped: {e}; device list will not update");
            }
        })
        .expect("spawn udev thread");
    rx
}

fn run(tx: &watch::Sender<Vec<InputDevice>>) -> std::io::Result<()> {
    let socket = udev::MonitorBuilder::new()?
        .match_subsystem("input")?
        // The Dial's hidraw node (haptics) can appear after its input node.
        .match_subsystem("hidraw")?
        .listen()?;
    let mut fds = libc::pollfd {
        fd: socket.as_raw_fd(),
        events: libc::POLLIN,
        revents: 0,
    };
    loop {
        fds.revents = 0;
        // SAFETY: one valid pollfd, and the socket lives for the whole loop.
        let ready = unsafe { libc::poll(&mut fds, 1, -1) };
        if ready < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err);
        }
        if fds.revents & (libc::POLLERR | libc::POLLHUP | libc::POLLNVAL) != 0 {
            return Err(std::io::Error::other(
                "udev monitor socket closed or errored",
            ));
        }
        // Collect a burst of events (one device makes several) into one scan.
        // A hidraw event does not change the input device list, but the Dial
        // thread must hear about it to open a late haptics node.
        let mut hidraw = false;
        let drain = |hidraw: &mut bool| {
            let mut any = false;
            for event in socket.iter() {
                any = true;
                *hidraw |= event.subsystem().is_some_and(|s| s == "hidraw");
            }
            any
        };
        let settle_start = Instant::now();
        let mut changed = drain(&mut hidraw);
        while changed && settle_start.elapsed() < MAX_SETTLE {
            std::thread::sleep(SETTLE);
            changed = drain(&mut hidraw);
        }
        let now = devices::scan();
        tx.send_if_modified(|current| {
            if *current == now {
                hidraw
            } else {
                *current = now;
                true
            }
        });
        if tx.is_closed() {
            return Ok(());
        }
    }
}
