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
use crate::tilt::{TiltGuard, TiltHandle};

/// Longest accepted request line. Stops a bad client from filling memory.
const MAX_LINE: usize = 64 * 1024;

pub struct Shared {
    pub state: Mutex<State>,
    pub events: broadcast::Sender<Event>,
    pub devices: watch::Receiver<Vec<InputDevice>>,
    pub dial: DialHandle,
    /// Clients that subscribed with `overlay: true` and can show the Dial menu.
    pub overlays: Arc<AtomicUsize>,
    /// Pen tilt, read only while a client watches (`tilt-watch`).
    pub tilt: TiltHandle,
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
    // `tilt-watch {on: true}`: the task that sends `tilt` events, and the
    // guard that keeps the reader running.
    let mut tilt: Option<(tokio::task::JoinHandle<()>, TiltGuard)> = None;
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
        let request = match check_request(&buf, greeted) {
            Ok(r) => r,
            Err(Rejected::Close(response)) => {
                send(&out_tx, &response).await;
                break;
            }
            Err(Rejected::Answer(response)) => {
                send(&out_tx, &response).await;
                continue;
            }
        };
        let id = request.id;
        let response = match request.method.as_str() {
            "hello" => {
                let (response, ok) = hello(id, &request.params);
                greeted |= ok;
                response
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
            "tilt-watch" => {
                let on = request
                    .params
                    .get("on")
                    .and_then(Value::as_bool)
                    .unwrap_or(true);
                if on && tilt.is_none() {
                    tilt = Some((spawn_tilt(&shared, out_tx.clone()), shared.tilt.watch()));
                } else if !on && let Some((task, _guard)) = tilt.take() {
                    task.abort();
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
    if let Some((task, _guard)) = tilt {
        task.abort();
    }
    drop(overlay);
    drop(out_tx);
    let _ = writer.await;
    Ok(())
}

/// Why `check_request` refused a line: answer and go on, or answer and close.
#[derive(Debug)]
enum Rejected {
    Answer(Response),
    Close(Response),
}

/// The checks before a request runs: the size limit, valid JSON, and
/// `hello` first.
fn check_request(line: &str, greeted: bool) -> std::result::Result<Request, Rejected> {
    if line.len() > MAX_LINE {
        return Err(Rejected::Close(Response::err(0, "request too long")));
    }
    let request: Request = serde_json::from_str(line.trim())
        .map_err(|e| Rejected::Answer(Response::err(0, format!("bad request: {e}"))))?;
    if !greeted && request.method != "hello" {
        return Err(Rejected::Answer(Response::err(
            request.id,
            "send `hello` first",
        )));
    }
    Ok(request)
}

/// The answer to `hello`, and true if the client speaks this API version.
fn hello(id: u64, params: &Value) -> (Response, bool) {
    let api = params.get("api").and_then(Value::as_u64);
    if api == Some(API_VERSION as u64) {
        (
            Response::ok(id, json!({ "api": API_VERSION, "version": VERSION })),
            true,
        )
    } else {
        (
            Response::err(
                id,
                format!(
                    "API mismatch: surfaced {VERSION} speaks API {API_VERSION}, client sent {api:?}; update the plugin or the daemon"
                ),
            ),
            false,
        )
    }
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

/// Forward the pen tilt to one client as `tilt` events.
fn spawn_tilt(shared: &Shared, out: mpsc::Sender<String>) -> tokio::task::JoinHandle<()> {
    let mut tilt = shared.tilt.events.subscribe();
    tokio::spawn(async move {
        loop {
            let data = match tilt.recv().await {
                Ok(data) => data,
                Err(broadcast::error::RecvError::Lagged(_)) => continue,
                Err(broadcast::error::RecvError::Closed) => break,
            };
            let event = Event {
                event: "tilt".into(),
                data,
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

#[cfg(test)]
mod tests {
    use super::*;

    fn text(response: &Response) -> String {
        serde_json::to_string(response).unwrap()
    }

    #[test]
    fn hello_must_come_first() {
        let line = r#"{"id":3,"method":"status","params":{}}"#;
        match check_request(line, false) {
            Err(Rejected::Answer(r)) => assert!(text(&r).contains("send `hello` first")),
            other => panic!("expected an answer, got {other:?}"),
        }
        assert_eq!(check_request(line, true).unwrap().method, "status");
        assert_eq!(
            check_request(r#"{"id":1,"method":"hello","params":{"api":1}}"#, false)
                .unwrap()
                .id,
            1
        );
    }

    #[test]
    fn bad_and_long_lines_are_refused() {
        assert!(matches!(
            check_request("not json\n", true),
            Err(Rejected::Answer(_))
        ));
        let long = format!(
            r#"{{"id":1,"method":"set","params":{{"value":"{}"}}}}"#,
            "x".repeat(MAX_LINE)
        );
        match check_request(&long, true) {
            Err(Rejected::Close(r)) => assert!(text(&r).contains("too long")),
            other => panic!("expected close, got {other:?}"),
        }
    }

    #[test]
    fn hello_checks_the_api_version() {
        let (ok, accepted) = hello(1, &json!({ "api": API_VERSION }));
        assert!(accepted);
        assert!(text(&ok).contains(VERSION));
        let (err, accepted) = hello(2, &json!({ "api": 999 }));
        assert!(!accepted);
        assert!(text(&err).contains("API mismatch"));
        assert!(!hello(3, &json!({})).1);
    }

    #[tokio::test]
    async fn bind_makes_a_private_socket_and_replaces_a_stale_one() {
        let dir = std::env::temp_dir().join(format!("surfaced-bind-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("test.sock");
        // A stale socket file (no listener) is removed.
        drop(std::os::unix::net::UnixListener::bind(&path).unwrap());
        let listener = bind(&path).unwrap();
        let mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        // A live socket is not taken over.
        assert!(bind(&path).is_err());
        drop(listener);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
