import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import "../components"
import "../../model/TodoModel.js" as TodoModel
import "../../model/BoardModel.js" as Board

// The Whiteboard tab: a to-do list on the left (or top when narrow) and
// whiteboards on the right (or bottom), with a tab for each board at the
// bottom. All stay after a restart, in ~/.config/omarchy/surface-panel:
// todo.json, and whiteboards/ (index.json, the list of boards, and one
// <board id>.json for each board).
Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var surfaceService: null
  signal focusRestoreRequested()

  readonly property bool narrow: root.width < Style.space(1100)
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
    if (!root.boardIndex || id === root.activeBoard) return
    root.pendingBoard = id
    if (!canvas.flush()) root.applyBoard()
  }

  function applyBoard() {
    if (!root.boardIndex || root.pendingBoard === "") return
    root.setIndex(Board.selectBoard(root.boardIndex, root.pendingBoard))
    root.pendingBoard = ""
  }

  function newBoard() {
    if (!root.boardIndex) return
    var next = Board.addBoard(root.boardIndex)
    if (next.active === root.activeBoard) return  // the list is full
    var id = next.active
    root.setIndex(Board.selectBoard(next, root.activeBoard))
    root.showBoard(id)
  }

  function deleteBoard(id) {
    if (!root.boardIndex || !Array.isArray(root.boardIndex.boards)) return
    if (root.boardIndex.boards.length <= 1) {
      // The last board stays: clear it (Undo brings it back).
      canvas.clearBoard()
      return
    }
    // Drop any pending debounced write BEFORE deleting the file so the
    // deleted board cannot be resurrected on disk.
    if (id === root.activeBoard) canvas.dropPending()
    Quickshell.execDetached(["rm", "-f", root.boardDir + "/" + id + ".json"])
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
    // Only run first-start migration when index.json is actually missing;
    // do not overwrite existing data on transient/permission I/O errors.
    onLoadFailed: function(error) {
      if (root.boardIndex) return
      if (error === FileViewError.FileNotFound) {
        firstStart.running = true
      } else {
        console.warn("WhiteboardView: failed to load index.json:", error)
      }
    }
    onSaveFailed: function(error) {
      console.warn("WhiteboardView: failed to save index.json:", error)
    }
  }

  Process {
    id: firstStart
    command: ["sh", "-c",
      "mkdir -p \"$1\" && if [ -f \"$2\" ] && [ ! -e \"$1/board-1.json\" ]; then mv \"$2\" \"$1/board-1.json\"; fi",
      "whiteboard-first-start", root.boardDir, root.configDir + "/whiteboard.json"]
    onExited: root.setIndex(Board.normalizeIndex(null))
  }

  property var tasks: []
  property bool todoLoaded: false
  property bool todoDirty: false
  readonly property var shownTasks: TodoModel.sorted(root.tasks)

  function setTasks(list) {
    root.todoDirty = true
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
      // Do not clobber edits made before the initial file load completes.
      if (root.todoLoaded || root.todoDirty) return
      root.todoLoaded = true
      var data = null
      try { data = JSON.parse(text()) } catch (e) {}
      root.tasks = TodoModel.normalize(data)
    }
    onLoadFailed: function(error) {
      root.todoLoaded = true
      if (error !== FileViewError.FileNotFound) {
        console.warn("WhiteboardView: failed to load todo.json:", error)
      }
    }
    onSaveFailed: function(error) {
      console.warn("WhiteboardView: failed to save todo.json:", error)
    }
  }

  GridLayout {
    anchors.fill: parent
    columns: root.narrow ? 1 : 2
    columnSpacing: Style.space(14)
    rowSpacing: Style.space(14)

    // ------------------------------------------------------------ to-do
    StudioCard {
      Layout.fillWidth: root.narrow
      Layout.preferredWidth: root.narrow ? -1 : Style.space(400)
      Layout.minimumWidth: root.narrow ? 0 : Style.space(340)
      Layout.fillHeight: !root.narrow
      Layout.preferredHeight: root.narrow ? Style.space(260) : -1
      title: strings.t("board.toDo")
      fillBody: true
      trailing: TodoModel.summary(root.tasks, strings.t)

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
            onAccepted: {
              root.addTask()
              taskInput.focus = false
              root.focusRestoreRequested()
            }
            Keys.onEscapePressed: function(event) {
              text = ""
              focus = false
              root.focusRestoreRequested()
              event.accepted = true
            }
          }
          Text {
            anchors.fill: taskInput
            verticalAlignment: Text.AlignVCenter
            visible: taskInput.text === "" && !taskInput.activeFocus
            text: strings.t("board.addATask")
            textFormat: Text.PlainText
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
            text: strings.t("common.add")
            textFormat: Text.PlainText
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
          }
          MouseArea {
            id: addArea
            anchors.fill: parent
            onClicked: {
              root.addTask()
              taskInput.focus = false
              root.focusRestoreRequested()
            }
          }
        }
      }

      // The tasks: open ones first, then the done ones.
      ListView {
        id: taskList
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: root.narrow ? Style.space(120) : Style.space(200)
        clip: true
        spacing: Style.space(6)
        boundsBehavior: Flickable.StopAtBounds
        model: root.shownTasks

        delegate: Rectangle {
          id: row
          required property var modelData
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
                  textFormat: Text.PlainText
                  color: Color.background
                  font.family: Style.font.family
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
            ConfirmActionButton {
              Layout.preferredWidth: implicitWidth
              Layout.preferredHeight: Style.space(36)
              idleText: "✕"
              armedText: strings.t("common.deleteConfirm")
              idleTint: Color.urgent
              armedTint: Color.urgent
              minIdleWidth: Style.space(36)
              minArmedWidth: Style.space(64)
              horizontalPadding: Style.space(18)
              hitMargin: Style.space(4)
              idleFillAlpha: 0.08
              armedFillAlpha: 0.25
              idleBorderAlpha: 0.3
              armedBorderAlpha: 0.9
              onConfirmed: root.setTasks(TodoModel.removeTask(root.tasks, row.modelData.id))
            }
          }
        }

        Text {
          anchors.centerIn: parent
          visible: root.tasks.length === 0
          text: strings.t("board.noTasksYetNtypeOne")
          textFormat: Text.PlainText
          horizontalAlignment: Text.AlignHCenter
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      ConfirmActionButton {
        visible: root.tasks.some(function(t) { return t.done })
        Layout.alignment: Qt.AlignRight
        Layout.preferredWidth: implicitWidth
        Layout.preferredHeight: Style.space(40)
        radius: Style.space(8)
        idleText: strings.t("board.clearDone")
        armedText: strings.t("board.clearDoneConfirm")
        idleTint: root.fg
        armedTint: Color.urgent
        idleFillAlpha: 0.06
        armedFillAlpha: 0.24
        idleBorderAlpha: 0.2
        armedBorderAlpha: 0.9
        horizontalPadding: Style.space(28)
        idleFontSize: Style.font.body
        armedFontSize: Style.font.body
        onConfirmed: root.setTasks(TodoModel.clearDone(root.tasks))
      }
    }

    // ------------------------------------------------------- whiteboards
    WhiteboardCanvas {
      id: canvas
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumHeight: root.narrow ? Style.space(360) : 0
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
              color: current ? sheet : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, tabArea.pressed ? 0.14 : 0.06)
              border.width: 1
              border.color: current ? canvas.paperBorder : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)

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
                color: boardTab.current ? root.fg : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.65)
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
            color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, plusArea.pressed ? 0.14 : 0.06)
            border.width: 1
            border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)
            Text {
              anchors.centerIn: parent
              text: "+"
              textFormat: Text.PlainText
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
    readonly property bool shown: board !== null
    anchors.fill: parent
    visible: shown || sheetFade.running
    opacity: shown ? 1 : 0
    color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.72)
    focus: shown

    Behavior on opacity {
      NumberAnimation {
        id: sheetFade
        duration: Style.duration(boardSheet.shown ? 160 : 120)
        easing.type: Easing.OutCubic
      }
    }

    Keys.onPressed: function(event) {
      if (!boardSheet.shown) return
      if (event.key === Qt.Key_Escape) boardSheet.close()
      // Trap all shortcut keys (including 1-5) while the modal is open.
      event.accepted = true
    }

    function open(b) {
      if (!b) return
      board = b
      nameInput.text = b.name
      boardDeleteBtn.reset()
      nameInput.forceActiveFocus()
      nameInput.selectAll()
    }
    function close() {
      if (!board) return
      board = null
      boardDeleteBtn.reset()
      root.focusRestoreRequested()
    }
    function rename() {
      if (board && root.boardIndex && nameInput.text.trim() !== "") {
        root.setIndex(Board.renameBoard(root.boardIndex, board.id, nameInput.text))
      }
      close()
    }

    MouseArea { anchors.fill: parent; onClicked: boardSheet.close() }
    WheelHandler {
      acceptedDevices: PointerDevice.AllDevices
      onWheel: function(event) { event.accepted = true }
    }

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
          text: strings.t("dock.board.short")
          textFormat: Text.PlainText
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
            Keys.onEscapePressed: function(event) {
              boardSheet.close()
              event.accepted = true
            }
          }
        }
        Text {
          Layout.fillWidth: true
          text: root.boardIndex && root.boardIndex.boards.length <= 1
            ? strings.t("board.thisIsTheOnlyBoard")
            : strings.t("board.deleteRemovesTheBoardAnd")
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.6)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          ConfirmActionButton {
            id: boardDeleteBtn
            Layout.preferredWidth: implicitWidth
            Layout.preferredHeight: Style.space(44)
            radius: Style.space(8)
            idleText: strings.t("common.delete")
            armedText: strings.t("common.deleteConfirm")
            idleTint: Color.urgent
            armedTint: Color.urgent
            horizontalPadding: Style.space(32)
            minIdleWidth: Style.space(76)
            minArmedWidth: Style.space(88)
            idleFontSize: Style.font.body
            armedFontSize: Style.font.body
            onConfirmed: {
              if (boardSheet.board) root.deleteBoard(boardSheet.board.id)
              boardSheet.close()
            }
          }

          Item { Layout.fillWidth: true }

          Rectangle {
            Layout.preferredWidth: cancelBtnText.implicitWidth + Style.space(32)
            Layout.preferredHeight: Style.space(44)
            radius: Style.space(8)
            color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, cancelBtnArea.pressed ? 0.35 : 0.08)
            border.width: 1
            border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.35)
            Text {
              id: cancelBtnText
              anchors.centerIn: parent
              text: strings.t("common.cancel")
              textFormat: Text.PlainText
              color: root.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }
            MouseArea { id: cancelBtnArea; anchors.fill: parent; onClicked: boardSheet.close() }
          }

          Rectangle {
            Layout.preferredWidth: saveBtnText.implicitWidth + Style.space(32)
            Layout.preferredHeight: Style.space(44)
            radius: Style.space(8)
            color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, saveBtnArea.pressed ? 0.35 : 0.24)
            border.width: 1
            border.color: Color.accent
            Text {
              id: saveBtnText
              anchors.centerIn: parent
              text: strings.t("common.save")
              textFormat: Text.PlainText
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }
            MouseArea { id: saveBtnArea; anchors.fill: parent; onClicked: boardSheet.rename() }
          }
        }
      }
    }
  }
}
