// Run: node --test tests/
// Loads Model.js (a QML `.pragma library` file) into a Node VM context.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../model/SurfaceModel.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const Model = vm.createContext({})
vm.runInContext(source, Model)

const plain = (value) => JSON.parse(JSON.stringify(value))

test("monitor options start with all monitors", () => {
  const options = Model.monitorOptions([{ name: "eDP-1", width: 2400, height: 1600 }, { name: "DP-1" }], "")
  assert.deepEqual(plain(options), [
    { value: "", label: "All monitors" },
    { value: "eDP-1", label: "eDP-1 (2400×1600)" },
    { value: "DP-1", label: "DP-1" },
  ])
})

test("a configured monitor that is not connected stays in the list", () => {
  const options = Model.monitorOptions([{ name: "eDP-1" }], "HDMI-A-1")
  assert.deepEqual(plain(options.at(-1)), { value: "HDMI-A-1", label: "HDMI-A-1 (not connected)" })
  assert.equal(Model.monitorOptions(null, "eDP-1").length, 2)
})

test("touch monitor options name the empty value", () => {
  const options = Model.monitorOptions([{ name: "eDP-1" }], "", "Automatic")
  assert.deepEqual(plain(options[0]), { value: "", label: "Automatic" })
})

test("accessory state uses BlueZ only and gates battery on connected > 0", () => {
  // An input device stays after the Bluetooth link sleeps: it does not count.
  const inputs = [
    { kind: "pen", name: "Surface Pen Keyboard", devnode: "/dev/input/event262" },
    { kind: "dial", name: "Surface Dial System Multi Axis", devnode: "/dev/input/event31" },
  ]
  const btConnected = [
    { name: "Surface Pen", paired: true, connected: true, batteryAvailable: true, battery: 0.22 },
    { name: "Surface Dial", paired: true, connected: false, batteryAvailable: false, battery: 0 },
    { name: "MX Master 3", paired: true, connected: true, batteryAvailable: true, battery: 0.5 },
  ]
  const pen = Model.accessoryState("pen", inputs, btConnected)
  assert.deepEqual(plain(pen), { kind: "pen", name: "Surface Pen", paired: true, awake: true, battery: 22 })
  assert.equal(Model.stateText(pen), "Connected · 22%")
  const dial = Model.accessoryState("dial", inputs, btConnected)
  assert.equal(Model.stateText(dial), "Asleep")
  assert.equal(Model.heroMeta(true, pen, dial), "Pen 22% · Dial asleep")

  // Asleep pen reporting stale batteryAvailable=true and battery=0 must NOT report 0% or trigger low battery.
  const asleepZero = Model.accessoryState("pen", inputs, [
    { name: "Surface Pen", paired: true, connected: false, batteryAvailable: true, battery: 0 },
  ])
  assert.deepEqual(plain(asleepZero), { kind: "pen", name: "Surface Pen", paired: true, awake: false, battery: -1 })
  assert.equal(Model.isLow(asleepZero, 20), false)
  assert.equal(Model.stateText(asleepZero), "Asleep")

  // Connected pen reporting 0% (uninitialized GATT reading) also stays -1.
  const connectedZero = Model.accessoryState("pen", inputs, [
    { name: "Surface Pen", paired: true, connected: true, batteryAvailable: true, battery: 0 },
  ])
  assert.equal(connectedZero.battery, -1)
  assert.equal(Model.isLow(connectedZero, 20), false)
})

test("an unpaired BlueZ record does not count", () => {
  const dial = Model.accessoryState("dial", [], [{ name: "Surface Dial", paired: false, connected: false }])
  assert.equal(Model.stateText(dial), "Not paired")
  assert.equal(Model.heroMeta(false, dial, dial), "surfaced is not running")
})

test("low battery uses the threshold", () => {
  assert.equal(Model.isLow({ battery: 20 }, 20), true)
  assert.equal(Model.isLow({ battery: 21 }, 20), false)
  assert.equal(Model.isLow({ battery: -1 }, 20), false)
})

test("button value and command come from the config", () => {
  const config = { pen: { top_button: { click: { action: "screenshot", command: "" }, hold: { action: "command", command: "rnote" } } } }
  assert.equal(Model.buttonValue(config, "click", false), "screenshot")
  assert.equal(Model.buttonValue(config, "click", true), "command")
  assert.equal(Model.buttonValue(config, "double_click", false), "none")
  assert.equal(Model.buttonValue(null, "click", false), "none")
  assert.equal(Model.buttonCommand(config, "hold"), "rnote")
})

test("action values match the daemon's ActionKind names", () => {
  const values = plain(Model.actionOptions().map((o) => o.value))
  assert.deepEqual(values, ["none", "screenshot", "region-screenshot", "omarchy-menu", "media-play-pause", "command"])
})

test("menu items start at the top and go clockwise", () => {
  const round = (p) => ({ x: Math.round(p.x), y: Math.round(p.y) })
  assert.deepEqual(round(Model.menuPoint(0, 4, 100)), { x: 0, y: -100 })
  assert.deepEqual(round(Model.menuPoint(1, 4, 100)), { x: 100, y: 0 })
  assert.deepEqual(round(Model.menuPoint(2, 4, 100)), { x: 0, y: 100 })
  assert.deepEqual(round(Model.menuPoint(0, 0, 50)), { x: 0, y: -50 })
})

test("the ring opens at the pointer and stays on the screen", () => {
  const o = (p) => plain(Model.ringOrigin(p, 300, 1920, 1080, 20))
  assert.deepEqual(o({ x: 1000, y: 500 }), { x: 850, y: 350 })
  assert.deepEqual(o({ x: 5, y: 1075 }), { x: 20, y: 760 })
  assert.deepEqual(o({ x: 1919, y: 0 }), { x: 1600, y: 20 })
  assert.deepEqual(o(null), { x: 810, y: 390 })
  assert.deepEqual(plain(Model.ringOrigin({ x: 0, y: 0 }, 300, 200, 200, 20)), { x: -50, y: -50 })
})

test("Dial mode ids match the daemon's DialMode names", () => {
  const ids = plain(Model.dialModeRows([]).map((r) => r.id))
  assert.deepEqual(ids, ["volume", "brightness", "scroll", "zoom", "workspace", "media", "undo-redo", "custom"])
})

test("Dial mode rows list the modes in use first", () => {
  const rows = plain(Model.dialModeRows(["media", "volume"]))
  assert.deepEqual(rows.slice(0, 3).map((r) => [r.id, r.enabled, r.position]), [
    ["media", true, 0],
    ["volume", true, 1],
    ["brightness", false, -1],
  ])
  assert.equal(rows.length, 8)
})

test("toggle and move Dial modes", () => {
  assert.deepEqual(plain(Model.toggleDialMode(["volume"], "zoom")), ["volume", "zoom"])
  assert.deepEqual(plain(Model.toggleDialMode(["volume", "zoom"], "volume")), ["zoom"])
  assert.equal(Model.toggleDialMode(["volume"], "volume"), null)
  assert.deepEqual(plain(Model.moveDialMode(["a", "b", "c"], "c", -1)), ["a", "c", "b"])
  assert.deepEqual(plain(Model.moveDialMode(["a", "b", "c"], "a", 1)), ["b", "a", "c"])
  assert.equal(Model.moveDialMode(["a", "b"], "a", -1), null)
  assert.equal(Model.moveDialMode(["a", "b"], "b", 1), null)
})

test("the custom mode needs a command", () => {
  assert.equal(Model.customHasCommand({ dial: { custom: { clockwise: "", counterclockwise: " ", press: "" } } }), false)
  assert.equal(Model.customHasCommand({ dial: { custom: { clockwise: "", counterclockwise: "", press: "x" } } }), true)
  assert.equal(Model.customHasCommand(null), false)
})

test("app rules: add, remove, and change the mode", () => {
  const rules = [{ class: "firefox", mode: "scroll" }]
  assert.deepEqual(plain(Model.addAppRule(rules, " gimp ", "zoom")), [...rules, { class: "gimp", mode: "zoom" }])
  assert.equal(Model.addAppRule(rules, "Firefox", "zoom"), null)
  assert.equal(Model.addAppRule(rules, "  ", "zoom"), null)
  assert.deepEqual(plain(Model.removeAppRule(rules, 0)), [])
  assert.equal(Model.removeAppRule(rules, 3), null)
  assert.deepEqual(plain(Model.setAppRuleMode(rules, 0, "media")), [{ class: "firefox", mode: "media" }])
  assert.equal(Model.setAppRuleMode(rules, 0, "scroll"), null)
  assert.equal(rules[0].mode, "scroll")
})

test("app mode status text", () => {
  assert.equal(Model.appModeText({ app_mode: "scroll", window_class: "firefox" }), "Scroll, from the rule for firefox")
  assert.equal(Model.appModeText({ app_mode: null }), "")
})

test("touch command flips one setting and names all three", () => {
  const settings = { touchscreen: true, disable_on_palm: false, disable_on_stylus: true }
  assert.deepEqual(plain(Model.touchCommand(settings, "disable_on_palm")).slice(2).join(" "),
    "set --touchscreen on --palm on --stylus on")
  assert.deepEqual(plain(Model.touchCommand(settings, "touchscreen")).slice(2).join(" "),
    "set --touchscreen off --palm off --stylus on")
  assert.equal(Model.touchCommand(settings, "touchscreen")[0], "pkexec")
  assert.equal(settings.touchscreen, true)
})

test("touch problems and exit codes", () => {
  assert.match(Model.touchProblem({ iptsd_installed: false }), /not installed/)
  assert.match(Model.touchProblem({ iptsd_installed: true, helper_installed: false, helper: "/x" }), /\/x/)
  assert.equal(Model.touchProblem({ iptsd_installed: true, helper_installed: true, iptsd_running: true }), "")
  assert.equal(Model.touchExitText(0), "")
  assert.match(Model.touchExitText(126), /canceled/)
})

test("the menu uses the full ring where it fits", () => {
  const l = plain(Model.menuLayout({ x: 1000, y: 500 }, 300, 1920, 1080, 20, 4))
  assert.deepEqual(l, { cx: 1000, cy: 500, arc: false, start: -90, step: 90, facing: -90 })
  assert.equal(Model.menuLayout(null, 300, 1920, 1080, 20, 4).arc, false)
})

test("near an edge the menu stays at the pointer and faces the screen center", () => {
  // At the right edge, only the left half of the icon circle is visible
  // (90°..270°), so 3 items fan around 180°.
  const right = Model.menuLayout({ x: 1900, y: 540 }, 300, 1920, 1080, 20, 3, 100, 20)
  assert.equal(right.arc, true)
  assert.deepEqual([right.cx, right.cy], [1900, 540])
  assert.equal(right.step, 34)
  assert.equal(Math.round(right.facing), 180)
  assert.equal(Math.round(Model.layoutAngle(right, 1)), 180)
  assert.equal(Math.round(Model.layoutAngle(right, 0)), 146)
  const p = Model.layoutPoint(right, 1, 100)
  assert.deepEqual([Math.round(p.x), Math.round(p.y)], [-100, 0])
  // At the bottom edge, the arc faces up (-90° = 270°).
  const bottom = Model.menuLayout({ x: 960, y: 1075 }, 300, 1920, 1080, 20, 1, 100, 20)
  assert.equal(Math.round(((Model.layoutAngle(bottom, 0) % 360) + 360) % 360), 270)
})

test("all 8 items stay on the screen at every edge and corner", () => {
  const w = 1920, h = 1080, r = 110, m = 24
  const spots = [[1910, 540], [10, 540], [960, 5], [960, 1075], [5, 5], [1915, 5], [5, 1075], [1915, 1075], [1700, 100]]
  for (const [x, y] of spots) {
    const l = Model.menuLayout({ x, y }, 320, w, h, 12, 8, r, m)
    for (let i = 0; i < 8; i++) {
      const p = Model.layoutPoint(l, i, r)
      const ix = l.cx + p.x, iy = l.cy + p.y
      assert.ok(ix >= m - 1 && ix <= w - m + 1 && iy >= m - 1 && iy <= h - m + 1, `item ${i} off screen for pointer ${x},${y}: ${ix},${iy}`)
    }
    if (l.arc) assert.ok(l.step >= 24 - 1e-9, `step ${l.step} too small at ${x},${y}`)
  }
})

test("visible arc of a circle at an edge", () => {
  assert.deepEqual(plain(Model.visibleArc(500, 500, 100, 1000, 1000, 0)), { start: -90, length: 360 })
  const a = Model.visibleArc(1000, 500, 100, 1000, 1000, 0)
  assert.equal(a.start, 90)
  assert.equal(a.length, 180)
})

test("daemon problem names the fix", () => {
  assert.match(Model.daemonProblem(false), /packaging/)
  assert.deepEqual(plain(Model.daemonFixCommand(true)), ["systemctl", "--user", "enable", "--now", "surfaced.service"])
  assert.deepEqual(plain(Model.daemonFixCommand(false, "/p/packaging/install-local.sh")),
    ["omarchy-launch-floating-terminal-with-presentation", "/p/packaging/install-local.sh"])
})

test("accessoryList merges UPower and BlueZ and sorts connected first", () => {
  const upower = [
    { type: 2, isLaptopBattery: true, model: "BAT1", percentage: 0.8 },
    { type: 1, model: "AC" },
    { type: 5, isPresent: true, model: "MX Master 3", nativePath: "hidpp_battery_0", percentage: 0.55 },
    { type: 5, isPresent: true, model: "Surface Arc Mouse", nativePath: "hid_battery_1", percentage: 0.4 },
  ]
  const bt = [
    { name: "Surface Pen", address: "AA", paired: true, connected: false, batteryAvailable: true, battery: 0 },
    { name: "Surface Dial", address: "BB", paired: true, connected: true, batteryAvailable: true, battery: 0.97 },
    { name: "MX Master 3", address: "CC", paired: true, connected: true, batteryAvailable: true, battery: 0.5 },
    { name: "Surface Headphones", address: "DD", paired: false, connected: false },
    { name: "Renamed Dial", address: "EE", paired: true, connected: false },
  ]
  const ids = { EE: { vendor: "045E", product: "091B" } }
  const list = Model.accessoryList(upower, bt, { "bt:BB": 1000 }, { dial: true }, ids)
  // Only Surface accessories: by name, or by a known Surface product ID.
  assert.deepEqual(plain(list.map((a) => [a.name, a.source, a.connected, a.battery])), [
    ["Surface Arc Mouse", "UPower", true, 40],
    ["Surface Dial", "Bluetooth", true, 97],
    ["Renamed Dial", "Bluetooth", false, -1],
    ["Surface Pen", "Bluetooth", false, -1],
  ])
  assert.equal(list[1].updated, 1000)
})

test("isSurfaceAccessory", () => {
  assert.equal(Model.isSurfaceAccessory("Surface Slim Pen 2", null), true)
  assert.equal(Model.isSurfaceAccessory("surface earbuds", null), true)
  assert.equal(Model.isSurfaceAccessory("Microsoft Bluetooth Mouse", null), false)
  assert.equal(Model.isSurfaceAccessory("MX Master 3", { vendor: "046D", product: "4082" }), false)
  assert.equal(Model.isSurfaceAccessory("Pen", { vendor: "045e", product: "0921" }), true)
})

test("updatedText", () => {
  assert.equal(Model.updatedText(0, 1000), "")
  assert.equal(Model.updatedText(1000, 30000), "Updated just now")
  assert.equal(Model.updatedText(0 + 1, 5 * 60000 + 1), "Updated 5 min ago")
  assert.equal(Model.updatedText(1, 3 * 3600000 + 1), "Updated 3 h ago")
})

test("pressureWidth keeps a minimum width and follows the firmness curve", () => {
  assert.equal(Model.pressureWidth(10, 0, 1), 1) // default lightest line: 10%
  assert.equal(Model.pressureWidth(8, 1, 1), 8)
  assert.equal(Model.pressureWidth(10, 0.5, 1), 5.5)
  assert.ok(Model.pressureWidth(8, 0.5, 0.6) > Model.pressureWidth(8, 0.5, 1.8))
  assert.equal(Model.pressureWidth(8, 2, 1), 8)
})

test("batteryHealth, powerProfileValue, refreshOptions", () => {
  assert.deepEqual(plain(Model.batteryHealth(45310000, 56310000)), { percent: 80, text: "80% of design capacity" })
  assert.deepEqual(plain(Model.batteryHealth(0, 10)), { percent: -1, text: "Unknown" })
  assert.equal(Model.powerProfileValue("performance/AC"), "performance")
  assert.equal(Model.powerProfileValue("low-power"), "power-saver")
  assert.equal(Model.powerProfileValue("balanced-performance"), "balanced")
  assert.equal(Model.powerProfileValue("?"), "")
  assert.deepEqual(plain(Model.refreshOptions(["2400x1600@60.00Hz", "2400x1600@120.00Hz", "1920x1080@60.00Hz"], 2400, 1600)),
    [{ value: "120.00", label: "120 Hz" }, { value: "60.00", label: "60 Hz" }])
})

test("button choices include the scratchpad preset", () => {
  const config = { pen: { top_button: { click: { action: "command", command: Model.SCRATCHPAD_COMMAND }, hold: { action: "command", command: "rnote" } } } }
  assert.equal(Model.buttonChoiceValue(config, "click", false), "preset-scratchpad")
  assert.equal(Model.buttonChoiceValue(config, "hold", false), "command")
  assert.equal(Model.buttonChoiceValue(config, "double_click", false), "none")
  assert.equal(Model.presetCommand("preset-scratchpad"), Model.SCRATCHPAD_COMMAND)
  assert.ok(Model.buttonChoices().some((c) => c.value === "preset-scratchpad"))
})

test("accessoryArt prefers the Bluetooth product ID, then the name", () => {
  assert.deepEqual(plain(Model.accessoryArt("Surface Pen", { vendor: "045e", product: "0921" })),
    { art: "pen", model: "Model 1776" })
  assert.deepEqual(plain(Model.accessoryArt("My Dial", { vendor: "045E", product: "091B" })),
    { art: "dial", model: "Model 1866" })
  assert.equal(Model.accessoryArt("Surface Slim Pen 2", null).art, "slim-pen-2")
  assert.equal(Model.accessoryArt("Surface Slim Pen", { vendor: "045E", product: "FFFF" }).art, "slim-pen")
  assert.equal(Model.accessoryArt("Surface Arc Mouse", null).art, "mouse")
  assert.equal(Model.accessoryArt("Surface Headphones 2", null).art, "headphones")
  assert.equal(Model.accessoryArt("Surface Earbuds", null).art, "earbuds")
  assert.equal(Model.accessoryArt("Open Speaker", null).art, "generic")
})

test("accessoryAddressesToQuery skips known, tried, and unpaired devices", () => {
  const bt = [
    { address: "AA", paired: true }, { address: "BB", bonded: true },
    { address: "CC", paired: true }, { address: "DD", paired: false }, { paired: true },
  ]
  assert.deepEqual(plain(Model.accessoryAddressesToQuery(bt, { AA: {} }, { BB: true })), ["CC"])
})

test("accessoryList adds the art and the model from the product IDs", () => {
  const bt = [{ name: "Surface Pen", address: "AA", paired: true, connected: true }]
  const [pen] = Model.accessoryList([], bt, null, null, { AA: { vendor: "045E", product: "0921" } })
  assert.equal(pen.art, "pen")
  assert.equal(pen.model, "Model 1776")
  assert.equal(pen.address, "AA")
})

test("deviceArt draws the Laptop Studio, else a plain laptop", () => {
  assert.equal(Model.deviceArt("Surface Laptop Studio"), "laptop-studio")
  assert.equal(Model.deviceArt("Surface Laptop Studio 2"), "laptop-studio")
  assert.equal(Model.deviceArt("Surface Laptop 5"), "laptop")
  assert.equal(Model.deviceArt(""), "laptop")
})

test("accessoryPage opens the Pen or the Dial page", () => {
  assert.equal(Model.accessoryPage("pen"), "pen")
  assert.equal(Model.accessoryPage("slim-pen-2"), "pen")
  assert.equal(Model.accessoryPage("dial"), "dial")
  assert.equal(Model.accessoryPage("mouse"), "")
})

test("accessoryState finds the Slim Pen and the Slim Pen 2", () => {
  for (const name of ["Surface Slim Pen", "Surface Slim Pen 2", "Surface Pen"]) {
    const state = Model.accessoryState("pen", [], [{ name, paired: true, connected: true, batteryAvailable: true, battery: 0.5 }])
    assert.deepEqual(plain(state), { kind: "pen", name, paired: true, awake: true, battery: 50 })
  }
  assert.equal(Model.accessoryKind("Surface Dial"), "dial")
  assert.equal(Model.accessoryKind("Surface Penguin"), "")
  assert.equal(Model.accessoryKind("Open Speaker"), "")
})

test("tiltAngle combines both axes and stays within 90 degrees", () => {
  assert.equal(Model.tiltAngle(0, 0), 0)
  assert.equal(Model.tiltAngle(30, 40), 50)
  assert.equal(Model.tiltAngle(-30, -40), 50)
  assert.equal(Model.tiltAngle(90, 90), 90)
  assert.equal(Model.tiltAngle(undefined, null), 0)
})

test("tiltWidth widens a tilted line and ignores tilt when shade is 0", () => {
  assert.equal(Model.tiltWidth(8, 0, 2), 8)
  assert.equal(Model.tiltWidth(8, 40, 2), 8)  // a writing grip: no change (default start 40)
  assert.equal(Model.tiltWidth(8, 70, 2), 24) // full shade at the default 70
  assert.equal(Model.tiltWidth(8, 85, 2), 24)
  assert.equal(Model.tiltWidth(8, 55, 2), 16) // half way: smoothstep gives half
  assert.equal(Model.tiltWidth(8, 70, 0), 8)
})

test("pressureWidth and tiltWidth take the calibration values", () => {
  assert.equal(Model.pressureWidth(10, 0, 1, 0.5), 5)
  assert.equal(Model.pressureWidth(10, 1, 1, 0.5), 10)
  assert.equal(Model.pressureWidth(50, 0, 1, 0.02), 1) // the lowest: 2%
  assert.equal(Model.tiltWidth(8, 30, 2, 30, 0), 24) // start 0, full shade at 30 degrees
  assert.equal(Model.tiltWidth(8, 15, 2, 30, 0), 16)
  assert.equal(Model.tiltWidth(8, 45, 2, 60, 50), 8)  // below the start angle
})

test("third-party Surface pens count as pens", () => {
  assert.equal(Model.accessoryKind("Pen for Surface"), "pen")
  assert.equal(Model.accessoryKind("Stylus Pen for Surface Pro"), "pen")
  assert.equal(Model.accessoryKind("Surface Headphones"), "")
  assert.equal(Model.accessoryKind("Apple Pencil"), "")
  assert.equal(Model.isSurfaceAccessory("Pen for Surface", { vendor: "05AC", product: "022C" }), true)
  assert.deepEqual(plain(Model.accessoryArt("Pen for Surface", { vendor: "05AC", product: "022C" })),
    { art: "pen", model: "Third-party pen", modelKey: "surface.thirdPartyPen" })
})

test("accessoryState picks the connected pen of two", () => {
  const bt = [
    { name: "Surface Pen", paired: true, connected: false },
    { name: "Pen for Surface", paired: true, connected: true, batteryAvailable: true, battery: 0.7 }
  ]
  const pen = Model.accessoryState("pen", [], bt)
  assert.equal(pen.name, "Pen for Surface")
  assert.equal(pen.awake, true)
  assert.equal(pen.battery, 70)
  // With no pen connected, the first paired pen, asleep (surfaced's input
  // devices do not count for pens).
  const idle = Model.accessoryState("pen", [{ kind: "pen" }],
    [{ name: "Surface Pen", paired: true }, { name: "Pen for Surface", paired: true }])
  assert.equal(idle.name, "Surface Pen")
  assert.equal(idle.awake, false)
})

test("accessoryList shows a third-party pen, and pens use the BlueZ state only", () => {
  const bt = [
    { name: "Surface Pen", address: "AA", paired: true, connected: false },
    { name: "Pen for Surface", address: "BB", paired: true, connected: false }
  ]
  const list = Model.accessoryList([], bt, null, { pen: true, dial: true }, null)
  const byName = Object.fromEntries(list.map(a => [a.name, a]))
  assert.equal(byName["Surface Pen"].connected, false)
  assert.equal(byName["Pen for Surface"].connected, false)
  assert.equal(byName["Pen for Surface"].art, "pen")
  assert.equal(Model.accessoryPage(byName["Pen for Surface"].art), "pen")
})

test("an idle pen shows Asleep and its last battery level", () => {
  const bt = [{ name: "Pen for Surface", address: "BB", paired: true, connected: false }]
  const [pen] = Model.accessoryList([], bt, { "battery:pen for surface": 100 }, null, null)
  assert.equal(pen.lastBattery, 100)
  assert.equal(Model.accessoryStatus(pen), "Asleep")
  assert.equal(Model.accessoryStatus({ battery: 80, connected: false }), "80%")
  assert.equal(Model.accessoryStatus({ battery: -1, connected: true }), "Connected")
  assert.equal(Model.accessoryList([], bt, null, null, null)[0].lastBattery, -1)
})

test("accessoryList validates seen battery values and includes lastBattery on UPower entries", () => {
  const upower = [{ type: 5, isPresent: true, model: "Surface Arc Mouse", nativePath: "hid_1", percentage: 0.45 }]
  const bt = [{ name: "Surface Pen", address: "AA", paired: true, connected: false }]
  for (const bad of [null, "", "50", NaN, Infinity, -5, undefined]) {
    const list = Model.accessoryList(upower, bt, { "battery:surface pen": bad, "battery:surface arc mouse": bad })
    const pen = list.find(a => a.name === "Surface Pen")
    const mouse = list.find(a => a.name === "Surface Arc Mouse")
    assert.equal(pen.lastBattery, -1)
    assert.equal(mouse.lastBattery, -1)
  }
  const withSeen = Model.accessoryList(upower, bt, { "battery:surface arc mouse": 45 })
  assert.equal(withSeen.find(a => a.name === "Surface Arc Mouse").lastBattery, 45)
})

test("pressureWidth handles NaN pressure and minRatio=0 clamping", () => {
  assert.equal(Model.pressureWidth(10, NaN, 1), 5.5) // fallback pressure 0.5 with default minRatio 0.1
  assert.equal(Model.pressureWidth(10, undefined, 1), 5.5)
  assert.equal(Model.pressureWidth(10, null, 1), 5.5)
  assert.equal(Model.pressureWidth(50, 0, 1, 0), 1) // minRatio 0 clamps to 0.02 (not 0.1)
  assert.equal(Model.pressureWidth(50, 0, 1, -0.5), 1)
})

test("menuLayout and visibleArc never produce a negative step on tiny screens", () => {
  const arc = Model.visibleArc(10, 10, 100, 80, 80, 20)
  assert.equal(arc.length, 0)
  const layout = Model.menuLayout({ x: 10, y: 10 }, 300, 80, 80, 20, 6, 100, 20)
  assert.ok(layout.step > 0, `expected positive step, got ${layout.step}`)
  assert.equal(layout.arc, false)
})

test("touchCommand rejects null settings and unknown keys and supports explicit value", () => {
  assert.equal(Model.touchCommand(null, "touchscreen"), null)
  assert.equal(Model.touchCommand(undefined, "touchscreen"), null)
  assert.equal(Model.touchCommand({ touchscreen: true }, "unknown_key"), null)
  assert.deepEqual(
    plain(Model.touchCommand({ touchscreen: true, disable_on_palm: false, disable_on_stylus: false }, "touchscreen", true)).slice(2).join(" "),
    "set --touchscreen on --palm off --stylus off"
  )
})

test("sanitizeText strips control characters and escapes markup", () => {
  assert.equal(Model.sanitizeText("Surface\x00 Pen\n <Pro> & Co\x7f"), "Surface Pen &lt;Pro&gt; &amp; Co")
  assert.equal(Model.sanitizeText(null), "")
})

test("text functions use the translator and fill the placeholders", () => {
  const catalog = {
    "surface.updatedMinutes": "Vor %1 Min. aktualisiert",
    "surface.heroMeta": "Stift %1 · Dial %2",
    "surface.connected": "Verbunden",
    "surface.action.screenshot": "Bildschirmfoto",
  }
  const t = (key, english) => catalog[key] || english
  assert.equal(Model.updatedText(0, 0, t), "")
  assert.equal(Model.updatedText(1, 5 * 60000 + 1, t), "Vor 5 Min. aktualisiert")
  assert.equal(Model.heroMeta(true, { paired: true, awake: true, battery: 80 }, { paired: true, awake: true, battery: -1 }, t),
    "Stift 80% · Dial connected")
  assert.equal(Model.accessoryStatus({ battery: -1, connected: true }, t), "Verbunden")
  const screenshot = Model.buttonChoices(t).find((o) => o.value === "screenshot")
  assert.equal(screenshot.label, "Bildschirmfoto")
  // Without a translator the text stays English.
  assert.equal(Model.updatedText(1, 5 * 60000 + 1), "Updated 5 min ago")
})
