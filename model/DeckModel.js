.pragma library

// Pure JS macro deck filtering, validation, and layout helpers.

function normalizeDeck(rawDeck) {
  var deck = rawDeck && typeof rawDeck === "object" ? rawDeck : ({})
  var defaultCategories = [
    { id: "all", label: "All Shortcuts" },
    { id: "workspace", label: "Workspaces & Windows" },
    { id: "m365", label: "Microsoft 365" },
    { id: "capture", label: "Capture & Tools" }
  ]
  var categories = []
  var seenCats = {}
  if (Array.isArray(deck.categories)) {
    for (var c = 0; c < deck.categories.length; c++) {
      var cat = deck.categories[c]
      if (!cat || typeof cat !== "object") continue
      var cid = String(cat.id || "").trim()
      var clabel = String(cat.label || "").trim()
      if (!cid || !clabel || seenCats[cid]) continue
      seenCats[cid] = true
      categories.push({ id: cid, label: clabel })
    }
  }
  if (categories.length === 0) {
    categories = defaultCategories.slice()
  } else if (!seenCats["all"]) {
    categories.unshift({ id: "all", label: "All Shortcuts" })
  }
  var rawTiles = Array.isArray(deck.tiles) ? deck.tiles : []
  var tiles = []
  for (var i = 0; i < rawTiles.length; i++) {
    var t = rawTiles[i]
    if (!t || typeof t !== "object" || !t.label) continue
    tiles.push({
      id: String(t.id || ("tile-" + i)),
      category: String(t.category || "all"),
      badge: String(t.badge || "ACT"),
      state: String(t.state || "Tap"),
      label: String(t.label),
      accent: String(t.accent || "accent"),
      action: String(t.action || ""),
      // Non-empty executable name in argv[0]; remaining args may be any string.
      command: Array.isArray(t.command) && t.command.length > 0
        && typeof t.command[0] === "string" && t.command[0].length > 0
        && t.command.every(function(a) { return typeof a === "string" }) ? t.command.slice() : []
    })
  }
  return {
    categories: categories,
    tiles: tiles
  }
}

function filterTiles(tiles, categoryId) {
  if (!Array.isArray(tiles)) return []
  var cat = String(categoryId || "all")
  if (cat === "all" || cat === "") return tiles
  var out = []
  for (var i = 0; i < tiles.length; i++) {
    if (tiles[i] && tiles[i].category === cat) out.push(tiles[i])
  }
  return out
}

// ---------- editing (the deck editor) ----------
// These work on the raw deck of deck.json ({version, categories, tiles}) and
// return a new deck. Tile fields that the editor does not know stay.

function copyDeck(rawDeck) {
  var deck = rawDeck && typeof rawDeck === "object" ? JSON.parse(JSON.stringify(rawDeck)) : ({})
  if (!Array.isArray(deck.tiles)) deck.tiles = []
  // The same ids that normalizeDeck shows for tiles without one.
  for (var i = 0; i < deck.tiles.length; i++)
    if (deck.tiles[i] && typeof deck.tiles[i] === "object" && !deck.tiles[i].id) deck.tiles[i].id = "tile-" + i
  if (!Array.isArray(deck.categories) || deck.categories.length === 0)
    deck.categories = normalizeDeck(deck).categories
  if (!deck.version) deck.version = 1
  return deck
}

function newTileId(rawDeck) {
  var used = {}
  var tiles = (rawDeck && Array.isArray(rawDeck.tiles)) ? rawDeck.tiles : []
  for (var i = 0; i < tiles.length; i++) if (tiles[i] && tiles[i].id) used[String(tiles[i].id)] = true
  var n = tiles.length + 1
  while (used["tile-" + n]) n++
  return "tile-" + n
}

// Add the tile (no id, or an unknown id) or change the tile with its id.
function saveTile(rawDeck, tile) {
  var deck = copyDeck(rawDeck)
  if (!tile || typeof tile !== "object" || Array.isArray(tile)) return deck
  var fields = JSON.parse(JSON.stringify(tile))
  var id = String(fields.id || "")
  for (var i = 0; id && i < deck.tiles.length; i++) {
    var existing = deck.tiles[i]
    if (!existing || typeof existing !== "object") continue
    if (String(existing.id) === id) {
      for (var k in fields) existing[k] = fields[k]
      if (Array.isArray(fields.command) && fields.command.length > 0) delete existing.action
      else if (typeof fields.action === "string" && fields.action.trim() !== "") delete existing.command
      return deck
    }
  }
  fields.id = id || newTileId(deck)
  if (Array.isArray(fields.command) && fields.command.length > 0) delete fields.action
  else if (typeof fields.action === "string" && fields.action.trim() !== "") delete fields.command
  deck.tiles.push(fields)
  return deck
}

function removeTile(rawDeck, id) {
  var deck = copyDeck(rawDeck)
  deck.tiles = deck.tiles.filter(function(t) { return !t || String(t.id) !== String(id) })
  return deck
}

// Move a tile one place (delta -1 or +1) among the tiles that show in
// `categoryId` ("all" = every tile). It swaps with that neighbour in the file.
function moveTile(rawDeck, id, delta, categoryId) {
  var deck = copyDeck(rawDeck)
  var d = Number(delta) || 0
  if (d === 0) return deck
  var cat = String(categoryId || "all")
  var shown = []
  for (var i = 0; i < deck.tiles.length; i++) {
    var t = deck.tiles[i]
    if (t && typeof t === "object" && (cat === "all" || String(t.category || "all") === cat)) shown.push(i)
  }
  var at = -1
  for (var j = 0; j < shown.length; j++) if (String(deck.tiles[shown[j]].id) === String(id)) at = j
  var to = at + (d < 0 ? -1 : 1)
  if (at < 0 || to < 0 || to >= shown.length) return deck
  var a = shown[at], b = shown[to]
  var tmp = deck.tiles[a]
  deck.tiles[a] = deck.tiles[b]
  deck.tiles[b] = tmp
  return deck
}

// A command line as an argv, as a shell splits it: spaces separate the
// words; "double" and 'single' quotes keep spaces; \ escapes one character.
// It runs no shell: $VARS, pipes and ~ stay as text. null if a quote is open.
function parseCommand(text) {
  var src = String(text || "")
  var out = []
  var cur = ""
  var inWord = false
  var quote = ""
  for (var i = 0; i < src.length; i++) {
    var c = src.charAt(i)
    if (quote) {
      if (c === quote) quote = ""
      else if (c === "\\" && quote === '"' && i + 1 < src.length) cur += src.charAt(++i)
      else cur += c
    } else if (c === "'" || c === '"') {
      quote = c
      inWord = true
    } else if (c === "\\" && i + 1 < src.length) {
      cur += src.charAt(++i)
      inWord = true
    } else if (/\s/.test(c)) {
      if (inWord) out.push(cur)
      cur = ""
      inWord = false
    } else {
      cur += c
      inWord = true
    }
  }
  if (quote) return null
  if (inWord) out.push(cur)
  return out
}

// The argv as one line that parseCommand reads back to the same argv.
function formatCommand(argv) {
  if (!Array.isArray(argv)) return ""
  return argv.map(function(a) {
    var s = String(a)
    if (s !== "" && /^[A-Za-z0-9_\-.,:\/=+@%]+$/.test(s)) return s
    return '"' + s.replace(/(["\\])/g, "\\$1") + '"'
  }).join(" ")
}

if (typeof module !== "undefined") {
  module.exports = {
    normalizeDeck: normalizeDeck,
    filterTiles: filterTiles,
    copyDeck: copyDeck,
    newTileId: newTileId,
    saveTile: saveTile,
    removeTile: removeTile,
    moveTile: moveTile,
    parseCommand: parseCommand,
    formatCommand: formatCommand
  }
}
