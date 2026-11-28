//! surface-iptsd-helper: the only part of omarchy-surface that runs as root.
//!
//! The Surface panel and the CLI start it with pkexec. It does two things:
//! write `/etc/iptsd.d/90-omarchy-surface.conf` from three on/off values, and
//! restart iptsd so that the change starts at once. It takes no paths, no
//! free text, and no environment values from the caller.
//!
//! Usage:
//!   surface-iptsd-helper set --touchscreen on|off --palm on|off --stylus on|off
//!   surface-iptsd-helper reset

use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};
use std::time::{SystemTime, UNIX_EPOCH};
use surface_core::touch::{IPTSD_FILE, TouchSettings};

const SYSTEMCTL: &str = "/usr/bin/systemctl";
const USAGE: &str = "usage: surface-iptsd-helper set --touchscreen on|off --palm on|off --stylus on|off\n       surface-iptsd-helper reset";

fn main() -> ExitCode {
    // Deterministic file and directory permissions regardless of caller umask.
    // SAFETY: umask has no preconditions and sets process-wide creation mask.
    unsafe { libc::umask(0o022) };
    let args: Vec<String> = std::env::args().skip(1).collect();
    let settings = match parse(&args) {
        Ok(settings) => settings,
        Err(e) => {
            eprintln!("surface-iptsd-helper: {e}\n{USAGE}");
            return ExitCode::from(2);
        }
    };
    // SAFETY: geteuid has no preconditions.
    if unsafe { libc::geteuid() } != 0 {
        eprintln!("surface-iptsd-helper: run this with pkexec");
        return ExitCode::from(1);
    }
    match apply(&settings) {
        Ok(message) => {
            println!("{message}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("surface-iptsd-helper: {e}");
            ExitCode::from(1)
        }
    }
}

/// `reset` gives the iptsd defaults. `set` needs all three values.
fn parse(args: &[String]) -> Result<TouchSettings, String> {
    match args.first().map(String::as_str) {
        Some("reset") if args.len() == 1 => Ok(TouchSettings::default()),
        Some("set") if args.len() == 7 => {
            let mut values = [None; 3];
            for pair in args[1..].as_chunks::<2>().0 {
                let slot = match pair[0].as_str() {
                    "--touchscreen" => 0,
                    "--palm" => 1,
                    "--stylus" => 2,
                    other => return Err(format!("unknown option `{other}`")),
                };
                let value = match pair[1].as_str() {
                    "on" => true,
                    "off" => false,
                    other => return Err(format!("`{other}` is not on or off")),
                };
                if values[slot].replace(value).is_some() {
                    return Err(format!("`{}` is given two times", pair[0]));
                }
            }
            match values {
                [
                    Some(touchscreen),
                    Some(disable_on_palm),
                    Some(disable_on_stylus),
                ] => Ok(TouchSettings {
                    touchscreen,
                    disable_on_palm,
                    disable_on_stylus,
                }),
                _ => Err("give --touchscreen, --palm, and --stylus".into()),
            }
        }
        _ => Err("wrong arguments".into()),
    }
}

fn apply(settings: &TouchSettings) -> Result<String, String> {
    let path = Path::new(IPTSD_FILE);
    if *settings == TouchSettings::default() {
        // The defaults need no file. Remove it, so the system stays clean.
        match fs::remove_file(path) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => return Err(format!("remove {IPTSD_FILE}: {e}")),
        }
    } else {
        write(path, &settings.render())?;
    }
    restart_iptsd()?;
    Ok(format!(
        "Touchscreen settings applied: touchscreen {}, palm rejection {}, off near the pen {}.",
        on_off(settings.touchscreen),
        on_off(settings.disable_on_palm),
        on_off(settings.disable_on_stylus)
    ))
}

/// Write through a unique temporary file in the same directory, then rename,
/// so iptsd never reads half a file.
fn write(path: &Path, content: &str) -> Result<(), String> {
    let dir = path.parent().expect("IPTSD_FILE has a directory");
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o755)
        .create(dir)
        .map_err(|e| format!("create {}: {e}", dir.display()))?;
    fs::set_permissions(dir, fs::Permissions::from_mode(0o755))
        .map_err(|e| format!("chmod {}: {e}", dir.display()))?;

    let mut tmp = PathBuf::new();
    let mut opened = None;
    for attempt in 0..16u32 {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.subsec_nanos())
            .unwrap_or(0);
        tmp = dir.join(format!(
            ".90-omarchy-surface.conf.tmp-{}-{nanos}-{attempt}",
            std::process::id()
        ));
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o644)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&tmp)
        {
            Ok(file) => {
                opened = Some(file);
                break;
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(format!("write {}: {e}", path.display())),
        }
    }
    let Some(mut file) = opened else {
        return Err(format!(
            "write {}: no free temporary file name",
            path.display()
        ));
    };
    let result = (|| {
        file.set_permissions(fs::Permissions::from_mode(0o644))?;
        file.write_all(content.as_bytes())?;
        file.sync_all()?;
        fs::rename(&tmp, path)
    })();
    result.map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("write {}: {e}", path.display())
    })
}

/// Restart the running iptsd instances. `try-restart` starts none that are
/// stopped, and systemctl matches the pattern against loaded units.
fn restart_iptsd() -> Result<(), String> {
    let status = Command::new(SYSTEMCTL)
        .args(["try-restart", "iptsd@*.service"])
        .env_clear()
        .status()
        .map_err(|e| format!("run systemctl: {e}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!(
            "the settings are saved, but `systemctl try-restart iptsd@*.service` failed: {status}"
        ))
    }
}

fn on_off(value: bool) -> &'static str {
    if value { "on" } else { "off" }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(text: &str) -> Vec<String> {
        text.split_whitespace().map(String::from).collect()
    }

    #[test]
    fn set_needs_all_three_values_in_any_order() {
        let settings = parse(&args("set --stylus on --touchscreen off --palm on")).unwrap();
        assert_eq!(
            settings,
            TouchSettings {
                touchscreen: false,
                disable_on_palm: true,
                disable_on_stylus: true
            }
        );
        assert!(parse(&args("set --palm on --stylus on")).is_err());
        assert!(parse(&args("set --palm on --palm off --stylus on")).is_err());
        assert!(parse(&args("set --palm yes --stylus on --touchscreen on")).is_err());
        assert!(parse(&args("set --file /etc/x --stylus on --touchscreen on")).is_err());
    }

    #[test]
    fn reset_and_bad_commands() {
        assert_eq!(parse(&args("reset")).unwrap(), TouchSettings::default());
        assert!(parse(&args("reset now")).is_err());
        assert!(parse(&[]).is_err());
        assert!(parse(&args("delete")).is_err());
    }

    #[test]
    fn write_sets_deterministic_permissions_and_cleans_up_tmp() {
        let dir = std::env::temp_dir().join(format!("surface-iptsd-write-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let target = dir.join("90-omarchy-surface.conf");
        write(&target, "[Touchscreen]\nDisable = true\n").unwrap();
        assert_eq!(
            fs::read_to_string(&target).unwrap(),
            "[Touchscreen]\nDisable = true\n"
        );
        assert_eq!(
            fs::metadata(&dir).unwrap().permissions().mode() & 0o777,
            0o755
        );
        assert_eq!(
            fs::metadata(&target).unwrap().permissions().mode() & 0o777,
            0o644
        );
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        fs::remove_dir_all(&dir).unwrap();
    }
}
