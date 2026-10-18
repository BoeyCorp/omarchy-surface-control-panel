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
