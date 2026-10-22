//! The Dial engine. One thread owns the Dial: it waits in `poll` on the event
//! node and on a wake pipe, feeds events to the `Engine`, and sends the
//! results to the action worker. Other threads talk to it through `DialHandle`.

mod actions;
mod engine;
pub(crate) mod hw;

use serde::Serialize;
use serde_json::json;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, mpsc};
use std::time::{Duration, Instant};
use surface_core::config::{Dial, DialMode};
use surface_core::devices;
use surface_core::protocol::Event;
use tokio::sync::{broadcast, oneshot};

use engine::{Engine, Output};
use hw::{EventNode, Haptics};

/// The Dial reports this many units per turn until surfaced sets the
/// Resolution Multiplier.
const DEFAULT_RESOLUTION: i32 = 3600;
/// Tries to send the resolution report again after a failure. The report
/// fails with EIO while the Dial is busy or not awake; the Dial then keeps
/// the resolution from before, so a software divide is wrong.
/// The first CONFIGURE_RETRIES tries come every CONFIGURE_RETRY_DELAY, then
/// every CONFIGURE_SLOW_DELAY (an idle Dial sleeps). The daemon never gives
/// up: a turn wakes the Dial, and the next try works.
const CONFIGURE_RETRIES: u32 = 8;
const CONFIGURE_RETRY_DELAY: Duration = Duration::from_secs(2);
const CONFIGURE_SLOW_DELAY: Duration = Duration::from_secs(30);
/// The shortest time between two tries when a turn starts the try early.
const CONFIGURE_TURN_GAP: Duration = Duration::from_millis(500);

#[derive(Debug, Clone, Serialize)]
pub struct DialStatus {
    /// surfaced has the Dial open and grabbed.
    pub connected: bool,
    /// surfaced can send haptic and resolution reports.
    pub haptics_available: bool,
    pub mode: DialMode,
    pub modes: Vec<DialMode>,
    /// The mode from an app rule for the focused window, if one applies.
    pub app_mode: Option<DialMode>,
    /// The class of the focused window.
    pub window_class: String,
    /// Why the Dial cannot be used, for example "permission denied".
    pub error: Option<String>,
}

enum Command {
    Config(Dial),
    Devices,
    SetMode(DialMode, oneshot::Sender<Result<(), String>>),
    TestHaptic(oneshot::Sender<Result<(), String>>),
    Simulate(SimulatedInput),
    Focus(String),
}

/// A fake Dial event for tests without hardware. Rotation is in detents.
#[derive(Debug, Clone, Copy)]
pub enum SimulatedInput {
    Rotate(i32),
    Button(bool),
}

#[derive(Clone)]
pub struct DialHandle {
    tx: mpsc::Sender<Command>,
    wake: Arc<OwnedFd>,
    status: Arc<Mutex<DialStatus>>,
}

impl DialHandle {
    fn send(&self, command: Command) {
        if self.tx.send(command).is_ok() {
            // SAFETY: a valid pipe fd and a one-byte buffer. A full pipe
            // already wakes the thread, so a failed write does not matter.
            unsafe { libc::write(self.wake.as_raw_fd(), [1u8].as_ptr().cast(), 1) };
        }
    }

    pub fn configure(&self, config: &Dial) {
        self.send(Command::Config(config.clone()));
    }

    pub fn focus_changed(&self, class: String) {
        self.send(Command::Focus(class));
    }

    pub fn devices_changed(&self) {
        self.send(Command::Devices);
    }

    pub fn status(&self) -> DialStatus {
        self.status.lock().expect("dial status lock").clone()
    }

    pub async fn set_mode(&self, mode: DialMode) -> Result<(), String> {
        let (tx, rx) = oneshot::channel();
        self.send(Command::SetMode(mode, tx));
        rx.await
            .unwrap_or_else(|_| Err("the Dial engine stopped".into()))
    }

    pub fn simulate(&self, input: SimulatedInput) {
        self.send(Command::Simulate(input));
    }

    pub async fn test_haptic(&self) -> Result<(), String> {
        let (tx, rx) = oneshot::channel();
        self.send(Command::TestHaptic(tx));
        rx.await
            .unwrap_or_else(|_| Err("the Dial engine stopped".into()))
    }
}

/// `overlays` counts the connected clients that can show the mode menu.
pub fn spawn(
    config: &Dial,
    events: broadcast::Sender<Event>,
    overlays: Arc<AtomicUsize>,
) -> std::io::Result<DialHandle> {
    let mut fds = [0; 2];
    // SAFETY: `fds` has room for the two descriptors that pipe2 returns.
    if unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_NONBLOCK | libc::O_CLOEXEC) } < 0 {
        return Err(std::io::Error::last_os_error());
    }
    // SAFETY: pipe2 succeeded, so both fds are open and owned only here.
    let (read_end, write_end) =
        unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) };

    let engine = Engine::new(config);
    let status = Arc::new(Mutex::new(DialStatus {
        connected: false,
        haptics_available: false,
        mode: engine.mode(),
        modes: engine.modes().to_vec(),
        app_mode: None,
        window_class: String::new(),
        error: None,
    }));
    let (tx, rx) = mpsc::channel();
    let mut thread = DialThread {
        config: config.clone(),
        engine,
        actions: actions::spawn(config.clone()),
        rx,
        wake: read_end,
        status: status.clone(),
        events,
        overlays,
        device: None,
        error: None,
        menu_shown: false,
        menu_pointer: None,
        window_class: String::new(),
    };
    std::thread::Builder::new()
        .name("dial".into())
        .spawn(move || thread.run())?;
    Ok(DialHandle {
        tx,
        wake: Arc::new(write_end),
        status,
    })
}

/// A pending try of the resolution report.
#[derive(Clone, Copy)]
struct Retry {
    /// When to try next.
    at: Instant,
    /// When the last try failed.
    last: Instant,
    /// Failed tries so far.
    tries: u32,
}

struct OpenDial {
    path: String,
    events: EventNode,
    haptics: Option<Haptics>,
    /// Raw `REL_DIAL` units per detent: 1 after surfaced set the resolution,
    /// or more if it could not.
    units_per_detent: i32,
    remainder: i32,
    /// After a failed resolution report: when to try again, and the number
    /// of tries so far.
    configure_retry: Option<Retry>,
    /// When surfaced opened the Dial. Cleared after the first input, which
    /// logs the delay (the Dial wakes from sleep on the first turn).
    opened_at: Option<Instant>,
}

struct DialThread {
    config: Dial,
    engine: Engine,
    actions: mpsc::Sender<actions::Job>,
    rx: mpsc::Receiver<Command>,
    wake: OwnedFd,
    status: Arc<Mutex<DialStatus>>,
    events: broadcast::Sender<Event>,
    overlays: Arc<AtomicUsize>,
    device: Option<OpenDial>,
    error: Option<String>,
    /// The last `dial-menu` event said "open".
    menu_shown: bool,
    /// Where the pointer was when the menu opened.
    menu_pointer: Option<crate::hypr::Pointer>,
    window_class: String,
}

impl DialThread {
    fn run(&mut self) {
        self.connect();
        self.publish();
        loop {
            let mut fds = vec![pollfd(self.wake.as_raw_fd())];
            if let Some(device) = &self.device {
                fds.push(pollfd(device.events.fd()));
            }
            let retry_at = self
                .device
                .as_ref()
                .and_then(|d| d.configure_retry.map(|r| r.at));
            let deadline = match (self.engine.deadline(), retry_at) {
                (Some(a), Some(b)) => Some(a.min(b)),
                (a, b) => a.or(b),
            };
            let timeout = deadline.map_or(-1, |deadline| {
                let left = deadline.saturating_duration_since(Instant::now());
                // Round up, so the tick does not run 1 ms early and loop.
                left.as_millis().min(i32::MAX as u128) as i32 + 1
            });
            // SAFETY: `fds` is a valid array of pollfd for the whole call.
            let ready = unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as _, timeout) };
            if ready < 0 {
                let err = std::io::Error::last_os_error();
                if err.kind() == std::io::ErrorKind::Interrupted {
                    continue;
                }
                eprintln!("surfaced: dial: poll: {err}; the Dial engine stops");
                return;
            }
            if fds[0].revents != 0 {
                self.drain_wake();
                while let Ok(command) = self.rx.try_recv() {
                    self.command(command);
                }
            }
            if fds.get(1).is_some_and(|fd| fd.revents != 0) {
                self.read_events();
            }
            if self
                .device
                .as_ref()
                .and_then(|d| d.configure_retry)
                .is_some_and(|r| r.at <= Instant::now())
            {
                self.configure_device();
                // haptics_available may have changed: tell the clients.
                self.publish();
            }
            let overlay = self.overlays.load(Ordering::Relaxed) > 0;
            let outputs = self.engine.tick(Instant::now(), overlay);
            self.outputs(outputs);
        }
    }

    fn drain_wake(&self) {
        let mut buf = [0u8; 64];
        // SAFETY: valid fd and buffer; the pipe is non-blocking.
        while unsafe { libc::read(self.wake.as_raw_fd(), buf.as_mut_ptr().cast(), buf.len()) } > 0 {
        }
    }

    fn command(&mut self, command: Command) {
        match command {
            Command::Config(config) => {
                let old = std::mem::replace(&mut self.config, config.clone());
                let outputs = self.engine.configure(&config);
                self.outputs(outputs);
                // A mode change from a rule gives no buzz: the hand is not on the Dial.
                let _ = self.engine.set_app(config.app_mode(&self.window_class));
                let _ = self.actions.send(actions::Job::Config(config.clone()));
                if !config.enabled {
                    self.disconnect(None);
                } else if self.device.is_none() {
                    self.connect();
                } else if old.detents != config.detents || old.haptics != config.haptics {
                    self.configure_device();
                }
                self.publish();
            }
            Command::Devices => {
                let current = devices::dial_nodes().map(|nodes| nodes.event);
                if self
                    .device
                    .as_ref()
                    .is_some_and(|d| Some(&d.path) != current.as_ref())
                {
                    self.disconnect(None);
                }
                if self.device.is_none() {
                    self.connect();
                } else {
                    self.open_late_haptics();
                }
                self.publish();
            }
            Command::SetMode(mode, reply) => {
                let result = self
                    .engine
                    .set_mode(mode)
                    .map(|outputs| self.outputs(outputs));
                let _ = reply.send(result);
            }
            Command::TestHaptic(reply) => {
                let result = match self.device.as_mut() {
                    Some(OpenDial {
                        haptics: Some(haptics),
                        ..
                    }) => haptics.buzz(2).map_err(|e| format!("haptic report: {e}")),
                    Some(_) => Err("cannot open the Dial hidraw node".into()),
                    None => Err("the Dial is not connected".into()),
                };
                let _ = reply.send(result);
            }
            Command::Focus(class) => {
                let _ = self.engine.set_app(self.config.app_mode(&class));
                self.window_class = class;
                self.publish();
            }
            Command::Simulate(input) => {
                let now = Instant::now();
                let outputs = match input {
                    SimulatedInput::Rotate(steps) => self.engine.rotate(steps, now),
                    SimulatedInput::Button(down) => self.engine.button(down, now),
                };
                self.outputs(outputs);
            }
        }
    }

    fn connect(&mut self) {
        if !self.config.enabled || self.device.is_some() {
            return;
        }
        let Some(nodes) = devices::dial_nodes() else {
            self.error = None;
            return;
        };
        let events = match EventNode::open(&nodes.event) {
            Ok(events) => events,
            Err(e) => {
                self.error = Some(access_error(&nodes.event, &e));
                eprintln!(
                    "surfaced: dial: {}",
                    self.error.as_deref().unwrap_or_default()
                );
                return;
            }
        };
        let haptics = match nodes.hidraw.as_deref().map(Haptics::open) {
            Some(Ok(haptics)) => Some(haptics),
            Some(Err(e)) => {
                eprintln!(
                    "surfaced: dial: {}",
                    access_error(nodes.hidraw.as_deref().unwrap_or_default(), &e)
                );
                None
            }
            None => None,
        };
        let opened_at = Instant::now();
        self.error = None;
        self.device = Some(OpenDial {
            path: nodes.event.clone(),
            events,
            haptics,
            units_per_detent: 1,
            remainder: 0,
            configure_retry: None,
            opened_at: Some(opened_at),
        });
        self.configure_device();
        eprintln!(
            "surfaced: dial: connected on {} (setup {} ms)",
            nodes.event,
            opened_at.elapsed().as_millis()
        );
    }

    /// The hidraw node can appear just after the event node. If the Dial was
    /// opened without it, open it now.
    fn open_late_haptics(&mut self) {
        if self.device.as_ref().is_none_or(|d| d.haptics.is_some()) {
            return;
        }
        let Some(hidraw) = devices::dial_nodes().and_then(|n| n.hidraw) else {
            return;
        };
        match Haptics::open(&hidraw) {
            Ok(haptics) => {
                if let Some(device) = self.device.as_mut() {
                    device.haptics = Some(haptics);
                }
                self.configure_device();
            }
            Err(e) => eprintln!("surfaced: dial: {}", access_error(&hidraw, &e)),
        }
    }

    /// Set detents per turn and the detent click. If the report fails, divide
    /// the raw units in software, and the Dial gives no detent clicks.
    fn configure_device(&mut self) {
        let Some(device) = self.device.as_mut() else {
            return;
        };
        let detents = self.config.detents;
        let result = match device.haptics.as_mut() {
            Some(haptics) => haptics.configure(detents, self.config.haptics),
            None => Err(std::io::ErrorKind::NotFound.into()),
        };
        device.remainder = 0;
        let tries = device.configure_retry.map_or(0, |r| r.tries);
        device.configure_retry = None;
        device.units_per_detent = match result {
            Ok(()) => {
                if tries > 0 {
                    eprintln!("surfaced: dial: resolution report sent (try {})", tries + 1);
                }
                1
            }
            Err(e) => {
                if device.haptics.is_some() {
                    let now = Instant::now();
                    let delay = if tries < CONFIGURE_RETRIES {
                        CONFIGURE_RETRY_DELAY
                    } else {
                        CONFIGURE_SLOW_DELAY
                    };
                    // Log the first tries, then one line in 20, not one per try.
                    if tries < CONFIGURE_RETRIES || tries % 20 == 0 {
                        eprintln!(
                            "surfaced: dial: resolution report: {e}; trying again in {} s",
                            delay.as_secs()
                        );
                    }
                    device.configure_retry = Some(Retry {
                        at: now + delay,
                        last: now,
                        tries: tries + 1,
                    });
                }
                (DEFAULT_RESOLUTION / i32::from(detents)).max(1)
            }
        };
    }

    fn disconnect(&mut self, error: Option<String>) {
        if let Some(device) = self.device.take() {
            eprintln!("surfaced: dial: disconnected from {}", device.path);
        }
        let outputs = self.engine.reset();
        self.outputs(outputs);
        self.error = error;
    }

    fn read_events(&mut self) {
        let Some(device) = self.device.as_mut() else {
            return;
        };
        let events = match device.events.read() {
            Ok(events) => events,
            // ENODEV or EOF: the Dial went to sleep or was disconnected.
            Err(_) => {
                self.disconnect(None);
                self.publish();
                return;
            }
        };
        let now = Instant::now();
        if !events.is_empty()
            && let Some(opened_at) = device.opened_at.take()
        {
            eprintln!(
                "surfaced: dial: first input {} ms after connect",
                now.duration_since(opened_at).as_millis()
            );
        }
        let mut outputs = Vec::new();
        let mut turned = false;
        for event in events {
            match (event.kind, event.code) {
                (hw::EV_REL, hw::REL_DIAL) => {
                    turned = true;
                    device.remainder += event.value;
                    let steps = device.remainder / device.units_per_detent;
                    device.remainder %= device.units_per_detent;
                    outputs.extend(self.engine.rotate(steps, now));
                }
                (hw::EV_KEY, hw::BTN_0) => {
                    if event.value != 0 {
                        // Start a press from rest, so jitter does not add up.
                        device.remainder = 0;
                    }
                    outputs.extend(self.engine.button(event.value != 0, now));
                }
                _ => {}
            }
        }
        self.outputs(outputs);
        // A turn shows that the Dial is awake: a good time for a retry.
        // Not sooner than CONFIGURE_TURN_GAP after the last try: a turn sends
        // many events, and each one must not use up a try.
        if turned
            && let Some(device) = self.device.as_mut()
            && let Some(retry) = device.configure_retry.as_mut()
        {
            let now = Instant::now();
            if now >= retry.last + CONFIGURE_TURN_GAP && now < retry.at {
                retry.at = now;
            }
        }
    }

    fn outputs(&mut self, outputs: Vec<Output>) {
        for output in outputs {
            self.output(output);
        }
    }

    fn output(&mut self, output: Output) {
        let job = match output {
            Output::Rotate { mode, steps } => actions::Job::Rotate { mode, steps },
            Output::Press { mode } => actions::Job::Press { mode },
            Output::ModeChanged { mode, announce } => {
                self.buzz();
                self.publish();
                if !announce {
                    return;
                }
                actions::Job::ShowMode { mode }
            }
            Output::Menu { .. } | Output::MenuClosed => {
                // A buzz when the menu opens. Each move already gives a
                // detent click.
                if matches!(output, Output::Menu { .. }) && !self.menu_shown {
                    self.buzz();
                    // Open the ring at the pointer. Without Hyprland, the
                    // overlay uses the center of the focused monitor.
                    self.menu_pointer = crate::hypr::pointer().ok();
                }
                self.menu_shown = matches!(output, Output::Menu { .. });
                self.publish_menu();
                return;
            }
        };
        let _ = self.actions.send(job);
    }

    fn buzz(&mut self) {
        if self.config.haptics
            && let Some(haptics) = self.device.as_mut().and_then(|d| d.haptics.as_mut())
        {
            let _ = haptics.buzz(1);
        }
    }

    /// The `dial-menu` event: the overlay shows `modes` and highlights
    /// `selected`. `open` false hides it.
    fn publish_menu(&self) {
        let modes: Vec<_> = self
            .engine
            .modes()
            .iter()
            .map(|m| json!({ "id": m, "label": m.label(), "icon": m.icon() }))
            .collect();
        let selected = self.engine.menu_selected();
        let _ = self.events.send(Event {
            event: "dial-menu".into(),
            data: json!({
                "open": selected.is_some(),
                "selected": selected.unwrap_or(0),
                "mode": self.engine.mode(),
                "modes": modes,
                "pointer": self.menu_pointer,
            }),
        });
    }

    fn publish(&self) {
        let status = DialStatus {
            connected: self.device.is_some(),
            haptics_available: self
                .device
                .as_ref()
                .is_some_and(|d| d.units_per_detent == 1),
            mode: self.engine.mode(),
            modes: self.engine.modes().to_vec(),
            app_mode: self.engine.app_mode(),
            window_class: self.window_class.clone(),
            error: self.error.clone(),
        };
        let mut current = self.status.lock().expect("dial status lock");
        let changed = json!(*current) != json!(status);
        *current = status.clone();
        drop(current);
        if changed {
            let _ = self.events.send(Event {
                event: "dial".into(),
                data: json!(status),
            });
        }
    }
}

fn pollfd(fd: RawFd) -> libc::pollfd {
    libc::pollfd {
        fd,
        events: libc::POLLIN,
        revents: 0,
    }
}

fn access_error(path: &str, error: &std::io::Error) -> String {
    if error.kind() == std::io::ErrorKind::PermissionDenied {
        format!("cannot open {path}: permission denied; install 70-surface-dial.rules")
    } else {
        format!("cannot open {path}: {error}")
    }
}
