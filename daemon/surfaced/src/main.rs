//! surfaced: the background daemon for Surface accessories on Omarchy.
//!
//! Phase 1: owns the config, generates `~/.config/hypr/surface.lua`, serves the
//! socket API, and publishes connected devices. The Dial engine comes later.

mod hypr;
mod server;
mod state;
mod watch;

use anyhow::Result;
use std::sync::Arc;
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
    let listener = server::bind(&socket_path)?;
    let (events, _) = broadcast::channel(32);
    let shared = Arc::new(server::Shared {
        state: Mutex::new(state),
        events,
        devices: watch::spawn(),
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
                match state::State::load().and_then(|fresh| { *state = fresh; state.sync() }) {
                    Ok(_) => eprintln!("surfaced: config reloaded"),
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
