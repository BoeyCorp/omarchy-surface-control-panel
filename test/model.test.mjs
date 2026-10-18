// Run: node --test test/
// Loads Model.js (a QML `.pragma library` file) into a Node VM context.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../Model.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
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

test("accessory state combines input devices and BlueZ", () => {
  const inputs = [{ kind: "pen", name: "Surface Pen Keyboard", devnode: "/dev/input/event262" }]
  const bt = [
    { name: "Surface Pen", paired: true, connected: false, batteryAvailable: true, battery: 0.22 },
    { name: "Surface Dial", paired: true, connected: false, batteryAvailable: false, battery: 0 },
    { name: "MX Master 3", paired: true, connected: true, batteryAvailable: true, battery: 0.5 },
  ]
  const pen = Model.accessoryState("pen", inputs, bt)
  assert.deepEqual(plain(pen), { kind: "pen", name: "Surface Pen", paired: true, awake: true, battery: 22 })
  assert.equal(Model.stateText(pen), "Connected · 22%")
  const dial = Model.accessoryState("dial", inputs, bt)
  assert.equal(Model.stateText(dial), "Asleep")
  assert.equal(Model.heroMeta(true, pen, dial), "Pen 22% · Dial asleep")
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
