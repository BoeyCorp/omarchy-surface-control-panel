.pragma library

// The text functions take an optional last argument `t`: the panel's
// Translations.t(key, english). Without it, the text stays English (the tests).
// %1, %2, ... in the text take the extra arguments.
function tr(t, key, english) {
  var text = typeof t === "function" ? t(key, english) : english
  for (var i = 3; i < arguments.length; i++)
    text = String(text).split("%" + (i - 2)).join(String(arguments[i]))
  return text
}

// The to-do list of the Whiteboard tab. Pure functions on a list of tasks
// ({id, text, done, createdMs, doneMs}); each returns a new list. The view
// saves the list to todo.json.

var MAX_TEXT = 200

// The tasks of todo.json (or a plain array of tasks) that are usable; anything else is dropped.
function normalize(raw) {
  var list = Array.isArray(raw) ? raw : (raw && Array.isArray(raw.tasks) ? raw.tasks : [])
  var out = []
  var seen = {}
  for (var i = 0; i < list.length; i++) {
    var t = list[i]
    if (!t || typeof t !== "object" || Array.isArray(t)) continue
    var rawText = typeof t.text === "string" ? t.text : ""
    var rawId = (typeof t.id === "string" || (typeof t.id === "number" && isFinite(t.id))) ? String(t.id) : ""
    var text = rawText.trim().slice(0, MAX_TEXT)
    var id = rawId.trim()
    if (!text || !id || seen[id]) continue
    seen[id] = true
    var done = t.done === true
    var created = Number(t.createdMs)
    var doneAt = Number(t.doneMs)
    out.push({
      id: id,
      text: text,
      done: done,
      createdMs: (isFinite(created) && created >= 0) ? created : 0,
      doneMs: (done && isFinite(doneAt) && doneAt >= 0) ? doneAt : 0
    })
  }
  return out
}

function _validNow(nowMs) {
  var n = Number(nowMs)
  return (isFinite(n) && n > 0) ? n : Date.now()
}

// A new open task goes to the top of the list. Empty text adds nothing.
function addTask(tasks, text, nowMs) {
  var clean = String(text || "").replace(/\s+/g, " ").trim().slice(0, MAX_TEXT)
  var list = normalize(tasks)
  if (!clean) return list
  var now = _validNow(nowMs)
  var id = "task-" + now
  var n = 1
  while (list.some(function(t) { return t.id === id })) id = "task-" + now + "-" + (n++)
  return [{ id: id, text: clean, done: false, createdMs: now, doneMs: 0 }].concat(list)
}

function toggleTask(tasks, id, nowMs) {
  return normalize(tasks).map(function(t) {
    if (t.id !== String(id)) return t
    var done = !t.done
    return { id: t.id, text: t.text, done: done, createdMs: t.createdMs, doneMs: done ? _validNow(nowMs) : 0 }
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
function summary(tasks, t) {
  var list = normalize(tasks)
  if (list.length === 0) return tr(t, "todo.noTasks", "No tasks")
  var done = list.filter(function(task) { return task.done }).length
  return tr(t, "todo.summary", "%1 open • %2 done", list.length - done, done)
}
