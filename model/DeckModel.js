.pragma library

// Pure JS macro deck filtering, validation, and layout helpers.

function normalizeDeck(rawDeck) {
  var deck = rawDeck && typeof rawDeck === "object" ? rawDeck : ({})
  var categories = Array.isArray(deck.categories) && deck.categories.length > 0
    ? deck.categories
    : [
        { id: "all", label: "All Shortcuts" },
        { id: "workspace", label: "Workspaces & Windows" },
        { id: "m365", label: "Microsoft 365" },
        { id: "capture", label: "Capture & Tools" }
      ]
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
      // An argv of non-empty strings only; anything else runs nothing.
      command: Array.isArray(t.command) && t.command.length > 0
        && t.command.every(function(a) { return typeof a === "string" && a.length > 0 }) ? t.command.slice() : []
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

if (typeof module !== "undefined") {
  module.exports = {
    normalizeDeck: normalizeDeck,
    filterTiles: filterTiles
  }
}
