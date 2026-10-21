import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../components"
import "../../model/DeckModel.js" as DeckModel

Item {
  id: root

  property var deckData: ({})
  property var systemService: null
  property var calendarService: null
  property var agentService: null
  property string selectedCategory: "all"

  readonly property var normalized: DeckModel.normalizeDeck(root.deckData)
  readonly property var categories: normalized.categories
  readonly property var visibleTiles: DeckModel.filterTiles(normalized.tiles, root.selectedCategory)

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

    // Category Filter Pill Row
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(8)

      Repeater {
        model: root.categories
        delegate: Rectangle {
          height: Style.space(36)
          width: catLabel.implicitWidth + Style.space(24)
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
            text: modelData.label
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

      Item { Layout.fillWidth: true }
    }

    // Empty category (or an empty deck.json).
    Text {
      visible: root.visibleTiles.length === 0
      Layout.fillWidth: true
      Layout.fillHeight: true
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      text: "No shortcuts in this category.\nAdd tiles in ~/.config/omarchy/surface-panel/deck.json."
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    // 4-Column Touch Macro Grid
    GridLayout {
      visible: root.visibleTiles.length > 0
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: 4
      rowSpacing: Style.space(10)
      columnSpacing: Style.space(10)

      Repeater {
        model: root.visibleTiles
        delegate: TouchTile {
          Layout.fillWidth: true
          Layout.fillHeight: true
          badge: modelData.badge
          stateText: modelData.state
          label: modelData.label
          accentRole: modelData.accent
          onTapped: root.triggerTile(modelData)
        }
      }
    }
  }
}
