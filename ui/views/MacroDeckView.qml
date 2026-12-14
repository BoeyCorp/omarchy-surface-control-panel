import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../components"
import "../../model/DeckModel.js" as DeckModel

Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var deckData: ({})
  property var systemService: null
  property var calendarService: null
  property var agentService: null
  property string selectedCategory: "all"
  // Edit mode: a tap on a tile opens the editor, and "+ New tile" shows.
  // A long press opens the editor in both modes.
  property bool editing: false
  // The edited deck. The panel saves it to deck.json.
  signal deckEdited(var deck)
  signal focusRestoreRequested()

  readonly property var normalized: DeckModel.normalizeDeck(root.deckData)
  readonly property var categories: normalized.categories
  readonly property var visibleTiles: DeckModel.filterTiles(normalized.tiles, root.selectedCategory)

  // The raw deck.json tile with this id (the editor keeps unknown fields).
  function rawTile(id) {
    var tiles = (root.deckData && Array.isArray(root.deckData.tiles)) ? root.deckData.tiles : []
    for (var i = 0; i < tiles.length; i++) if (tiles[i] && String(tiles[i].id) === String(id)) return tiles[i]
    // A tile without an id in the file gets "tile-<index>" from normalizeDeck.
    var m = /^tile-(\d+)$/.exec(String(id))
    return m && tiles[Number(m[1])] ? Object.assign({ id: String(id) }, tiles[Number(m[1])]) : null
  }

  function editTile(tile) {
    editor.open(tile ? root.rawTile(tile.id) : null)
  }

  function triggerTile(tile) {
    if (!tile) return
    if (tile.action === "outlook-show" && root.calendarService) {
      root.calendarService.openOutlookInbox()
      return
    }
    if (tile.action === "outlook-calendar" && root.calendarService) {
      root.calendarService.openOutlookCalendar()
      return
    }
    if (tile.action === "outlook-compose" && root.calendarService) {
      root.calendarService.composeEmail()
      return
    }
    if (tile.action === "teams-toggle" && root.calendarService) {
      root.calendarService.openTeamsApp()
      return
    }
    if ((tile.action === "agent-hub" || tile.action === "open-agent-hub") && root.agentService) {
      root.agentService.openAgentHub()
      return
    }
    if (Array.isArray(tile.command) && tile.command.length > 0 && root.systemService) {
      root.systemService.runCommand(tile.command)
    }
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: Style.space(12)

    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(8)

      // Category pills. They scroll sideways when they do not fit.
      Flickable {
        Layout.fillWidth: true
        Layout.preferredHeight: Style.space(44)
        contentWidth: pillRow.implicitWidth
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Row {
          id: pillRow
          spacing: Style.space(8)

          Repeater {
            model: root.categories
            delegate: Rectangle {
              height: Style.space(44)
              width: catLabel.implicitWidth + Style.space(28)
              radius: Style.space(8)
              color: root.selectedCategory === modelData.id
                ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
                : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.06)
              border.width: 1
              border.color: root.selectedCategory === modelData.id
                ? Color.accent
                : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)

              Text {
                id: catLabel
                anchors.centerIn: parent
                text: modelData.id === "all" ? strings.t("deck.allShortcuts") : modelData.label
                textFormat: Text.PlainText
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: root.selectedCategory === modelData.id
              }

              MouseArea {
                anchors.fill: parent
                onClicked: root.selectedCategory = modelData.id
              }
            }
          }
        }
      }

      Rectangle {
        Layout.preferredHeight: Style.space(44)
        Layout.preferredWidth: editText.implicitWidth + Style.space(28)
        radius: Style.space(8)
        color: root.editing
          ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, editArea.pressed ? 0.4 : 0.24)
          : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, editArea.pressed ? 0.16 : 0.06)
        border.width: 1
        border.color: root.editing ? Color.accent : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)
        Text {
          id: editText
          anchors.centerIn: parent
          text: root.editing ? strings.t("deck.done") : strings.t("deck.edit")
          textFormat: Text.PlainText
          color: root.editing ? Color.accent : Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: root.editing
        }
        MouseArea { id: editArea; anchors.fill: parent; onClicked: root.editing = !root.editing }
      }
    }

    // Empty category (or an empty deck.json).
    Text {
      visible: root.visibleTiles.length === 0 && !root.editing
      Layout.fillWidth: true
      Layout.fillHeight: true
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      text: strings.t("deck.noShortcutsInThisCategory")
      textFormat: Text.PlainText
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    // Responsive touch grid (2 / 3 / 4 columns). The tiles share the height,
    // but never get lower than tileMinHeight: with more tiles, the grid scrolls.
    Flickable {
      id: gridFlick
      visible: root.visibleTiles.length > 0 || root.editing
      Layout.fillWidth: true
      Layout.fillHeight: true
      contentHeight: grid.implicitHeight
      flickableDirection: Flickable.VerticalFlick
      boundsBehavior: Flickable.StopAtBounds
      clip: true

      GridLayout {
        id: grid
        width: gridFlick.width
        columns: width < Style.space(800) ? 2 : (width < Style.space(1080) ? 3 : 4)
        rowSpacing: Style.space(10)
        columnSpacing: Style.space(10)

        readonly property int rows: Math.max(1, Math.ceil((root.visibleTiles.length + (root.editing ? 1 : 0)) / columns))
        readonly property real tileMinHeight: Style.space(88)
        readonly property real tileHeight: Math.max(tileMinHeight, (gridFlick.height - (rows - 1) * rowSpacing) / rows)

        Repeater {
          model: root.visibleTiles
          delegate: TouchTile {
            Layout.fillWidth: true
            Layout.preferredHeight: grid.tileHeight
            badge: modelData.badge
            stateText: modelData.state
            label: modelData.label
            accentRole: modelData.accent
            onTapped: root.editing ? root.editTile(modelData) : root.triggerTile(modelData)
            onLongPressed: root.editTile(modelData)

            // The edit mark, in edit mode.
            Rectangle {
              visible: root.editing
              anchors.fill: parent
              radius: parent.radius
              color: "transparent"
              border.width: 2
              border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.35)
              Text {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Style.space(8)
                text: "\u270e"
                textFormat: Text.PlainText
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
            }
          }
        }

        // "+ New tile", in edit mode. A new tile gets the shown category.
        Rectangle {
          visible: root.editing
          Layout.fillWidth: true
          Layout.preferredHeight: grid.tileHeight
          radius: Math.max(Style.space(8), Style.cornerRadius)
          color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, newArea.pressed ? 0.12 : 0.04)
          border.width: 1
          border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.3)
          Text {
            anchors.centerIn: parent
            text: "+ New tile"
            textFormat: Text.PlainText
            color: Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
          }
          MouseArea {
            id: newArea
            anchors.fill: parent
            onClicked: {
              root.editTile(null)
              editor.category = root.selectedCategory
            }
          }
        }
      }
    }
  }

  DeckTileEditor {
    id: editor
    anchors.fill: parent
    categories: root.categories
    onSaved: function(tile) { root.deckEdited(DeckModel.saveTile(root.deckData, tile)) }
    onDeleted: function(id) { root.deckEdited(DeckModel.removeTile(root.deckData, id)) }
    onMoved: function(id, delta) { root.deckEdited(DeckModel.moveTile(root.deckData, id, delta, root.selectedCategory)) }
    onClosed: root.focusRestoreRequested()
  }
}
