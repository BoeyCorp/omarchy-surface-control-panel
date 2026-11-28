//! omarchy-surface: the command-line client for surfaced.

use anyhow::{Context, Result, anyhow, bail};
use clap::{Parser, Subcommand};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::time::Duration;
use surface_core::config::{ActionKind, Config, DialMode, parse_cli_value};
use surface_core::protocol::{API_VERSION, Response};
use surface_core::touch::{self, TouchSettings};
use surface_core::{VERSION, devices, hook, paths};

#[derive(Parser)]
#[command(
    name = "omarchy-surface",
    version,
    about = "Control Microsoft Surface accessories on Omarchy"
)]
struct Cli {
    /// Print raw JSON answers.
    #[arg(long, global = true)]
    json: bool,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Show the daemon, the hook, and connected accessories.
    Status,
    /// Show one setting (for example `pen.output`), or all settings.
    Get { path: Option<String> },
    /// Change one setting and apply it. VALUE is JSON, or plain text.
    #[command(after_help = AFTER_SET)]
    Set { path: String, value: String },
    /// Enable surfaced if it does not run, read the config file again, add the
    /// Hyprland hook if missing, and reload Hyprland.
    Apply,
    /// List monitors for `pen.output` and `touch.output`.
    Monitors,
    /// Show the Dial state, or change the Dial mode (for example `scroll`).
    Dial { mode: Option<String> },
    /// Send a haptic pulse to the Dial.
    Haptic,
    /// Show the touchscreen settings, or change one with pkexec:
    /// `touch touchscreen|palm|stylus on|off`, or `touch reset`.
    Touch {
        key: Option<String>,
        value: Option<String>,
    },
    /// Send fake Dial input, for tests without a Dial:
    /// `rotate N` (detents, negative is counterclockwise), `press`, or `hold`.
    #[command(hide = true)]
    Simulate {
        input: String,
        #[arg(allow_hyphen_values = true)]
        steps: Option<i32>,
    },
    /// Check the installation. Works without the daemon.
    Doctor,
}

const SERVICE: &str = "surfaced.service";
const PKEXEC: &str = "/usr/bin/pkexec";
const POLKIT_POLICY: &str = "/usr/share/polkit-1/actions/com.boeycorp.omarchy-surface.policy";

const AFTER_SET: &str = "Examples:
  omarchy-surface set pen.output eDP-1
  omarchy-surface set touch.output eDP-1
  omarchy-surface set pen.transform 1
  omarchy-surface set pen.left_handed true
  omarchy-surface set pen.active_area_size '[200, 130]'
  omarchy-surface set pen.top_button.hold.action omarchy-menu
  omarchy-surface set pen.top_button.click.command 'rnote'

Actions: none, screenshot, region-screenshot, omarchy-menu, media-play-pause, command";

fn main() {
    // Exit quietly when the reader closes the pipe (`omarchy-surface status | head`),
    // as other command-line tools do. Rust ignores SIGPIPE by default.
    // SAFETY: no other threads exist yet, and SIG_DFL is a valid handler.
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_DFL);
    }
    let cli = Cli::parse();
    if let Err(e) = run(&cli) {
        eprintln!("omarchy-surface: {e:#}");
        std::process::exit(1);
    }
}

fn run(cli: &Cli) -> Result<()> {
    match &cli.command {
        Command::Doctor => doctor(),
        Command::Status => {
            let status = Client::connect()?.call("status", json!({}))?;
            if cli.json {
                return print_json(&status);
            }
            println!(
                "surfaced     {} (API {})",
                status["version"].as_str().unwrap_or("?"),
                status["api"]
            );
            println!(
                "config       {}",
                status["config_path"].as_str().unwrap_or("?")
            );
            println!(
                "surface.lua  {}",
                status["surface_lua"].as_str().unwrap_or("?")
            );
            println!(
                "hook         {}",
                if status["hook_installed"] == true {
                    "installed"
                } else {
                    "missing (run `omarchy-surface apply`)"
                }
            );
            println!(
                "hyprland     {}",
                if status["hyprland"] == true {
                    "connected"
                } else {
                    "not reachable"
                }
            );
            print_dial(&status["dial"]);
            print_devices(
                status["devices"]
                    .as_array()
                    .map(Vec::as_slice)
                    .unwrap_or_default(),
            );
            Ok(())
        }
        Command::Get { path } => {
            let value =
                Client::connect()?.call("get", json!({ "path": path.as_deref().unwrap_or("") }))?;
            match value {
                Value::String(s) if !cli.json => println!("{s}"),
                Value::Bool(_) | Value::Number(_) if !cli.json => println!("{value}"),
                other => print_json(&other)?,
            }
            Ok(())
        }
        Command::Set { path, value } => {
            let answer = Client::connect()?.call(
                "set",
                json!({ "path": path, "value": parse_cli_value(value) }),
            )?;
            report_applied(cli, &answer)
        }
        Command::Apply => {
            // A fresh install has no running daemon yet: enable the service.
            let mut client = match Client::connect() {
                Ok(client) => client,
                Err(_) => start_daemon(cli.json)?,
            };
            let answer = client.call("apply", json!({}))?;
            report_applied(cli, &answer)
        }
        Command::Monitors => {
            let list = Client::connect()?.call("monitors", json!({}))?;
            if cli.json {
                return print_json(&list);
            }
            for m in list.as_array().into_iter().flatten() {
                println!(
                    "{:<8} {}x{}  {}",
                    m["name"].as_str().unwrap_or("?"),
                    m["width"],
                    m["height"],
                    m["description"].as_str().unwrap_or("")
                );
            }
            Ok(())
        }
        Command::Dial { mode } => {
            let mut client = Client::connect()?;
            let status = match mode {
                Some(mode) => client.call("dial-mode", json!({ "mode": mode }))?,
                None => client.call("dial", json!({}))?,
            };
            if cli.json {
                return print_json(&status);
            }
            print_dial(&status);
            Ok(())
        }
        Command::Simulate { input, steps } => {
            let mut client = Client::connect()?;
            match (input.as_str(), steps) {
                ("rotate", Some(steps)) => {
                    client.call("dial-input", json!({ "rotate": steps }))?;
                }
                ("press", None) => {
                    client.call("dial-input", json!({ "button": true }))?;
                    client.call("dial-input", json!({ "button": false }))?;
                }
                ("hold", None) => {
                    let hold = client.call("get", json!({ "path": "dial.hold_ms" }))?;
                    client.call("dial-input", json!({ "button": true }))?;
                    std::thread::sleep(Duration::from_millis(hold.as_u64().unwrap_or(500) + 200));
                    client.call("dial-input", json!({ "button": false }))?;
                }
                _ => bail!("use `simulate rotate N`, `simulate press`, or `simulate hold`"),
            }
            Ok(())
        }
        Command::Touch { key, value } => touch(cli, key.as_deref(), value.as_deref()),
        Command::Haptic => {
            let answer = Client::connect()?.call("test-haptic", json!({}))?;
            if cli.json {
                return print_json(&answer);
            }
            println!("Sent a haptic pulse.");
            Ok(())
        }
    }
}

/// Works without the daemon: the settings file is readable by everyone.
fn touch(cli: &Cli, key: Option<&str>, value: Option<&str>) -> Result<()> {
    let current = TouchSettings::read();
    let next = match (key, value) {
        (None, None) => {
            if cli.json {
                return print_json(&json!(current));
            }
            let on = |b: bool| if b { "on" } else { "off" };
            println!("touchscreen  {}", on(current.touchscreen));
            println!(
                "palm         {} (ignore touch while a palm is on the screen)",
                on(current.disable_on_palm)
            );
            println!(
                "stylus       {} (ignore touch while the pen is near)",
                on(current.disable_on_stylus)
            );
            if !touch::iptsd_installed() {
                println!("\niptsd is not installed, so these settings have no effect.");
            }
            return Ok(());
        }
        (Some("reset"), None) => TouchSettings::default(),
        (Some(key), Some(value)) => {
            let value = match value {
                "on" | "true" => true,
                "off" | "false" => false,
                _ => bail!("use on or off, not `{value}`"),
            };
            let mut next = current;
            match key {
                "touchscreen" => next.touchscreen = value,
                "palm" => next.disable_on_palm = value,
                "stylus" => next.disable_on_stylus = value,
                _ => bail!("unknown setting `{key}`; use touchscreen, palm, or stylus"),
            }
            next
        }
        _ => bail!("use `touch`, `touch reset`, or `touch touchscreen|palm|stylus on|off`"),
    };
    if !touch::helper_installed() {
        bail!("{} is not installed", touch::HELPER_PATH);
    }
    let mut cmd = std::process::Command::new(PKEXEC);
    cmd.arg(touch::HELPER_PATH).args(touch::helper_args(&next));
    if cli.json {
        // Keep stdout clean for JSON while preserving stdin/stderr for polkit.
        cmd.stdout(std::process::Stdio::null());
    }
    let status = cmd.status().context("run pkexec")?;
    match status.code() {
        Some(0) => {
            if cli.json {
                return print_json(&json!(next));
            }
            Ok(())
        }
        Some(126) | Some(127) => {
            bail!("not authorized (the password prompt was canceled or failed)")
        }
        _ => bail!("surface-iptsd-helper failed: {status}"),
    }
}

fn print_dial(dial: &Value) {
    let modes: Vec<&str> = dial["modes"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect();
    let state = if dial["connected"] == true {
        if dial["haptics_available"] == true {
            "connected"
        } else {
            "connected, no haptics"
        }
    } else {
        "not connected"
    };
    println!(
        "dial         {state}, mode {} (modes: {})",
        dial["mode"].as_str().unwrap_or("?"),
        modes.join(", ")
    );
    if let Some(error) = dial["error"].as_str() {
        println!("             {error}");
    }
}

fn report_applied(cli: &Cli, answer: &Value) -> Result<()> {
    if cli.json {
        return print_json(answer);
    }
    let applied = &answer["applied"];
    if applied["hook_added"] == true {
        println!("Added the hook to {}", paths::hyprland_lua().display());
        if let Some(backup) = applied["backup"].as_str() {
            println!("Backup: {backup}");
        }
    }
    match (
        applied["written"] == true || applied["hook_added"] == true,
        applied["reloaded"] == true,
    ) {
        (false, _) => println!("Saved. Hyprland needs no change."),
        (true, true) => println!("Applied. Hyprland reloaded."),
        (true, false) => println!("Saved, but Hyprland did not reload."),
    }
    for warning in applied["warnings"].as_array().into_iter().flatten() {
        eprintln!("warning: {}", warning.as_str().unwrap_or_default());
    }
    Ok(())
}

fn print_devices(list: &[Value]) {
    if list.is_empty() {
        println!("devices      none connected (press a button to wake the Pen or turn the Dial)");
    }
    for (i, d) in list.iter().enumerate() {
        let label = if i == 0 { "devices" } else { "" };
        println!(
            "{label:<12} {:<5} {}  {}",
            d["kind"].as_str().unwrap_or("?"),
            d["devnode"].as_str().unwrap_or("?"),
            d["name"].as_str().unwrap_or("")
        );
    }
}

/// Enable and start `surfaced.service`, then connect to the daemon.
fn start_daemon(json: bool) -> Result<Client> {
    let mut cmd = std::process::Command::new("systemctl");
    cmd.args(["--user", "enable", "--now", SERVICE]);
    if json {
        cmd.stdout(std::process::Stdio::null());
    }
    let status = cmd.status().context("cannot run systemctl")?;
    if !status.success() {
        bail!(
            "`systemctl --user enable --now {SERVICE}` failed. Is the omarchy-surface package installed?"
        );
    }
    if json {
        eprintln!("Enabled and started {SERVICE}");
    } else {
        println!("Enabled and started {SERVICE}");
    }
    let mut last = None;
    for _ in 0..20 {
        match Client::connect() {
            Ok(client) => return Ok(client),
            Err(e) => last = Some(e),
        }
        std::thread::sleep(Duration::from_millis(150));
    }
    Err(last.unwrap_or_else(|| anyhow!("no answer"))).context(format!(
        "surfaced did not start; see `journalctl --user -u {SERVICE}`"
    ))
}

fn print_json(value: &Value) -> Result<()> {
    println!("{}", serde_json::to_string_pretty(value)?);
    Ok(())
}

struct Client {
    reader: BufReader<UnixStream>,
    writer: UnixStream,
    next_id: u64,
}

impl Client {
    fn connect() -> Result<Self> {
        let path = paths::socket();
        let stream = UnixStream::connect(&path).with_context(|| {
            format!(
                "surfaced is not running ({}). Start it: systemctl --user start surfaced",
                path.display()
            )
        })?;
        stream.set_read_timeout(Some(Duration::from_secs(15)))?;
        let mut client = Self {
            reader: BufReader::new(stream.try_clone()?),
            writer: stream,
            next_id: 1,
        };
        client.call("hello", json!({ "api": API_VERSION }))?;
        Ok(client)
    }

    fn call(&mut self, method: &str, params: Value) -> Result<Value> {
        let id = self.next_id;
        self.next_id += 1;
        let mut line =
            serde_json::to_string(&json!({ "id": id, "method": method, "params": params }))?;
        line.push('\n');
        self.writer.write_all(line.as_bytes())?;
        loop {
            let mut answer = String::new();
            if self.reader.read_line(&mut answer)? == 0 {
                bail!("surfaced closed the connection");
            }
            let value: Value = serde_json::from_str(&answer).context("bad answer from surfaced")?;
            if value.get("event").is_some() {
                continue;
            }
            let response: Response = serde_json::from_value(value)?;
            if response.id != id {
                continue;
            }
            if let Some(error) = response.error {
                bail!("{error}");
            }
            return Ok(response.result.unwrap_or(Value::Null));
        }
    }
}

/// Local checks. Each line is OK, WARN, or FAIL.
fn doctor() -> Result<()> {
    let mut failed = false;
    let mut report = |level: &str, text: String| {
        if level == "FAIL" {
            failed = true;
        }
        println!("{level:<5} {text}");
    };

    match Client::connect().and_then(|mut c| c.call("status", json!({}))) {
        Ok(s) => report(
            "OK",
            format!(
                "surfaced {} is running",
                s["version"].as_str().unwrap_or("?")
            ),
        ),
        Err(e) => report("FAIL", format!("{e:#}")),
    }

    let config_path = paths::config_file();
    match std::fs::read_to_string(&config_path) {
        Ok(text) => match Config::from_toml(&text) {
            Ok(_) => report("OK", format!("config is valid: {}", config_path.display())),
            Err(e) => report("FAIL", format!("config: {e}")),
        },
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => report(
            "OK",
            format!(
                "no config file yet, defaults in use ({})",
                config_path.display()
            ),
        ),
        Err(e) => report(
            "FAIL",
            format!("cannot read {}: {e}", config_path.display()),
        ),
    }

    let lua = paths::surface_lua();
    if lua.exists() {
        report("OK", format!("generated file exists: {}", lua.display()));
    } else {
        report(
            "WARN",
            format!("{} is missing; run `omarchy-surface apply`", lua.display()),
        );
    }

    match std::fs::read_to_string(paths::hyprland_lua()) {
        Ok(c) if hook::has_hook(&c) => report("OK", "hyprland.lua loads surface.lua".into()),
        Ok(_) => report(
            "WARN",
            "hyprland.lua does not load surface.lua; run `omarchy-surface apply`".into(),
        ),
        Err(e) => report(
            "FAIL",
            format!("cannot read {}: {e}", paths::hyprland_lua().display()),
        ),
    }

    match paths::UDEV_RULE_LOCATIONS
        .iter()
        .find(|p| Path::new(p).exists())
    {
        Some(p) => report("OK", format!("udev rule installed: {p}")),
        None => report(
            "FAIL",
            "udev rule 70-surface-dial.rules is not installed; the Dial will not work".into(),
        ),
    }

    let enabled = std::process::Command::new("systemctl")
        .args(["--user", "is-enabled", "--quiet", SERVICE])
        .status()
        .is_ok_and(|s| s.success());
    if enabled {
        report("OK", format!("{SERVICE} is enabled"));
    } else {
        report(
            "WARN",
            format!("{SERVICE} is not enabled; run `omarchy-surface apply`"),
        );
    }

    match (touch::iptsd_installed(), touch::helper_installed()) {
        (false, _) => report(
            "WARN",
            "iptsd is not installed; the touchscreen settings are not available".into(),
        ),
        (true, false) => report(
            "WARN",
            format!(
                "{} is missing; reinstall omarchy-surface",
                touch::HELPER_PATH
            ),
        ),
        (true, true) if !Path::new(POLKIT_POLICY).exists() => report(
            "WARN",
            format!("{POLKIT_POLICY} is missing; reinstall omarchy-surface"),
        ),
        (true, true) => report(
            "OK",
            "iptsd and the touchscreen helper are installed".into(),
        ),
    }

    let found = devices::scan();
    for kind in [devices::DeviceKind::Dial, devices::DeviceKind::Pen] {
        let matching: Vec<_> = found.iter().filter(|d| d.kind == kind).collect();
        if matching.is_empty() {
            report(
                "WARN",
                format!("{kind:?} not connected (it sleeps when idle)"),
            );
            continue;
        }
        for d in matching {
            let access = std::fs::OpenOptions::new()
                .read(true)
                .open(&d.devnode)
                .is_ok();
            if access {
                report(
                    "OK",
                    format!("{kind:?} connected: {} ({})", d.devnode, d.name),
                );
            } else {
                report(
                    "WARN",
                    format!(
                        "{kind:?} connected, but {} is not readable; check 70-surface-dial.rules",
                        d.devnode
                    ),
                );
            }
        }
    }

    if let Some(hidraw) = devices::dial_nodes().and_then(|n| n.hidraw) {
        let access = std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .open(&hidraw)
            .is_ok();
        if access {
            report(
                "OK",
                format!("Dial hidraw accessible: {hidraw} (haptics and detents)"),
            );
        } else {
            report(
                "WARN",
                format!(
                    "Dial hidraw {hidraw} is not readable/writable (haptics and detents will not work); \
                     check 70-surface-dial.rules"
                ),
            );
        }
    }

    let styluses = devices::stylus_nodes();
    if styluses.is_empty() {
        if touch::iptsd_installed() {
            report(
                "WARN",
                "IPTSD Virtual Stylus event node not found (is iptsd running?)".into(),
            );
        }
    } else {
        for node in styluses {
            if std::fs::OpenOptions::new().read(true).open(&node).is_ok() {
                report(
                    "OK",
                    format!(
                        "IPTSD Virtual Stylus readable: {} (pen tilt and side button)",
                        node.display()
                    ),
                );
            } else {
                report(
                    "WARN",
                    format!(
                        "IPTSD Virtual Stylus {} is not readable; check 70-surface-dial.rules",
                        node.display()
                    ),
                );
            }
        }
    }

    match std::fs::OpenOptions::new().write(true).open("/dev/uinput") {
        Ok(_) => report(
            "OK",
            "/dev/uinput is writable (Dial scroll mode and Pen side-button right-click)".into(),
        ),
        Err(e) => report(
            "WARN",
            format!(
                "/dev/uinput: {e}; Dial scroll mode and Pen side-button right-click will not work. \
                 To turn them on, copy /usr/share/omarchy-surface/71-surface-dial-uinput.rules to /etc/udev/rules.d/"
            ),
        ),
    }

    let actions = ActionKind::ALL.map(|a| {
        serde_json::to_value(a)
            .ok()
            .and_then(|v| v.as_str().map(String::from))
            .unwrap_or_default()
    });
    let modes = DialMode::ALL.map(|m| {
        serde_json::to_value(m)
            .ok()
            .and_then(|v| v.as_str().map(String::from))
            .unwrap_or_default()
    });
    println!(
        "\nomarchy-surface {VERSION}. Button actions: {}. Dial modes: {}.",
        actions.join(", "),
        modes.join(", ")
    );
    if failed {
        std::process::exit(1);
    }
    Ok(())
}
