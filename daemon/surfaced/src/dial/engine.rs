//! The Dial state machine: the current mode, the mode menu, and what a
//! rotation or a press means. No I/O here, so the tests can feed it events and
//! a fake clock.
//!
//! Press and hold opens the mode menu (the radial overlay in the shell). In the
//! menu, a turn moves the selection and a press confirms it. A second hold, or
//! `MENU_TIMEOUT` with no input, closes the menu with no change. If no overlay
//! is available, press and hold goes to the next mode.

use std::time::{Duration, Instant};
use surface_core::config::{Dial, DialMode};

/// The menu closes after this time with no input.
pub const MENU_TIMEOUT: Duration = Duration::from_secs(8);
/// The menu moves one item for this many degrees of rotation.
const MENU_DEGREES_PER_ITEM: u16 = 20;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Output {
    /// Detents in the current mode. Positive is clockwise.
    Rotate {
        mode: DialMode,
        steps: i32,
    },
    /// A short press in the current mode.
    Press {
        mode: DialMode,
    },
    /// The mode changed. `announce` asks for an OSD; the menu does not need one.
    ModeChanged {
        mode: DialMode,
        announce: bool,
    },
    /// The menu opened, or its selection moved. `selected` indexes `modes`.
    Menu {
        selected: usize,
    },
    MenuClosed,
}

struct Menu {
    selected: usize,
    remainder: i32,
    last_input: Instant,
}

pub struct Engine {
    modes: Vec<DialMode>,
    /// The mode that the user chose, for all apps.
    universal: DialMode,
    /// The mode of the app rule for the focused window. A choice in the menu
    /// changes this, not `universal`, until the focus changes.
    app: Option<DialMode>,
    hold: Option<Duration>,
    use_menu: bool,
    detents_per_item: i32,
    pressed_at: Option<Instant>,
    hold_fired: bool,
    menu: Option<Menu>,
}

impl Engine {
    pub fn new(config: &Dial) -> Self {
        let mut engine = Self {
            modes: Vec::new(),
            universal: config.modes[0],
            app: None,
            hold: None,
            use_menu: true,
            detents_per_item: 1,
            pressed_at: None,
            hold_fired: false,
            menu: None,
        };
        engine.configure(config);
        engine
    }

    /// Take a new config. Keep the current mode if it is still in the list.
    /// An open menu closes, because its list can be out of date.
    pub fn configure(&mut self, config: &Dial) -> Vec<Output> {
        self.modes = config.modes.clone();
        self.hold = (config.hold_ms > 0).then(|| Duration::from_millis(config.hold_ms.into()));
        self.use_menu = config.menu;
        self.detents_per_item =
            (i32::from(config.detents) * i32::from(MENU_DEGREES_PER_ITEM) / 360).max(1);
        if !self.modes.contains(&self.universal) {
            self.universal = self.modes[0];
        }
        self.close_menu()
    }

    /// The mode in use now.
    pub fn mode(&self) -> DialMode {
        self.app.unwrap_or(self.universal)
    }

    pub fn app_mode(&self) -> Option<DialMode> {
        self.app
    }

    /// The focused window changed. `app` is the mode of its rule, if any.
    /// The mode can be one that is not in `modes`. An open menu closes so
    /// confirming it cannot write to the wrong app rule.
    pub fn set_app(&mut self, app: Option<DialMode>) -> Vec<Output> {
        let mut outputs = self.close_menu();
        let before = self.mode();
        self.app = app;
        let mode = self.mode();
        if mode != before {
            outputs.push(Output::ModeChanged {
                mode,
                announce: false,
            });
        }
        outputs
    }

    fn choose(&mut self, mode: DialMode) {
        match self.app {
            Some(_) => self.app = Some(mode),
            None => self.universal = mode,
        }
    }

    pub fn modes(&self) -> &[DialMode] {
        &self.modes
    }

    pub fn menu_selected(&self) -> Option<usize> {
        self.menu.as_ref().map(|m| m.selected)
    }

    pub fn set_mode(&mut self, mode: DialMode) -> Result<Vec<Output>, String> {
        if !self.modes.contains(&mode) {
            return Err(format!("`{}` is not in dial.modes", mode.label()));
        }
        let mut outputs = self.close_menu();
        if mode != self.mode() {
            self.choose(mode);
            outputs.push(Output::ModeChanged {
                mode,
                announce: true,
            });
        }
        Ok(outputs)
    }

    /// A press moves the knob a little, so ignore rotation while the button
    /// is down.
    pub fn rotate(&mut self, steps: i32, now: Instant) -> Vec<Output> {
        if steps == 0 || self.pressed_at.is_some() {
            return Vec::new();
        }
        let Some(menu) = self.menu.as_mut() else {
            return vec![Output::Rotate {
                mode: self.mode(),
                steps,
            }];
        };
        menu.last_input = now;
        menu.remainder = menu.remainder.saturating_add(steps);
        let moves = menu.remainder / self.detents_per_item;
        menu.remainder %= self.detents_per_item;
        if moves == 0 {
            return Vec::new();
        }
        let count = self.modes.len() as i64;
        menu.selected = (menu.selected as i64 + i64::from(moves)).rem_euclid(count) as usize;
        vec![Output::Menu {
            selected: menu.selected,
        }]
    }

    pub fn button(&mut self, down: bool, now: Instant) -> Vec<Output> {
        if down {
            if self.pressed_at.is_none() {
                self.pressed_at = Some(now);
                self.hold_fired = false;
                if let Some(menu) = self.menu.as_mut() {
                    menu.last_input = now;
                    menu.remainder = 0;
                }
            }
            return Vec::new();
        }
        // A hold already did its work, so its release does nothing.
        if self.pressed_at.take().is_none() || self.hold_fired {
            return Vec::new();
        }
        let Some(menu) = self.menu.take() else {
            return vec![Output::Press { mode: self.mode() }];
        };
        let mut outputs = vec![Output::MenuClosed];
        let chosen = self.modes[menu.selected];
        if chosen != self.mode() {
            self.choose(chosen);
            outputs.push(Output::ModeChanged {
                mode: chosen,
                announce: false,
            });
        }
        outputs
    }

    /// When `tick` must run next, or `None` if nothing waits on time.
    pub fn deadline(&self) -> Option<Instant> {
        let hold = match (self.pressed_at, self.hold) {
            (Some(at), Some(hold)) if !self.hold_fired => Some(at + hold),
            _ => None,
        };
        let menu = self.menu.as_ref().map(|m| m.last_input + MENU_TIMEOUT);
        match (hold, menu) {
            (Some(a), Some(b)) => Some(a.min(b)),
            (a, b) => a.or(b),
        }
    }

    /// `overlay` is true if a shell client can show the menu.
    pub fn tick(&mut self, now: Instant, overlay: bool) -> Vec<Output> {
        let hold_due = match (self.pressed_at, self.hold) {
            (Some(at), Some(hold)) => !self.hold_fired && now >= at + hold,
            _ => false,
        };
        if hold_due {
            self.hold_fired = true;
            if self.menu.is_some() {
                return self.close_menu();
            }
            if self.modes.len() < 2 {
                return Vec::new();
            }
            let index = self.index();
            if self.use_menu && overlay {
                self.menu = Some(Menu {
                    selected: index,
                    remainder: 0,
                    last_input: now,
                });
                return vec![Output::Menu { selected: index }];
            }
            let next = self.modes[(index + 1) % self.modes.len()];
            self.choose(next);
            return vec![Output::ModeChanged {
                mode: next,
                announce: true,
            }];
        }
        let idle = self
            .menu
            .as_ref()
            .is_some_and(|m| self.pressed_at.is_none() && now >= m.last_input + MENU_TIMEOUT);
        if idle {
            return self.close_menu();
        }
        Vec::new()
    }

    /// The Dial went away. Forget a press that has no release, and close the menu.
    pub fn reset(&mut self) -> Vec<Output> {
        self.pressed_at = None;
        self.hold_fired = false;
        self.close_menu()
    }

    fn index(&self) -> usize {
        self.modes
            .iter()
            .position(|m| *m == self.mode())
            .unwrap_or(0)
    }

    fn close_menu(&mut self) -> Vec<Output> {
        match self.menu.take() {
            Some(_) => vec![Output::MenuClosed],
            None => Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config(menu: bool) -> Dial {
        Dial {
            modes: vec![DialMode::Volume, DialMode::Scroll, DialMode::Media],
            hold_ms: 500,
            detents: 36,
            menu,
            ..Dial::default()
        }
    }

    fn engine() -> (Engine, Instant) {
        (Engine::new(&config(true)), Instant::now())
    }

    const MS: fn(u64) -> Duration = Duration::from_millis;

    /// Press and hold until the menu opens, then release.
    fn open_menu(e: &mut Engine, t: Instant) -> Vec<Output> {
        e.button(true, t);
        let out = e.tick(t + MS(500), true);
        assert!(e.button(false, t + MS(700)).is_empty());
        out
    }

    #[test]
    fn rotation_uses_the_current_mode() {
        let (mut e, t) = engine();
        assert_eq!(
            e.rotate(-2, t),
            vec![Output::Rotate {
                mode: DialMode::Volume,
                steps: -2
            }]
        );
        assert!(e.rotate(0, t).is_empty());
    }

    #[test]
    fn short_press_fires_on_release() {
        let (mut e, t) = engine();
        assert!(e.button(true, t).is_empty());
        assert!(e.tick(t + MS(100), true).is_empty());
        assert_eq!(
            e.button(false, t + MS(150)),
            vec![Output::Press {
                mode: DialMode::Volume
            }]
        );
        assert_eq!(e.deadline(), None);
    }

    #[test]
    fn rotation_is_ignored_while_pressed() {
        let (mut e, t) = engine();
        e.button(true, t);
        assert!(e.rotate(1, t).is_empty());
        e.button(false, t + MS(50));
        assert!(!e.rotate(1, t).is_empty());
    }

    #[test]
    fn hold_opens_the_menu_on_the_current_mode() {
        let (mut e, t) = engine();
        e.button(true, t);
        assert_eq!(e.deadline(), Some(t + MS(500)));
        assert!(e.tick(t + MS(499), true).is_empty());
        assert_eq!(
            e.tick(t + MS(500), true),
            vec![Output::Menu { selected: 0 }]
        );
        assert!(e.button(false, t + MS(900)).is_empty());
        assert_eq!(e.menu_selected(), Some(0));
        assert_eq!(e.mode(), DialMode::Volume);
    }

    #[test]
    fn menu_moves_one_item_per_20_degrees_and_wraps() {
        let (mut e, t) = engine();
        open_menu(&mut e, t);
        // 36 detents per turn: 2 detents are 20°.
        assert!(e.rotate(1, t).is_empty());
        assert_eq!(e.rotate(1, t), vec![Output::Menu { selected: 1 }]);
        assert_eq!(e.rotate(4, t), vec![Output::Menu { selected: 0 }]);
        assert_eq!(e.rotate(-2, t), vec![Output::Menu { selected: 2 }]);
    }

    #[test]
    fn press_in_the_menu_confirms_without_osd() {
        let (mut e, t) = engine();
        open_menu(&mut e, t);
        e.rotate(2, t + MS(800));
        e.button(true, t + MS(1000));
        assert_eq!(
            e.button(false, t + MS(1100)),
            vec![
                Output::MenuClosed,
                Output::ModeChanged {
                    mode: DialMode::Scroll,
                    announce: false
                }
            ]
        );
        assert_eq!(e.mode(), DialMode::Scroll);
        assert_eq!(e.menu_selected(), None);
    }

    #[test]
    fn confirm_on_the_same_mode_only_closes() {
        let (mut e, t) = engine();
        open_menu(&mut e, t);
        e.button(true, t + MS(1000));
        assert_eq!(e.button(false, t + MS(1100)), vec![Output::MenuClosed]);
    }

    #[test]
    fn hold_in_the_menu_cancels() {
        let (mut e, t) = engine();
        open_menu(&mut e, t);
        e.rotate(3, t + MS(800));
        e.button(true, t + MS(1000));
        assert_eq!(e.tick(t + MS(1500), true), vec![Output::MenuClosed]);
        assert!(e.button(false, t + MS(1600)).is_empty());
        assert_eq!(e.mode(), DialMode::Volume);
    }

    #[test]
    fn menu_closes_after_the_timeout() {
        let (mut e, t) = engine();
        open_menu(&mut e, t);
        e.rotate(3, t + MS(1000));
        assert_eq!(e.deadline(), Some(t + MS(1000) + MENU_TIMEOUT));
        assert!(e.tick(t + MS(999) + MENU_TIMEOUT, true).is_empty());
        assert_eq!(
            e.tick(t + MS(1000) + MENU_TIMEOUT, true),
            vec![Output::MenuClosed]
        );
        assert_eq!(e.mode(), DialMode::Volume);
    }

    #[test]
    fn without_overlay_hold_goes_to_the_next_mode() {
        let (mut e, t) = engine();
        e.set_mode(DialMode::Media).unwrap();
        e.button(true, t);
        assert_eq!(
            e.tick(t + MS(600), false),
            vec![Output::ModeChanged {
                mode: DialMode::Volume,
                announce: true
            }]
        );
        assert!(e.button(false, t + MS(700)).is_empty());
    }

    #[test]
    fn menu_off_in_config_cycles() {
        let mut e = Engine::new(&config(false));
        let t = Instant::now();
        e.button(true, t);
        assert!(matches!(
            e.tick(t + MS(600), true).as_slice(),
            [Output::ModeChanged {
                mode: DialMode::Scroll,
                ..
            }]
        ));
    }

    #[test]
    fn hold_off_gives_a_press() {
        let mut e = Engine::new(&Dial {
            hold_ms: 0,
            ..Dial::default()
        });
        let t = Instant::now();
        e.button(true, t);
        assert_eq!(e.deadline(), None);
        assert!(matches!(
            e.button(false, t + MS(3000)).as_slice(),
            [Output::Press { .. }]
        ));
    }

    #[test]
    fn configure_keeps_or_resets_the_mode_and_closes_the_menu() {
        let (mut e, t) = engine();
        e.set_mode(DialMode::Scroll).unwrap();
        open_menu(&mut e, t);
        let mut next = Dial {
            modes: vec![DialMode::Zoom, DialMode::Scroll],
            ..Dial::default()
        };
        assert_eq!(e.configure(&next), vec![Output::MenuClosed]);
        assert_eq!(e.mode(), DialMode::Scroll);
        next.modes = vec![DialMode::Zoom];
        assert!(e.configure(&next).is_empty());
        assert_eq!(e.mode(), DialMode::Zoom);
        assert!(e.set_mode(DialMode::Volume).is_err());
        assert_eq!(e.set_mode(DialMode::Zoom), Ok(vec![]));
    }

    #[test]
    fn reset_forgets_the_press_and_closes_the_menu() {
        let (mut e, t) = engine();
        assert!(e.button(false, t).is_empty());
        open_menu(&mut e, t);
        e.button(true, t + MS(800));
        assert_eq!(e.reset(), vec![Output::MenuClosed]);
        assert!(e.button(false, t + MS(810)).is_empty());
    }

    #[test]
    fn app_mode_overrides_and_returns_to_the_universal_mode() {
        let (mut e, _) = engine();
        assert_eq!(
            e.set_app(Some(DialMode::Zoom)),
            vec![Output::ModeChanged {
                mode: DialMode::Zoom,
                announce: false
            }]
        );
        assert!(matches!(
            e.rotate(1, Instant::now()).as_slice(),
            [Output::Rotate {
                mode: DialMode::Zoom,
                ..
            }]
        ));
        assert!(e.set_app(Some(DialMode::Zoom)).is_empty());
        assert_eq!(
            e.set_app(None),
            vec![Output::ModeChanged {
                mode: DialMode::Volume,
                announce: false
            }]
        );
        // A rule with the universal mode changes nothing.
        assert!(e.set_app(Some(DialMode::Volume)).is_empty());
    }

    #[test]
    fn a_choice_under_an_app_rule_does_not_change_the_universal_mode() {
        let (mut e, t) = engine();
        e.set_app(Some(DialMode::Scroll));
        // The menu opens on the app mode.
        assert_eq!(open_menu(&mut e, t), vec![Output::Menu { selected: 1 }]);
        e.rotate(2, t + MS(800));
        e.button(true, t + MS(1000));
        e.button(false, t + MS(1100));
        assert_eq!(e.mode(), DialMode::Media);
        assert_eq!(e.app_mode(), Some(DialMode::Media));
        e.set_app(None);
        assert_eq!(e.mode(), DialMode::Volume);
    }

    #[test]
    fn set_app_closes_an_open_menu() {
        let (mut e, t) = engine();
        open_menu(&mut e, t);
        assert_eq!(e.menu_selected(), Some(0));
        let out = e.set_app(Some(DialMode::Zoom));
        assert_eq!(
            out,
            vec![
                Output::MenuClosed,
                Output::ModeChanged {
                    mode: DialMode::Zoom,
                    announce: false,
                }
            ]
        );
        assert_eq!(e.menu_selected(), None);
        assert_eq!(e.mode(), DialMode::Zoom);
    }
}
