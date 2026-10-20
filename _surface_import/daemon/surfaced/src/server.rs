//! The Unix socket server. See `surface_core::protocol` for the messages.

use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use surface_core::VERSION;
use surface_core::devices::InputDevice;
use surface_core::protocol::{API_VERSION, Event, Request, Response};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{UnixListener, UnixStream};
use tokio::sync::{Mutex, broadcast, mpsc, watch};

use crate::dial::{DialHandle, SimulatedInput};
use crate::hypr;
use crate::state::State;

/// Longest accepted request line. Stops a bad client from filling memory.
const MAX_LINE: usize = 64 * 1024;

pub struct Shared {
    pub state: Mutex<State>,
    pub events: broadcast::Sender<Event>,
    pub devices: watch::Receiver<Vec<InputDevice>>,
    pub dial: DialHandle,
    /// Clients that subscribed with `overlay: true` and can show the Dial menu.
    pub overlays: Arc<AtomicUsize>,
}

/// Counts one overlay client while it lives.
struct OverlayGuard(Arc<AtomicUsize>);

impl OverlayGuard {
    fn new(count: &Arc<AtomicUsize>) -> Self {
        count.fetch_add(1, Ordering::Relaxed);
        Self(count.clone())
    }
}

impl Drop for OverlayGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::Relaxed);
    }
}

pub fn bind(path: &Path) -> Result<UnixListener> {
    if path.exists() {
        if std::os::unix::net::UnixStream::connect(path).is_ok() {
            bail!("another surfaced is running on {}", path.display());
        }
        std::fs::remove_file(path)
            .with_context(|| format!("remove stale socket {}", path.display()))?;
    }
    let listener = UnixListener::bind(path).with_context(|| format!("bind {}", path.display()))?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    Ok(listener)
}

pub async fn serve(listener: UnixListener, shared: Arc<Shared>) {
    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                let shared = shared.clone();
                tokio::spawn(async move {
                    if let Err(e) = client(stream, shared).await {
                        eprintln!("surfaced: client: {e:#}");
                    }
                });
            }
            Err(e) => eprintln!("surfaced: accept: {e}"),
        }
    }
}

async fn client(stream: UnixStream, shared: Arc<Shared>) -> Result<()> {
    let (read, mut write) = stream.into_split();
    let (out_tx, mut out_rx) = mpsc::channel::<String>(64);
    let writer = tokio::spawn(async move {
        while let Some(line) = out_rx.recv().await {
            if write.write_all(line.as_bytes()).await.is_err() {
                break;
            }
        }
    });

    let mut lines = BufReader::new(read);
    let mut greeted = false;
    let mut subscription: Option<tokio::task::JoinHandle<()>> = None;
    let mut overlay: Option<OverlayGuard> = None;
    let mut buf = String::new();
    loop {
        buf.clear();
        let n = (&mut lines)
            .take(MAX_LINE as u64 + 1)
            .read_line(&mut buf)
            .await?;
        if n == 0 {
            break;
        }
        if buf.len() > MAX_LINE {
            send(&out_tx, &Response::err(0, "request too long")).await;
            break;
        }
        let request: Request = match serde_json::from_str(buf.trim()) {
            Ok(r) => r,
            Err(e) => {
                send(&out_tx, &Response::err(0, format!("bad request: {e}"))).await;
                continue;
            }
        };
        let id = request.id;
        if !greeted && request.method != "hello" {
            send(&out_tx, &Response::err(id, "send `hello` first")).await;
            continue;
        }
        let response = match request.method.as_str() {
            "hello" => {
                let api = request.params.get("api").and_then(Value::as_u64);
                if api == Some(API_VERSION as u64) {
                    greeted = true;
                    Response::ok(id, json!({ "api": API_VERSION, "version": VERSION }))
                } else {
                    Response::err(
                        id,
                        format!(
                            "API mismatch: surfaced {VERSION} speaks API {API_VERSION}, client sent {api:?}; update the plugin or the daemon"
                        ),
                    )
                }
            }
            "subscribe" => {
                if subscription.is_none() {
                    subscription = Some(spawn_subscription(&shared, out_tx.clone()));
                }
                if request.params.get("overlay").and_then(Value::as_bool) == Some(true)
                    && overlay.is_none()
                {
                    overlay = Some(OverlayGuard::new(&shared.overlays));
                }
                Response::ok(id, json!({}))
            }
            method => match handle(&shared, method, request.params).await {
                Ok(result) => Response::ok(id, result),
                Err(e) => Response::err(id, format!("{e:#}")),
            },
        };
        send(&out_tx, &response).await;
    }
    if let Some(task) = subscription {
        task.abort();
    }
    drop(overlay);
    drop(out_tx);
    let _ = writer.await;
    Ok(())
}

async fn handle(shared: &Shared, method: &str, params: Value) -> Result<Value> {
    match method {
        "status" => {
            let mut status = shared.state.lock().await.status();
            status["dial"] = json!(shared.dial.status());
            Ok(status)
        }
        "get" => {
            let path = params.get("path").and_then(Value::as_str).unwrap_or("");
            Ok(shared.state.lock().await.config.get_path(path)?)
        }
        "set" => {
            let path = params
                .get("path")
                .and_then(Value::as_str)
                .context("`set` needs `path`")?
                .to_string();
            let value = params
                .get("value")
                .cloned()
                .context("`set` needs `value`")?;
            let mut state = shared.state.lock().await;
            let applied = tokio::task::block_in_place(|| state.set(&path, value))?;
            shared.dial.configure(&state.config.dial);
            let config = state.config.to_value();
            let _ = shared.events.send(Event {
                event: "config".into(),
                data: config.clone(),
            });
            Ok(json!({ "config": config, "applied": applied }))
        }
        "apply" => {
            let mut state = shared.state.lock().await;
            let applied = tokio::task::block_in_place(|| state.apply())?;
            shared.dial.configure(&state.config.dial);
            let config = state.config.to_value();
            let _ = shared.events.send(Event {
                event: "config".into(),
                data: config.clone(),
            });
            Ok(json!({ "config": config, "applied": applied }))
        }
        "monitors" => Ok(serde_json::to_value(
            tokio::task::spawn_blocking(hypr::monitors).await??,
        )?),
        "dial" => Ok(json!(shared.dial.status())),
        "dial-mode" => {
            let mode = params
                .get("mode")
                .cloned()
                .context("`dial-mode` needs `mode`")?;
            let mode = serde_json::from_value(mode).context("unknown Dial mode")?;
            shared
                .dial
                .set_mode(mode)
                .await
                .map_err(anyhow::Error::msg)?;
            Ok(json!(shared.dial.status()))
        }
        "dial-input" => {
            let input = if let Some(steps) = params.get("rotate").and_then(Value::as_i64) {
                SimulatedInput::Rotate(steps.clamp(-360, 360) as i32)
            } else if let Some(down) = params.get("button").and_then(Value::as_bool) {
                SimulatedInput::Button(down)
            } else {
                bail!("`dial-input` needs `rotate` (detents) or `button` (true or false)");
            };
            shared.dial.simulate(input);
            Ok(json!({}))
        }
        "touch" => Ok(tokio::task::spawn_blocking(touch_status).await?),
        "test-haptic" => {
            shared
                .dial
                .test_haptic()
                .await
                .map_err(anyhow::Error::msg)?;
            Ok(json!({}))
        }
        other => bail!("unknown method `{other}`"),
    }
}

fn spawn_subscription(shared: &Shared, out: mpsc::Sender<String>) -> tokio::task::JoinHandle<()> {
    let mut events = shared.events.subscribe();
    let mut devices = shared.devices.clone();
    tokio::spawn(async move {
        devices.mark_changed();
        loop {
            let event = tokio::select! {
                changed = devices.changed() => {
                    if changed.is_err() { break; }
                    let list = devices.borrow_and_update().clone();
                    Event { event: "devices".into(), data: json!(list) }
                }
                event = events.recv() => match event {
                    Ok(event) => event,
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(broadcast::error::RecvError::Closed) => break,
                },
            };
            if out.send(line(&event)).await.is_err() {
                break;
            }
        }
    })
}

async fn send(out: &mpsc::Sender<String>, response: &Response) {
    let _ = out.send(line(response)).await;
}

fn line(value: &impl serde::Serialize) -> String {
    let mut text = serde_json::to_string(value).expect("messages always serialize");
    text.push('\n');
    text
}

/// The iptsd state for the Touch tab. Clients change it with the helper.
fn touch_status() -> Value {
    use surface_core::touch;
    let running = std::process::Command::new("systemctl")
        .args([
            "list-units",
            "--type=service",
            "--state=active",
            "--no-legend",
            "--plain",
            "iptsd@*",
        ])
        .output()
        .map(|o| !String::from_utf8_lossy(&o.stdout).trim().is_empty())
        .unwrap_or(false);
    json!({
        "settings": touch::TouchSettings::read(),
        "file": touch::IPTSD_FILE,
        "file_exists": std::path::Path::new(touch::IPTSD_FILE).exists(),
        "iptsd_installed": touch::iptsd_installed(),
        "iptsd_running": running,
        "helper": touch::HELPER_PATH,
        "helper_installed": touch::helper_installed(),
    })
}
