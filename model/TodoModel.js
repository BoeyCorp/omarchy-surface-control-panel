.pragma library

// The to-do list of the Whiteboard tab. Pure functions on a list of tasks
// ({id, text, done, createdMs, doneMs}); each returns a new list. The view
// saves the list to todo.json.

var MAX_TEXT = 200

// The tasks of todo.json that are usable; anything else is dropped.
function normalize(raw) {
  var list = raw && Array.isArray(raw.tasks) ? raw.tasks : (Array.isArray(raw) ? raw : [])
  var out = []
  var seen = {}
  for (var i = 0; i < list.length; i++) {
    var t = list[i]
    if (!t || typeof t !== "object") continue
    var text = String(t.text || "").trim().slice(0, MAX_TEXT)
    var id = String(t.id || "")
    if (!text || !id || seen[id]) continue
    seen[id] = true
    out.push({ id: id, text: text, done: t.done === true,
               createdMs: Number(t.createdMs) || 0, doneMs: Number(t.doneMs) || 0 })
  }
  return out
}

// A new open task goes to the top of the list. Empty text adds nothing.
function addTask(tasks, text, nowMs) {
  var clean = String(text || "").replace(/\s+/g, " ").trim().slice(0, MAX_TEXT)
  var list = normalize(tasks)
  if (!clean) return list
  var now = Number(nowMs) || Date.now()
  var id = "task-" + now
  var n = 1
  while (list.some(function(t) { return t.id === id })) id = "task-" + now + "-" + (n++)
  return [{ id: id, text: clean, done: false, createdMs: now, doneMs: 0 }].concat(list)
}

function toggleTask(tasks, id, nowMs) {
  return normalize(tasks).map(function(t) {
    if (t.id !== String(id)) return t
    var done = !t.done
    return { id: t.id, text: t.text, done: done, createdMs: t.createdMs, doneMs: done ? (Number(nowMs) || Date.now()) : 0 }
  })
}

function removeTask(tasks, id) {
  return normalize(tasks).filter(function(t) { return t.id !== String(id) })
}

function clearDone(tasks) {
  return normalize(tasks).filter(function(t) { return !t.done })
}

// Open tasks first (in their order), then the done tasks, the last done first.
function sorted(tasks) {
  var list = normalize(tasks)
  var open = list.filter(function(t) { return !t.done })
  var done = list.filter(function(t) { return t.done }).sort(function(a, b) { return b.doneMs - a.doneMs })
  return open.concat(done)
}

// "3 open • 2 done", or "No tasks".
function summary(tasks) {
  var list = normalize(tasks)
  if (list.length === 0) return "No tasks"
  var done = list.filter(function(t) { return t.done }).length
  return (list.length - done) + " open • " + done + " done"
}
