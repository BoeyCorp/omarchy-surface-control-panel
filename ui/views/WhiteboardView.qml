import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import "../components"
import "../../model/TodoModel.js" as TodoModel
import "../../model/BoardModel.js" as Board

// The Whiteboard tab: a to-do list on the left and whiteboards on the right,
// with a tab for each board at the bottom. All stay after a restart, in
// ~/.config/omarchy/surface-panel: todo.json, and whiteboards/ (index.json,
// the list of boards, and one <board id>.json for each board).
Item {
  id: root

  property var surfaceService: null
  readonly property string configDir: Quickshell.env("HOME") + "/.config/omarchy/surface-panel"
  readonly property color fg: Color.foreground

  // ---------------------------------------------------------- boards
  readonly property string boardDir: root.configDir + "/whiteboards"
  property var boardIndex: null
  readonly property string activeBoard: boardIndex ? boardIndex.active : ""
  // A board change waits for the canvas to write the old board.
  property string pendingBoard: ""

  function setIndex(idx) {
    root.boardIndex = idx
    indexFile.setText(JSON.stringify(idx, null, 2) + "\n")
  }

  function showBoard(id) {
    if (id === root.activeBoard) return
    root.pendingBoard = id
    if (!canvas.flush()) root.applyBoard()
  }

  function applyBoard() {
    if (root.pendingBoard === "") return
    root.setIndex(Board.selectBoard(root.boardIndex, root.pendingBoard))
    root.pendingBoard = ""
  }

  function newBoard() {
    var next = Board.addBoard(root.boardIndex)
    if (next.active === root.activeBoard) return  // the list is full
    var id = next.active
    root.setIndex(Board.selectBoard(next, root.activeBoard))
    root.showBoard(id)
  }

  function deleteBoard(id) {
    if (root.boardIndex.boards.length <= 1) {
      // The last board stays: clear it (Undo brings it back).
      canvas.clearBoard()
      return
    }
    Quickshell.execDetached(["rm", "-f", root.boardDir + "/" + id + ".json"])
    if (id === root.activeBoard) canvas.dropPending()
    root.setIndex(Board.removeBoard(root.boardIndex, id))
  }

  FileView {
    id: indexFile
    path: root.boardDir + "/index.json"
    printErrors: false
    atomicWrites: true
    onLoaded: {
      var data = null
      try { data = JSON.parse(text()) } catch (e) {}
      if (!root.boardIndex) root.boardIndex = Board.normalizeIndex(data)
    }
    // No list yet: the first start. The drawing of the first whiteboard
    // (whiteboard.json) becomes Board 1.
    onLoadFailed: if (!root.boardIndex) firstStart.running = true
  }

  Process {
    id: firstStart
    command: ["sh", "-c",
      "mkdir -p \"$1\" && if [ -f \"$2\" ] && [ ! -e \"$1/board-1.json\" ]; then mv \"$2\" \"$1/board-1.json\"; fi",
      "whiteboard-first-start", root.boardDir, root.configDir + "/whiteboard.json"]
    onExited: root.setIndex(Board.normalizeIndex(null))
  }

  property var tasks: []
  readonly property var shownTasks: TodoModel.sorted(root.tasks)

  function setTasks(list) {
    root.tasks = list
    todoFile.setText(JSON.stringify({ version: 1, tasks: list }, null, 2) + "\n")
  }

  function addTask() {
    var text = taskInput.text
    if (text.trim() === "") return
    root.setTasks(TodoModel.addTask(root.tasks, text, Date.now()))
    taskInput.text = ""
  }

  FileView {
    id: todoFile
    path: root.configDir + "/todo.json"
    printErrors: false
    atomicWrites: true
    onLoaded: {
      var data = null
      try { data = JSON.parse(text()) } catch (e) {}
      root.tasks = TodoModel.normalize(data)
    }
  }

  RowLayout {
    anchors.fill: parent
    spacing: Style.space(14)

    // ------------------------------------------------------------ to-do
    StudioCard {
      Layout.preferredWidth: Style.space(400)
      Layout.minimumWidth: Style.space(340)
      Layout.fillHeight: true
      title: "TO-DO"
      fillBody: true
      trailing: TodoModel.summary(root.tasks)

      // A new task: type, then Enter or Add.
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(44)
          radius: Style.space(8)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
          border.width: 1
          border.color: taskInput.activeFocus ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)

          TextInput {
            id: taskInput
            anchors.fill: parent
            anchors.leftMargin: Style.space(12)
            anchors.rightMargin: Style.space(12)
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            maximumLength: 200
            color: root.fg
            selectionColor: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            onAccepted: root.addTask()
            Keys.onEscapePressed: { text = ""; focus = false }
          }
          Text {
            anchors.fill: taskInput
            verticalAlignment: Text.AlignVCenter
            visible: taskInput.text === "" && !taskInput.activeFocus
            text: "Add a task…"
            color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
          // A tap anywhere on the field gives it the focus.
          MouseArea {
            anchors.fill: parent
            enabled: !taskInput.activeFocus
            onClicked: taskInput.forceActiveFocus()
          }
        }

        Rectangle {
          Layout.preferredWidth: addText.implicitWidth + Style.space(28)
          Layout.preferredHeight: Style.space(44)
          radius: Style.space(8)
          opacity: taskInput.text.trim() !== "" ? 1 : 0.45
          color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, addArea.pressed ? 0.4 : 0.22)
          border.width: 1
          border.color: Color.accent
          Text {
            id: addText
            anchors.centerIn: parent
            text: "Add"
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
          }
          MouseArea { id: addArea; anchors.fill: parent; onClicked: root.addTask() }
        }
      }

      // The tasks: open ones first, then the done ones.
      ListView {
        id: taskList
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: Style.space(200)
        clip: true
        spacing: Style.space(6)
        boundsBehavior: Flickable.StopAtBounds
        model: root.shownTasks

        delegate: Rectangle {
          id: row
          required property var modelData
          property bool armed: false
          width: taskList.width
          height: Math.max(Style.space(48), taskText.implicitHeight + Style.space(20))
          radius: Style.space(8)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, row.modelData.done ? 0.02 : 0.05)
          border.width: 1
          border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(4)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(6)

            // The check box: the whole 44 px square is the tap area.
            Item {
              Layout.preferredWidth: Style.space(44)
              Layout.preferredHeight: Style.space(44)
              Rectangle {
                anchors.centerIn: parent
                width: Style.space(24)
                height: width
                radius: Style.space(6)
                color: row.modelData.done ? Color.accent : "transparent"
                border.width: 2
                border.color: row.modelData.done ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.5)
                Text {
                  anchors.centerIn: parent
                  visible: row.modelData.done
                  text: "✓"
                  color: Color.background
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
              }
              MouseArea {
                anchors.fill: parent
                onClicked: root.setTasks(TodoModel.toggleTask(root.tasks, row.modelData.id, Date.now()))
              }
            }

            Text {
              id: taskText
              Layout.fillWidth: true
              text: row.modelData.text
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: row.modelData.done ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45) : root.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.strikeout: row.modelData.done
            }

            // Delete in two taps, as on the calendar cards.
            Rectangle {
              Layout.preferredWidth: row.armed ? delText.implicitWidth + Style.space(18) : Style.space(36)
              Layout.preferredHeight: Style.space(36)
              radius: Style.space(6)
              color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, delArea.pressed ? 0.35 : (row.armed ? 0.25 : 0.08))
              border.width: 1
              border.color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, row.armed ? 0.9 : 0.3)
              Text {
                id: delText
                anchors.centerIn: parent
                text: row.armed ? "Delete?" : "✕"
                color: Color.urgent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              MouseArea {
                id: delArea
                anchors.fill: parent
                anchors.margins: -Style.space(4)
                onClicked: {
                  if (row.armed) root.setTasks(TodoModel.removeTask(root.tasks, row.modelData.id))
                  else { row.armed = true; delDisarm.restart() }
                }
              }
              Timer { id: delDisarm; interval: 3000; onTriggered: row.armed = false }
            }
          }
        }

        Text {
          anchors.centerIn: parent
          visible: root.tasks.length === 0
          text: "No tasks yet.\nType one above and tap Add."
          horizontalAlignment: Text.AlignHCenter
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      Rectangle {
        visible: root.tasks.some(function(t) { return t.done })
        Layout.alignment: Qt.AlignRight
        Layout.preferredWidth: clearText.implicitWidth + Style.space(28)
        Layout.preferredHeight: Style.space(40)
        radius: Style.space(8)
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, clearArea.pressed ? 0.16 : 0.06)
        border.width: 1
        border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.2)
        Text {
          id: clearText
          anchors.centerIn: parent
          text: "Clear done"
          color: root.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
        }
        MouseArea { id: clearArea; anchors.fill: parent; onClicked: root.setTasks(TodoModel.clearDone(root.tasks)) }
      }
    }

    // ------------------------------------------------------- whiteboards
    WhiteboardCanvas {
      id: canvas
      Layout.fillWidth: true
      Layout.fillHeight: true
      svc: root.surfaceService
      storePath: root.activeBoard !== "" ? root.boardDir + "/" + root.activeBoard + ".json" : ""
      onFlushed: root.applyBoard()

      // The board tabs, as notebook tabs on the bottom edge of the board:
      // tap to show a board, long-press to rename or delete it, + for a new
      // board. The current tab has the board's colour and covers the board's
      // edge, so the two look like one sheet; the other tabs sit behind it.
      Flickable {
        Layout.fillWidth: true
        Layout.preferredHeight: Style.space(44)
        contentWidth: boardRow.implicitWidth
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Row {
          id: boardRow
          spacing: Style.space(4)

          Repeater {
            model: root.boardIndex ? root.boardIndex.boards : []
            delegate: Rectangle {
              id: boardTab
              required property var modelData
              readonly property bool current: modelData.id === root.activeBoard
              // Solid: the board is 90% opaque over the background.
              readonly property color sheet: Color.background
              height: current ? Style.space(44) : Style.space(38)
              width: Math.max(Style.space(104), tabText.implicitWidth + Style.space(36))
              topLeftRadius: 0
              topRightRadius: 0
              bottomLeftRadius: Style.space(10)
              bottomRightRadius: Style.space(10)
              color: current ? sheet : Qt.darker(sheet, tabArea.pressed ? 1.1 : 1.35)
              border.width: 1
              border.color: current ? canvas.paperBorder : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)

              // The join: hides the tab's top border and the board's edge.
              Rectangle {
                visible: boardTab.current
                x: 1
                y: 0
                width: parent.width - 2
                height: 2
                color: boardTab.sheet
              }
              // A thin accent strip marks the current tab.
              Rectangle {
                visible: boardTab.current
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.space(6)
                width: Math.min(tabText.implicitWidth, parent.width - Style.space(24))
                height: 2
                radius: 1
                color: Color.accent
              }
              Text {
                id: tabText
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: boardTab.current ? -Style.space(2) : 0
                text: modelData.name
                textFormat: Text.PlainText
                color: boardTab.current ? root.fg : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.6)
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: boardTab.current
              }
              // A right click does the same as a press and hold: the sheet
              // to rename or delete the board.
              MouseArea {
                id: tabArea
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: function(mouse) {
                  if (mouse.button === Qt.RightButton) boardSheet.open(modelData)
                  else root.showBoard(modelData.id)
                }
                onPressAndHold: function(mouse) {
                  if (mouse.button === Qt.LeftButton) boardSheet.open(modelData)
                }
              }
            }
          }

          // "+": a short tab behind the others.
          Rectangle {
            visible: !!root.boardIndex && root.boardIndex.boards.length < Board.MAX_BOARDS
            height: Style.space(38)
            width: Style.space(52)
            topLeftRadius: 0
            topRightRadius: 0
            bottomLeftRadius: Style.space(10)
            bottomRightRadius: Style.space(10)
            color: Qt.darker(Color.background, plusArea.pressed ? 1.1 : 1.35)
            border.width: 1
            border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)
            Text {
              anchors.centerIn: parent
              text: "+"
              color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.75)
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }
            MouseArea { id: plusArea; anchors.fill: parent; onClicked: root.newBoard() }
          }
        }
      }
    }
  }

  // ------------------------------------------- rename or delete a board
  Rectangle {
    id: boardSheet
    property var board: null
    property bool armed: false
    anchors.fill: parent
    visible: board !== null
    color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.72)
    focus: visible
    Keys.onEscapePressed: boardSheet.close()

    function open(b) {
      board = b
      nameInput.text = b.name
      armed = false
      nameInput.forceActiveFocus()
      nameInput.selectAll()
    }
    function close() { board = null }
    function rename() {
      if (board && nameInput.text.trim() !== "") root.setIndex(Board.renameBoard(root.boardIndex, board.id, nameInput.text))
      close()
    }

    MouseArea { anchors.fill: parent; onClicked: boardSheet.close() }

    Rectangle {
      anchors.centerIn: parent
      width: Math.min(parent.width - Style.space(40), Style.space(460))
      height: sheetCol.implicitHeight + Style.space(40)
      radius: Math.max(Style.space(12), Style.cornerRadius)
      color: Color.background
      border.width: 1
      border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.2)
      MouseArea { anchors.fill: parent }

      ColumnLayout {
        id: sheetCol
        anchors.fill: parent
        anchors.margins: Style.space(20)
        spacing: Style.space(12)

        Text {
          text: "Board"
          color: root.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.title
          font.bold: true
        }
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(44)
          radius: Style.space(8)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
          border.width: 1
          border.color: nameInput.activeFocus ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)
          TextInput {
            id: nameInput
            anchors.fill: parent
            anchors.leftMargin: Style.space(12)
            anchors.rightMargin: Style.space(12)
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            maximumLength: 40
            color: root.fg
            selectionColor: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            onAccepted: boardSheet.rename()
          }
        }
        Text {
          Layout.fillWidth: true
          text: root.boardIndex && root.boardIndex.boards.length <= 1
            ? "This is the only board: Delete clears it."
            : "Delete removes the board and its drawing."
          wrapMode: Text.WordWrap
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.6)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)
          Repeater {
            model: ["delete", "spacer", "cancel", "save"]
            delegate: Item {
              Layout.fillWidth: modelData === "spacer"
              Layout.preferredWidth: modelData === "spacer" ? -1 : sheetBtnText.implicitWidth + Style.space(32)
              Layout.preferredHeight: Style.space(44)
              Rectangle {
                visible: modelData !== "spacer"
                anchors.fill: parent
                radius: Style.space(8)
                readonly property color tint: modelData === "delete" ? Color.urgent : modelData === "save" ? Color.accent : root.fg
                color: Qt.rgba(tint.r, tint.g, tint.b, sheetArea.pressed ? 0.35 : (modelData === "save" || (modelData === "delete" && boardSheet.armed) ? 0.24 : 0.08))
                border.width: 1
                border.color: Qt.rgba(tint.r, tint.g, tint.b, modelData === "save" ? 1 : 0.35)
                Text {
                  id: sheetBtnText
                  anchors.centerIn: parent
                  text: modelData === "delete" ? (boardSheet.armed ? "Delete?" : "Delete")
                    : modelData === "save" ? "Save" : "Cancel"
                  color: parent.tint
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
                MouseArea {
                  id: sheetArea
                  anchors.fill: parent
                  onClicked: {
                    if (modelData === "save") boardSheet.rename()
                    else if (modelData === "cancel") boardSheet.close()
                    else if (boardSheet.armed) {
                      root.deleteBoard(boardSheet.board.id)
                      boardSheet.close()
                    } else {
                      boardSheet.armed = true
                      sheetDisarm.restart()
                    }
                  }
                }
              }
            }
          }
        }
        Timer { id: sheetDisarm; interval: 3000; onTriggered: boardSheet.armed = false }
      }
    }
  }
}
