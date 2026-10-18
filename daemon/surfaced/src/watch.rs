//! Watches udev for input devices that come and go, and publishes the list of
//! connected Surface accessories.

use std::os::fd::AsRawFd;
use std::time::Duration;
use surface_core::devices::{self, InputDevice};
use tokio::sync::watch;

/// udev makes the event node before all sysfs attributes are readable, so wait
/// a moment after the last udev event before the scan.
const SETTLE: Duration = Duration::from_millis(250);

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
        .listen()?;
    let mut fds = libc::pollfd {
        fd: socket.as_raw_fd(),
        events: libc::POLLIN,
        revents: 0,
    };
    loop {
        // SAFETY: one valid pollfd, and the socket lives for the whole loop.
        let ready = unsafe { libc::poll(&mut fds, 1, -1) };
        if ready < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err);
        }
        let mut changed = socket.iter().count() > 0;
        // Collect a burst of events (one device makes several) into one scan.
        while changed {
            std::thread::sleep(SETTLE);
            changed = socket.iter().count() > 0;
        }
        let now = devices::scan();
        tx.send_if_modified(|current| {
            if *current == now {
                false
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
