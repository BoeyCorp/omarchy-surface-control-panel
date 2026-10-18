//! omarchy-surface: the command-line client for surfaced.

use anyhow::{Context, Result, bail};
use clap::{Parser, Subcommand};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::time::Duration;
use surface_core::config::{ActionKind, Config, parse_cli_value};
use surface_core::protocol::{API_VERSION, Response};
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
    /// Read the config file again, add the Hyprland hook if missing, and reload Hyprland.
    Apply,
    /// List monitors for `pen.output`.
    Monitors,
    /// Check the installation. Works without the daemon.
    Doctor,
}

const AFTER_SET: &str = "Examples:
  omarchy-surface set pen.output eDP-1
  omarchy-surface set pen.transform 1
  omarchy-surface set pen.left_handed true
  omarchy-surface set pen.active_area_size '[200, 130]'
  omarchy-surface set pen.top_button.hold.action omarchy-menu
  omarchy-surface set pen.top_button.click.command 'rnote'

Actions: none, screenshot, region-screenshot, omarchy-menu, media-play-pause, command";

fn main() {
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
            let answer = Client::connect()?.call("apply", json!({}))?;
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
        Err(_) => report(
            "OK",
            format!(
                "no config file yet, defaults in use ({})",
                config_path.display()
            ),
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

    let found = devices::scan();
    for kind in [devices::DeviceKind::Dial, devices::DeviceKind::Pen] {
        match found.iter().find(|d| d.kind == kind) {
            Some(d) => {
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
                            "{kind:?} connected, but {} is not readable; check the udev rule",
                            d.devnode
                        ),
                    );
                }
            }
            None => report(
                "WARN",
                format!("{kind:?} not connected (it sleeps when idle)"),
            ),
        }
    }

    let actions = ActionKind::ALL.map(|a| {
        serde_json::to_value(a)
            .ok()
            .and_then(|v| v.as_str().map(String::from))
            .unwrap_or_default()
    });
    println!(
        "\nomarchy-surface {VERSION}. Button actions: {}",
        actions.join(", ")
    );
    if failed {
        std::process::exit(1);
    }
    Ok(())
}
