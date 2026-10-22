import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../../model/DeckModel.js" as DeckModel

// The sheet that edits one Macro Deck tile, over the deck. open(tile) edits a
// tile; open(null) makes a new one. The deck view saves the result.
Rectangle {
  id: root

  property var categories: []
  // The tile being edited (a raw deck.json tile), or null for a new tile.
  property var tile: null
  readonly property bool isNew: !tile || !tile.id
  readonly property bool hasAction: !!(tile && tile.action && !(Array.isArray(tile.command) && tile.command.length))
  property bool shown: false

  property string category: "all"
  property string accent: "accent"
  property string error: ""

  signal saved(var tile)
  signal deleted(string id)
  signal moved(string id, int delta)

  readonly property color fg: Color.foreground

  function open(t) {
    tile = t ? JSON.parse(JSON.stringify(t)) : null
    labelField.text = tile ? String(tile.label || "") : ""
    badgeField.text = tile ? String(tile.badge || "") : ""
    stateField.text = tile ? String(tile.state || "") : ""
    commandField.text = tile && Array.isArray(tile.command) ? DeckModel.formatCommand(tile.command) : ""
    category = tile && tile.category ? String(tile.category) : "all"
    accent = tile && tile.accent ? String(tile.accent) : "accent"
    error = ""
    deleteButton.armed = false
    shown = true
    labelField.focusInput()
  }

  function close() { shown = false }

  function save() {
    var label = labelField.text.trim()
    if (label === "") { error = "Give the tile a label."; return }
    var argv = DeckModel.parseCommand(commandField.text)
    if (argv === null) { error = "The command has an open quote."; return }
    argv = argv.filter(function(a) { return a !== "" })
    if (argv.length === 0 && !hasAction) { error = "Type the command that the tile runs."; return }
    var out = {
      label: label,
      badge: badgeField.text.trim() || "ACT",
      state: stateField.text.trim() || "Tap",
      category: category,
      accent: accent
    }
    if (tile && tile.id) out.id = tile.id
    if (argv.length > 0) out.command = argv
    saved(out)
    close()
  }

  visible: shown
  color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.72)
  focus: shown
  onShownChanged: if (shown) forceActiveFocus()
  Keys.onEscapePressed: root.close()

  // A tap on the dim area closes the sheet.
  MouseArea { anchors.fill: parent; onClicked: root.close() }

  component Field: ColumnLayout {
    id: field
    property string label: ""
    property string placeholder: ""
    property alias text: input.text
    property bool mono: false
    function focusInput() { input.forceActiveFocus() }
    Layout.fillWidth: true
    spacing: Style.space(4)

    Text {
      text: field.label
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.72)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: Style.space(42)
      radius: Style.space(6)
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
      border.width: 1
      border.color: input.activeFocus ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)

      TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        color: root.fg
        selectionColor: Color.accent
        font.family: field.mono ? "monospace" : Style.font.family
        font.pixelSize: Style.font.body
        onAccepted: root.save()
      }
      Text {
        anchors.fill: input
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && !input.activeFocus
        text: field.placeholder
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4)
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }
    }
  }

  component SheetButton: Rectangle {
    id: btn
    property string text: ""
    property color tint: root.fg
    property bool primary: false
    signal clicked()
    Layout.preferredHeight: Style.space(44)
    Layout.preferredWidth: Math.max(Style.space(64), btnText.implicitWidth + Style.space(28))
    radius: Style.space(8)
    opacity: enabled ? 1 : 0.4
    color: Qt.rgba(tint.r, tint.g, tint.b, btnArea.pressed ? 0.35 : (primary ? 0.24 : 0.08))
    border.width: 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, primary ? 1 : 0.35)
    Text {
      id: btnText
      anchors.centerIn: parent
      text: btn.text
      color: btn.tint
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
    }
    MouseArea { id: btnArea; anchors.fill: parent; onClicked: btn.clicked() }
  }

  Rectangle {
    id: card
    anchors.centerIn: parent
    width: Math.min(parent.width - Style.space(40), Style.space(620))
    height: Math.min(parent.height - Style.space(40), content.implicitHeight + Style.space(40))
    radius: Math.max(Style.space(12), Style.cornerRadius)
    color: Color.background
    border.width: 1
    border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.2)

    // Keep taps on the card away from the dim area.
    MouseArea { anchors.fill: parent }

    Flickable {
      anchors.fill: parent
      anchors.margins: Style.space(20)
      contentHeight: content.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      clip: true

      ColumnLayout {
        id: content
        width: parent.width
        spacing: Style.space(12)

        Text {
          text: root.isNew ? "New tile" : "Edit tile"
          color: root.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Field { id: labelField; label: "Label"; placeholder: "Code & Primary" }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(12)
          Field { id: badgeField; label: "Badge (top left)"; placeholder: "WS 1" }
          Field { id: stateField; label: "Subtitle (top right)"; placeholder: "Ultrawide" }
        }
        Field {
          id: commandField
          label: root.hasAction
            ? "Command (empty keeps the built-in action “" + root.tile.action + "”)"
            : "Command (runs with no shell; use \"quotes\" for spaces)"
          placeholder: root.hasAction ? "" : "omarchy-launch-browser"
          mono: true
        }

        ChoiceChips {
          Layout.fillWidth: true
          label: "Category"
          options: root.categories.map(function(c) { return { value: String(c.id), label: c.id === "all" ? "None" : String(c.label) } })
          value: root.category
          onChosen: function(v) { root.category = v }
        }
        ChoiceChips {
          Layout.fillWidth: true
          label: "Colour"
          options: [
            { value: "accent", label: "Accent" }, { value: "green", label: "Green" },
            { value: "amber", label: "Amber" }, { value: "teal", label: "Teal" },
            { value: "purple", label: "Purple" }, { value: "urgent", label: "Red" }
          ]
          value: root.accent
          onChosen: function(v) { root.accent = v }
        }

        Text {
          visible: root.error !== ""
          Layout.fillWidth: true
          text: root.error
          color: Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }

        RowLayout {
          Layout.fillWidth: true
          Layout.topMargin: Style.space(6)
          spacing: Style.space(8)

          SheetButton {
            visible: !root.isNew
            text: "◀"
            onClicked: root.moved(root.tile.id, -1)
          }
          SheetButton {
            visible: !root.isNew
            text: "▶"
            onClicked: root.moved(root.tile.id, 1)
          }
          // Delete in two taps, as on the calendar cards.
          SheetButton {
            id: deleteButton
            property bool armed: false
            visible: !root.isNew
            text: armed ? "Delete?" : "Delete"
            tint: Color.urgent
            primary: armed
            onClicked: {
              if (armed) { root.deleted(root.tile.id); root.close() }
              else { armed = true; disarm.restart() }
            }
            Timer { id: disarm; interval: 3000; onTriggered: deleteButton.armed = false }
          }
          Item { Layout.fillWidth: true }
          SheetButton { text: "Cancel"; onClicked: root.close() }
          SheetButton { text: "Save"; tint: Color.accent; primary: true; onClicked: root.save() }
        }
      }
    }
  }
}
