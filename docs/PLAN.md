# omarchy-surface: plan

An Omarchy native UI to control and configure the Microsoft Surface Dial and
the Microsoft Surface Pen. The project is published for other Omarchy users.

## 1. Scope

### Target accessories (v1)

| Accessory | Model | Link to the computer | Notes |
|---|---|---|---|
| Surface Pen | 1776 (2017) | Tip and eraser: MPP digitizer (`ithc` + `iptsd`). Top button: Bluetooth LE. | 4096 pressure levels, tilt, AAAA battery, no haptics |
| Surface Dial | 1866 | Bluetooth LE HID, `045E:091B` | Haptic feedback, 2 AAA batteries |

Other pens (Slim Pen 2, Classic Pen) and the Surface Dial on non-Surface
computers are "best effort". The Dial works on any Linux computer with
Bluetooth. The pen features need a Surface with `iptsd`.

### Out of scope (v1)

- Pressure curve. Hyprland has no setting for it. A curve needs a uinput
  re-emitter between `iptsd` and the compositor.
- Slim Pen 2 haptics. Linux has no support.
- Firmware updates for the pen or the Dial.

## 2. What "Omarchy native" means

- The UI is an `omarchy-shell` plugin (Quickshell / QML), not a separate
  GTK window.
- The UI uses the shared `qs.Ui` controls (`Panel`, `PanelHero`,
  `PanelSectionHeader`, `PanelSlider`, `Toggle`, `Dropdown`, `ButtonGroup`,
  `PanelKeyCatcher`) and the theme singletons in `qs.Commons`.
- The panel follows the active Omarchy theme and supports full keyboard
  control.
- Users install the plugin with `omarchy plugin add <repo-url>`.
- Hyprland settings go into one generated file, `~/.config/hypr/surface.lua`.
  The user's `hyprland.lua` loads it with the Omarchy optional-require
  pattern:

  ```lua
  require("default.hypr.require_optional").module("hypr.surface")
  ```

## 3. Architecture

```
┌──────────── omarchy-shell plugin "boeycorp.surface" ─────────────┐
│ bar-widget  icon + pen/Dial battery; click opens the panel       │
│ panel       tabs: Pen | Dial | Touch | Devices                   │
│ overlay     Dial radial menu (press and hold the Dial)           │
│ service     socket client, state model, IPC target "surface"     │
└───────────────────────────┬──────────────────────────────────────┘
                            │ Unix socket, JSON lines, API version handshake
┌───────────────────────────┴──────────────────────────────────────┐
│ surfaced (Rust, systemd --user)                                  │
│  • Dial: evdev read + exclusive grab, action engine              │
│  • Dial haptics: hidraw output report                            │
│  • Active window watch: Hyprland socket2 "activewindow" events   │
│  • Generates ~/.config/hypr/surface.lua, runs `hyprctl reload`   │
│  • Asks surface-iptsd-helper (pkexec) to write iptsd config      │
│  • CLI: omarchy-surface status|get|set|apply|doctor              │
└──────┬────────────────────┬──────────────────────┬───────────────┘
       ▼                    ▼                      ▼
 ~/.config/hypr/      /etc/iptsd.d/           BlueZ (D-Bus)
 surface.lua          90-omarchy-surface.conf pair, connect, battery
```

### Why a daemon

- QML cannot grab evdev devices or send hidraw reports in real time.
- The Dial must work when the panel is closed and when the shell restarts.

### Single source of truth

`~/.config/omarchy-surface/config.toml`. The daemon makes all other files
from it. The UI never edits Hyprland or iptsd files directly. Each generated
file starts with a "do not edit" header.

### Socket API

- Path: `$XDG_RUNTIME_DIR/omarchy-surface.sock`.
- Messages: one JSON object per line.
- The first message is `{"hello": {"api": 1}}`. If the API versions do not
  match, the panel shows "Update the daemon" and disables all controls.
- Requests: `get`, `set`, `apply`, `pair`, `test-haptic`.
- Events: `device` (connect, disconnect, battery), `dial` (mode change,
  rotate, press), `config` (changed on disk).

## 4. Features

### 4.1 Surface Pen 1776

| Feature | Linux mechanism | UI control |
|---|---|---|
| Map the pen to a display | `input.tablet.output` | Dropdown of monitors |
| Orientation | `tablet.transform` | ButtonGroup 0°/90°/180°/270° |
| Left-handed | `tablet.left_handed` | Toggle |
| Active area | `tablet.active_area_size`, `active_area_position` | NumberFields + preview |
| Top button: click | `SUPER + code:198` (F20) bind in `surface.lua` | Dropdown: action presets |
| Top button: double click | `SUPER + code:197` (F19) bind | Dropdown |
| Top button: hold | `SUPER + code:196` (F18) bind | Dropdown |
| Barrel button | libinput: right click by default | Toggle: right or middle click |
| Palm rejection | iptsd `DisableOnStylus`, `DisableOnPalm` | 2 Toggles |
| Battery | BlueZ `Battery1` (confirmed in phase 0) | PanelHero + bar badge |
| Pair | BlueZ. Hold the top button 5–7 s until the LED flashes white. | "Pair" button with steps |
| Test area | Pen events shown live (pressure, tilt, buttons) | Small canvas in the Pen tab |

Action presets for the top button:

- Screenshot (`omarchy-capture-screenshot`)
- Region capture (`omarchy-capture-region`)
- Open a note app (Rnote or Xournal++, if installed)
- Omarchy menu
- Media play/pause
- Custom command

### 4.2 Surface Dial

| Feature | Linux mechanism | UI control |
|---|---|---|
| Rotate actions | `surfaced` reads `REL_DIAL` and grabs the device | Mode list |
| Modes | Volume, brightness, scroll, zoom, workspace, media, undo/redo, custom | Dropdown + reorder |
| Press action | `BTN_0` short press | Dropdown per mode |
| Mode switch | Press and hold → radial overlay, turn, press to confirm | Toggle + hold time slider |
| Per-app modes (optional, off by default) | Hyprland `activewindow` events on `.socket2.sock` | Toggle + table: window class → mode |
| Sensitivity | Detents per step | PanelSlider |
| Haptics | hidraw output report | Toggle + strength slider + "Test" |
| Feedback | `omarchy-osd` for volume and brightness | Always on |
| Pair | BlueZ. Remove the bottom cover. Hold the button next to the batteries. | "Pair" button with steps |

Device match: use the vendor and product ID (`045E:091B`), not the device
name. Device names change between kernel versions.

### 4.3 Touch

| Feature | Linux mechanism | UI control |
|---|---|---|
| Map touch to a monitor | Hyprland `input.touchdevice.output` (`touch.output` in `config.toml`; empty writes `[[Auto]]`) | Dropdown |
| Touchscreen on/off | iptsd `[Touchscreen] Disable` | Toggle |
| Palm rejection | iptsd `[Touchscreen] DisableOnPalm` | Toggle |
| Off near the pen | iptsd `[Touchscreen] DisableOnStylus` | Toggle |

- The settings are in `/etc/iptsd.d/90-omarchy-surface.conf`. The file sets
  only these three keys, never device values. If all three are at the iptsd
  defaults, the helper removes the file.
- `surface-iptsd-helper` (installed to `/usr/lib/omarchy-surface/`) is the only
  root code. It takes three on/off values, writes the file, and runs
  `systemctl try-restart iptsd@*.service`.
- The panel and the CLI start the helper with `pkexec`, not `surfaced`:
  polkit asks for a password only for a caller in the login session, and a
  systemd user service is outside it. The polkit action
  `com.boeycorp.omarchy-surface.iptsd` uses `auth_admin_keep`.
- `surfaced` reports the state with the `touch` method. The file is readable
  by all users.

### 4.4 Devices

- List of paired Surface accessories with status and battery.
- Pair, connect, disconnect, forget.
- `omarchy-surface doctor` output: kernel modules, `iptsd` status, udev
  access, daemon version, plugin version.

## 5. UI

### Panel

```
╭─ Surface ───────────────────────────────────╮
│  󰏪 Surface Pen        ● Connected   87 %    │
│  󰕾 Surface Dial       ● Connected   62 %    │
├─────────────────────────────────────────────┤
│ [ Pen ]  Dial   Touch   Devices             │
├─────────────────────────────────────────────┤
│ DISPLAY                                     │
│   Map pen to        [ eDP-1          ▾ ]    │
│   Orientation       [0°][90°][180°][270°]   │
│   Left-handed                        [ ○ ]  │
│ TOP BUTTON                                  │
│   Click             [ Screenshot     ▾ ]    │
│   Double click      [ Open Rnote     ▾ ]    │
│   Hold              [ Omarchy menu   ▾ ]    │
│ PALM REJECTION                              │
│   Ignore touch near the pen          [ ● ]  │
╰─────────────────────────────────────────────╯
```

### Dial app modes

- Off by default (`dial.app_modes = false`): the modes are the same in all apps.
- If on, a window whose class has a rule in `dial.app_rules` starts in the mode
  of the rule. The class match is not case-sensitive.
- A window with no rule uses the universal mode: the last mode that the user
  chose outside a rule window.
- A choice in the ring while a rule applies changes the mode for that window
  only, until the focus changes.
- A mode change from a rule gives no haptic buzz.

### Dial radial overlay

- Press and hold the Dial (`dial.hold_ms`, default 500 ms) to open a ring of
  the modes in `dial.modes`, at the pointer. Near a screen edge, the ring
  moves inward, so that all of it stays on the screen.
- Turn to move the selection: one item for each 20° of rotation. Each detent
  gives one haptic click.
- Press the Dial to confirm. The Dial buzzes, and the new mode starts.
- Hold again, or wait 8 s, to close the ring with no change.
- `surfaced` owns the menu state and sends `dial-menu` events. The plugin
  service `DialOverlay.qml` only draws them. It subscribes with
  `overlay: true`.
- If no overlay client is connected, or `dial.menu` is false, press and hold
  goes to the next mode and shows the OSD.
- `surface.lua` turns off the Hyprland layer animation for the
  `omarchy-surface-dial` namespace, so the ring shows at once.
- Development note: the shell caches the plugin components, and its file
  watcher does not follow the plugin symlink into this repo. After a change to
  a QML or JS file, run `omarchy-restart-shell`. A plugin rescan is not
  sufficient.

### Entry points

- Bar widget click.
- `omarchy-shell surface toggle`.
- An entry in the Omarchy menu (Setup or Hardware).
- An optional keybind, off by default.

## 6. Repository layout

`omarchy plugin add` clones the repo and reads `manifest.json` at the repo
root. So the plugin files are at the root, and the daemon is in a
subdirectory.

```
omarchy-surface/
├── manifest.json            # id "boeycorp.surface"; kinds: bar-widget, service
├── Panel.qml                # bar widget and panel (Pen, Dial, Touch tabs)
├── DialOverlay.qml          # service: the Dial mode menu
├── DaemonClient.qml         # socket client
├── Model.js                 # pure functions, unit tests in test/
├── test/
├── assets/                  # icon.svg, screenshots/
├── README.md, LICENSE (MIT)
├── .github/workflows/ci.yml
├── daemon/                  # Rust workspace
│   ├── surfaced/            # daemon binary
│   ├── omarchy-surface/     # CLI binary
│   ├── surface-iptsd-helper/  # root helper, writes one file only
│   └── surface-core/        # config, protocol, Lua generator, devices
├── packaging/
│   ├── PKGBUILD             # AUR package "omarchy-surface"
│   ├── omarchy-surface.install  # post-install steps for the user
│   ├── surfaced.service     # systemd --user unit
│   ├── 70-surface-dial.rules  # udev: uaccess on Dial evdev + hidraw, uinput
│   └── com.boeycorp.omarchy-surface.policy  # polkit action for the helper
├── spike/                   # hardware test scripts (not installed)
└── docs/
```

## 7. Install flow for other users

1. Install the daemon: `omarchy-pkg-aur-add omarchy-surface`.
2. Add the plugin: `omarchy plugin add https://github.com/<org>/omarchy-surface.git --enable`.
3. Run `omarchy-surface apply`. This command:
   - enables `surfaced.service`,
   - writes `~/.config/hypr/surface.lua`,
   - adds the optional-require line to `~/.config/hypr/hyprland.lua` if the
     line is not there (with a backup).

If the plugin starts and the daemon is missing, the panel shows one
"Install" button. The button runs step 1 in a terminal. If the daemon is
installed but stopped, the button starts the service. The plugin itself never
runs sudo.

`omarchy-surface apply` starts the service with `systemctl --user enable
--now` when it cannot connect to the daemon.

## 8. Phases

| Phase | Result | Done when |
|---|---|---|
| 0. Spike | Prove each hardware path | One script shows: Dial `REL_DIAL`/`BTN_0`, a haptic pulse, pen `SUPER+F18/F19/F20`, pen battery in BlueZ, `tablet.output` in Lua |
| 1. Daemon core | `config.toml`, socket API, `surface.lua` generator, CLI | `omarchy-surface set pen.output eDP-1` changes the pen mapping |
| 2. Pen tab | Service, bar widget, panel, Pen tab | All rows in 4.1 work from the UI |
| 3. Dial engine | Modes, press actions, sensitivity, OSD, haptics | The Dial controls volume with the panel closed |
| 4. Dial UI | Dial tab, radial overlay, per-app modes | Hold the Dial → overlay → mode changes |
| 5. Touch + helper | pkexec helper, Touch tab | Palm toggles change iptsd behavior |
| 6. Publish | PKGBUILD, AUR, CI, README, screenshots, `doctor` | Clean install on a fresh Omarchy system from section 7 |

## 9. Quality and release

- CI (GitHub Actions, `.github/workflows/ci.yml`):
  - daemon: `cargo fmt --check`, `cargo clippy -D warnings`, `cargo test`
    (Arch container);
  - plugin: unit tests for `Model.js`, and a check that the `manifest.json`
    version is the same as the daemon version;
  - package: `makepkg` from the commit, then `namcap` on the PKGBUILD and the
    package.
- `qmllint` is not in CI: the plugin imports omarchy-shell modules
  (`qs.Commons`, `qs.Ui`) that exist only on an Omarchy system.
- Version rule: the plugin `manifest.json` version and the daemon version
  are the same. The socket handshake enforces the API version.
- Test without hardware: `omarchy-surface simulate rotate N | press | hold`
  sends fake Dial input to `surfaced`.
- Release: tag `vX.Y.Z` on GitHub. The PKGBUILD downloads the tag archive.
  Update `pkgver` and `sha256sums`, make `.SRCINFO` with `makepkg
  --printsrcinfo`, and push both files to the AUR repository.

## 10. Risks

1. **Hyprforge conflict.** Hyprforge also writes `input` settings. If both
   set `input.tablet`, the file loaded last wins. Write only `input.tablet`
   keys and the pen binds. Document the order.
2. **Hyprland Lua API changes.** Keep `surface.lua` small. Regenerate it on
   each daemon start.
3. **Pen battery.** Confirmed in phase 0. If a pen model gives no report,
   hide the battery value.
4. **Top button keys.** The keys can change with pen firmware. The Pen tab
   has a "Learn" button that records the next key press.
5. **No iptsd profile for Surface Laptop Studio gen 1.** Touch works now.
   The helper must not overwrite device values.
6. **Pairing agent.** Omarchy's `bt-agent.service` (`bt-agent -c
   NoInputNoOutput`) does not accept pair requests automatically. For the
   Surface Pen and the Surface Dial, it prints `Authorize this device pairing
   (yes/no)?` and waits for input on a terminal that it does not have. So the
   pairing fails. `surfaced` must register its own BlueZ agent (`org.bluez.Agent1`)
   while it pairs a device, and then release it. Report this to Omarchy upstream.
7. **Surface Dial pairing.** On 2026-10-18 the Dial connected and disconnected
   many times, and each `pair` failed with
   `org.bluez.Error.ConnectionAttemptFailed`. The pairing flow in the Devices
   tab must remove a stale device record first, and then pair while the Dial
   is in pairing mode.
8. **Plugin trust.** Third-party plugins load disabled and run unsandboxed.
   The README tells users to read the code before they enable it.
