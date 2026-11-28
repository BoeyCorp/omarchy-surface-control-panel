//! Runs Dial actions on a worker thread. A command such as
//! `omarchy-audio-output-volume` takes about 50 ms, and a fast turn gives many
//! detents in that time. So the worker merges queued rotations in the same
//! mode into one command.

use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc;
use std::time::Duration;
use surface_core::config::{Dial, DialMode};

use super::hw::Wheel;
use crate::hypr;

/// Maximum concurrent `DialMode::Custom` command threads.
const MAX_CUSTOM_CONCURRENT: usize = 4;
static ACTIVE_CUSTOM: AtomicUsize = AtomicUsize::new(0);

struct CustomGuard;

impl Drop for CustomGuard {
    fn drop(&mut self) {
        ACTIVE_CUSTOM.fetch_sub(1, Ordering::AcqRel);
    }
}

pub enum Job {
    Config(Dial),
    Rotate { mode: DialMode, steps: i32 },
    Press { mode: DialMode },
    ShowMode { mode: DialMode },
}

pub fn spawn(config: Dial) -> mpsc::Sender<Job> {
    let (tx, rx) = mpsc::channel();
    std::thread::Builder::new()
        .name("dial-actions".into())
        .spawn(move || Worker::new(config).run(&rx))
        .expect("spawn dial action thread");
    tx
}

/// Merge each run of rotations in one mode into one job.
fn merge(jobs: Vec<Job>) -> Vec<Job> {
    let mut merged: Vec<Job> = Vec::with_capacity(jobs.len());
    for job in jobs {
        if let (
            Some(Job::Rotate { mode, steps }),
            Job::Rotate {
                mode: next_mode,
                steps: next_steps,
            },
        ) = (merged.last_mut(), &job)
            && mode == next_mode
        {
            *steps = steps.saturating_add(*next_steps);
            continue;
        }
        merged.push(job);
    }
    merged
}

/// The most repeats of a command that a rotation can start.
const MAX_REPEAT: i32 = 10;
const ZOOM_STEP: f64 = 0.1;
const ZOOM_MAX: f64 = 10.0;

struct Worker {
    config: Dial,
    wheel: Option<Wheel>,
    wheel_error: bool,
}

impl Worker {
    fn new(config: Dial) -> Self {
        Self {
            config,
            wheel: None,
            wheel_error: false,
        }
    }

    fn run(mut self, rx: &mpsc::Receiver<Job>) {
        while let Ok(first) = rx.recv() {
            let mut jobs = vec![first];
            jobs.extend(rx.try_iter());
            for job in merge(jobs) {
                self.run_job(job);
            }
        }
    }

    fn run_job(&mut self, job: Job) {
        match job {
            Job::Config(config) => {
                self.config = config;
                // A config change is a new chance for /dev/uinput (for example
                // after the udev rule was installed): try the wheel again.
                self.wheel_error = false;
            }
            Job::Rotate { steps: 0, .. } => {}
            Job::Rotate { mode, steps } => self.rotate(mode, steps),
            Job::Press { mode } => self.press(mode),
            Job::ShowMode { mode } => {
                exec("omarchy-osd", &["-i", mode.icon(), "-m", mode.label()]);
            }
        }
    }

    fn rotate(&mut self, mode: DialMode, steps: i32) {
        let clockwise = steps > 0;
        let count = steps.saturating_abs();
        match mode {
            DialMode::Volume => {
                let delta = steps.saturating_mul(i32::from(self.config.volume_step));
                exec("omarchy-audio-output-volume", &[&format!("{delta:+}")]);
            }
            DialMode::Brightness => {
                let amount = count.saturating_mul(i32::from(self.config.brightness_step));
                let arg = if clockwise {
                    format!("+{amount}%")
                } else {
                    format!("{amount}%-")
                };
                exec("omarchy-brightness-display", &[&arg]);
            }
            DialMode::Scroll => {
                // Clockwise scrolls down, as on Windows.
                self.scroll(
                    steps
                        .saturating_neg()
                        .saturating_mul(i32::from(self.config.scroll_lines)),
                );
            }
            DialMode::Zoom => hypr_lua(
                "eval",
                &format!(
                    "local z = hl.get_config(\"cursor.zoom_factor\") or 1; \
                     hl.config({{ cursor = {{ zoom_factor = math.max(1, math.min({ZOOM_MAX}, z + {})) }} }})",
                    f64::from(steps) * ZOOM_STEP
                ),
            ),
            DialMode::Workspace => hypr_lua(
                "dispatch",
                &format!("hl.dsp.focus({{ workspace = \"e{steps:+}\" }})"),
            ),
            DialMode::Media => {
                let action = if clockwise { "next" } else { "previous" };
                for _ in 0..count.min(MAX_REPEAT) {
                    exec("omarchy-shell", &["media", action]);
                }
            }
            DialMode::UndoRedo => {
                let mods = if clockwise { "CTRL SHIFT" } else { "CTRL" };
                for _ in 0..count.min(MAX_REPEAT) {
                    send_shortcut(mods, "Z");
                }
            }
            DialMode::Custom => {
                let command = if clockwise {
                    &self.config.custom.clockwise
                } else {
                    &self.config.custom.counterclockwise
                };
                shell_detached(command.clone(), count.min(MAX_REPEAT));
            }
        }
    }

    fn press(&mut self, mode: DialMode) {
        match mode {
            DialMode::Volume => exec("omarchy-audio-output-volume", &["mute-toggle"]),
            DialMode::Media => exec("omarchy-shell", &["media", "playPause"]),
            DialMode::Zoom => hypr_lua("eval", "hl.config({ cursor = { zoom_factor = 1 } })"),
            DialMode::Custom => shell_detached(self.config.custom.press.clone(), 1),
            DialMode::Brightness | DialMode::Scroll | DialMode::Workspace | DialMode::UndoRedo => {}
        }
    }

    fn scroll(&mut self, clicks: i32) {
        if self.wheel.is_none() && !self.wheel_error {
            match Wheel::create() {
                Ok(wheel) => self.wheel = Some(wheel),
                Err(e) => {
                    // Report once. The udev rule gives the user access to /dev/uinput.
                    eprintln!(
                        "surfaced: dial: cannot create the scroll wheel (/dev/uinput): {e}; \
                         to turn on scroll mode, copy /usr/share/omarchy-surface/71-surface-dial-uinput.rules \
                         to /etc/udev/rules.d/"
                    );
                    self.wheel_error = true;
                }
            }
        }
        if let Some(wheel) = &mut self.wheel
            && let Err(e) = wheel.scroll(clicks)
        {
            eprintln!("surfaced: dial: scroll: {e}");
            self.wheel = None;
        }
    }
}

fn exec(program: &str, args: &[&str]) {
    let result = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    match result {
        Ok(status) if status.success() => {}
        Ok(status) => eprintln!("surfaced: dial: {program} {}: {status}", args.join(" ")),
        Err(e) => eprintln!("surfaced: dial: {program}: {e}"),
    }
}

/// Run a custom command from the config in its own thread, `repeat` times
/// in order. The action thread does not wait: a slow command (or one that
/// opens a window and stays) must not freeze the Dial. Bounded to
/// `MAX_CUSTOM_CONCURRENT` concurrent threads.
fn shell_detached(command: String, repeat: i32) {
    if command.trim().is_empty() || repeat <= 0 {
        return;
    }
    let acquired = ACTIVE_CUSTOM
        .fetch_update(Ordering::AcqRel, Ordering::Acquire, |n| {
            (n < MAX_CUSTOM_CONCURRENT).then_some(n + 1)
        })
        .is_ok();
    if !acquired {
        eprintln!(
            "surfaced: dial: custom command dropped (already {MAX_CUSTOM_CONCURRENT} running)"
        );
        return;
    }
    let guard = CustomGuard;
    let spawned = std::thread::Builder::new()
        .name("dial-custom".into())
        .spawn(move || {
            let _guard = guard;
            for _ in 0..repeat {
                exec("sh", &["-c", &command]);
            }
        });
    if let Err(e) = spawned {
        eprintln!("surfaced: dial: custom command: {e}");
    }
}

/// Send a Lua command to Hyprland: `eval <chunk>` or `dispatch <dispatcher>`.
fn hypr_lua(verb: &str, lua: &str) {
    match hypr::request(&format!("{verb} {lua}")) {
        Ok(answer) if answer.trim() == "ok" => {}
        Ok(answer) => eprintln!("surfaced: dial: Hyprland {verb}: {}", answer.trim()),
        Err(e) => eprintln!("surfaced: dial: {e:#}"),
    }
}

/// Send a key chord to the focused window. Omarchy's clipboard binds use the
/// same down/up pair, because `send_shortcut` can leave a key stuck.
fn send_shortcut(mods: &str, key: &str) {
    hypr_lua(
        "eval",
        &format!(
            "hl.dispatch(hl.dsp.send_key_state({{ mods = \"{mods}\", key = \"{key}\", state = \"down\" }})); \
             hl.timer(function() hl.dispatch(hl.dsp.send_key_state({{ mods = \"{mods}\", key = \"{key}\", state = \"up\" }})) end, \
             {{ timeout = 30, type = \"oneshot\" }})"
        ),
    );
    std::thread::sleep(Duration::from_millis(60));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn steps(jobs: &[Job]) -> Vec<(DialMode, i32)> {
        jobs.iter()
            .filter_map(|j| match j {
                Job::Rotate { mode, steps } => Some((*mode, *steps)),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn merge_sums_rotations_in_one_mode() {
        let merged = merge(vec![
            Job::Rotate {
                mode: DialMode::Volume,
                steps: 1,
            },
            Job::Rotate {
                mode: DialMode::Volume,
                steps: 2,
            },
            Job::Rotate {
                mode: DialMode::Volume,
                steps: -1,
            },
            Job::Press {
                mode: DialMode::Volume,
            },
            Job::Rotate {
                mode: DialMode::Volume,
                steps: 1,
            },
            Job::Rotate {
                mode: DialMode::Scroll,
                steps: 1,
            },
        ]);
        assert_eq!(merged.len(), 4);
        assert_eq!(
            steps(&merged),
            vec![
                (DialMode::Volume, 2),
                (DialMode::Volume, 1),
                (DialMode::Scroll, 1)
            ]
        );
    }
}
