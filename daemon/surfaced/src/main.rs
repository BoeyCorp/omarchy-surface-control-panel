//! surfaced: the background daemon for Surface accessories on Omarchy.
//!
//! It owns the config, generates `~/.config/hypr/surface.lua`, serves the
//! socket API, publishes connected devices, runs the Dial engine, and turns
//! the pen side button into a right click.

mod dial;
mod hypr;
mod server;
mod side_button;
mod state;
mod tilt;
mod watch;

use anyhow::Result;
use std::sync::Arc;
use std::sync::atomic::AtomicUsize;
use surface_core::{VERSION, paths};
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::{Mutex, broadcast};

fn main() -> Result<()> {
    if std::env::args().any(|a| a == "--version" || a == "-V") {
        println!("surfaced {VERSION}");
        return Ok(());
    }
    // Multi-thread runtime, so `block_in_place` can run file and Hyprland calls.
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()?
        .block_on(run())
}

async fn run() -> Result<()> {
    let state = state::State::load()?;
    match state.sync() {
        Ok(applied) => {
            for warning in &applied.warnings {
                eprintln!("surfaced: {warning}");
            }
        }
        Err(e) => eprintln!("surfaced: startup sync: {e:#}"),
    }

    let socket_path = paths::socket();
    let (listener, _socket_lock) = server::bind(&socket_path)?;
    let (events, _) = broadcast::channel(32);
    let overlays = Arc::new(AtomicUsize::new(0));
    let dial = dial::spawn(&state.config.dial, events.clone(), overlays.clone())?;
    let devices = watch::spawn();
    // The Dial engine is not async, so forward device changes to it.
    let mut device_changes = devices.clone();
    let dial_devices = dial.clone();
    tokio::spawn(async move {
        while device_changes.changed().await.is_ok() {
            dial_devices.devices_changed();
        }
    });
    let dial_focus = dial.clone();
    hypr::spawn_focus_watch(move |class| dial_focus.focus_changed(class));
    let side_button = side_button::spawn(&state.config.pen);
    let shared = Arc::new(server::Shared {
        state: Mutex::new(state),
        events,
        devices,
        dial,
        overlays,
        tilt: tilt::spawn(),
        side_button,
    });
    eprintln!("surfaced {VERSION}: listening on {}", socket_path.display());

    let mut hangup = signal(SignalKind::hangup())?;
    let mut terminate = signal(SignalKind::terminate())?;
    let mut interrupt = signal(SignalKind::interrupt())?;
    let server = tokio::spawn(server::serve(listener, shared.clone()));
    loop {
        tokio::select! {
            _ = hangup.recv() => {
                // SIGHUP: read the config file again, without the hook step.
                let mut state = shared.state.lock().await;
                let reload = tokio::task::block_in_place(|| {
                    let fresh = state::State::load()?;
                    let applied = fresh.sync()?;
                    Ok::<_, anyhow::Error>((fresh, applied))
                });
                match reload {
                    Ok((fresh, applied)) => {
                        for warning in &applied.warnings {
                            eprintln!("surfaced: reload: {warning}");
                        }
                        *state = fresh;
                        shared.dial.configure(&state.config.dial);
                        shared.side_button.configure(&state.config.pen);
                        // Clients (the panel) show the file as it is now.
                        let _ = shared.events.send(surface_core::protocol::Event {
                            event: "config".into(),
                            data: state.config.to_value(),
                        });
                        eprintln!("surfaced: config reloaded");
                    }
                    Err(e) => eprintln!("surfaced: reload: {e:#}"),
                }
            }
            _ = terminate.recv() => break,
            _ = interrupt.recv() => break,
        }
    }
    server.abort();
    let _ = std::fs::remove_file(&socket_path);
    Ok(())
}
