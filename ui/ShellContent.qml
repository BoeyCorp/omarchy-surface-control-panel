import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "views"
import "components"

Rectangle {
  id: root

  property var calendarService: null
  property var systemService: null
  property var surfaceService: null
  property var agentService: null
  property var deckData: ({})
  property int targetWorkspace: 10
  property string activeTab: "home"

  signal closeAppRequested()
  // The owner sets activeTab; this item only asks for a change.
  signal tabRequested(string tabId)
  // The deck editor changed the deck: the panel saves it.
  signal deckEdited(var deck)

  function restoreFocus() {
    root.forceActiveFocus()
  }

  color: Color.background
  focus: true

  Keys.onPressed: function(event) {
    if (eventDetailPopup.shown) {
      if (event.key === Qt.Key_Escape) eventDetailPopup.close()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_1 || event.text === "1") {
      root.tabRequested("home")
      event.accepted = true
    } else if (event.key === Qt.Key_2 || event.text === "2") {
      root.tabRequested("calendar")
      event.accepted = true
    } else if (event.key === Qt.Key_3 || event.text === "3") {
      root.tabRequested("deck")
      event.accepted = true
    } else if (event.key === Qt.Key_4 || event.text === "4") {
      root.tabRequested("board")
      event.accepted = true
    } else if (event.key === Qt.Key_5 || event.text === "5") {
      root.tabRequested("studio")
      event.accepted = true
    } else if (event.key === Qt.Key_Escape) {
      if (root.calendarService && root.calendarService.detailEvent) root.calendarService.closeEventDetails()
      else root.closeAppRequested()
      event.accepted = true
    }
  }

  Component.onCompleted: root.forceActiveFocus()
  onVisibleChanged: if (visible) root.forceActiveFocus()

  component LazyTab: Loader {
    property string tabId: ""
    property bool visited: root.activeTab === tabId
    anchors.fill: parent
    active: visited
    visible: root.activeTab === tabId

    Connections {
      target: root
      function onActiveTabChanged() {
        if (root.activeTab === tabId) visited = true
      }
    }
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: root.width < Style.space(900) ? Style.space(10) : Style.space(16)
    spacing: Style.space(12)

    HeaderBar {
      Layout.fillWidth: true
      systemService: root.systemService
      surfaceService: root.surfaceService
      targetWorkspace: root.targetWorkspace
      onCloseAppRequested: root.closeAppRequested()
    }

    Item {
      Layout.fillWidth: true
      Layout.fillHeight: true

      LazyTab {
        tabId: "home"
        sourceComponent: Component {
          BentoHomeView {
            calendarService: root.calendarService
            systemService: root.systemService
            surfaceService: root.surfaceService
            agentService: root.agentService
          }
        }
      }

      LazyTab {
        tabId: "calendar"
        sourceComponent: Component {
          CalendarFullView {
            calendarService: root.calendarService
          }
        }
      }

      LazyTab {
        tabId: "deck"
        sourceComponent: Component {
          MacroDeckView {
            deckData: root.deckData
            systemService: root.systemService
            calendarService: root.calendarService
            agentService: root.agentService
            onDeckEdited: function(deck) { root.deckEdited(deck) }
            onFocusRestoreRequested: root.restoreFocus()
          }
        }
      }

      LazyTab {
        tabId: "board"
        sourceComponent: Component {
          WhiteboardView {
            surfaceService: root.surfaceService
            onFocusRestoreRequested: root.restoreFocus()
          }
        }
      }

      LazyTab {
        tabId: "studio"
        sourceComponent: Component {
          SurfaceStudioView {
            surfaceService: root.surfaceService
            onFocusRestoreRequested: root.restoreFocus()
          }
        }
      }
    }

    BottomDock {
      id: bottomDock
      Layout.fillWidth: true
      activeTab: root.activeTab
      // BottomDock handles its own swipe and wheel gestures.
      onTabSelected: function(tabId) { root.tabRequested(tabId) }
    }
  }

  // Full-window details popup for a tapped calendar event.
  EventDetailPopup {
    id: eventDetailPopup
    anchors.fill: parent
    z: 100
    calendarService: root.calendarService
    onClosed: root.restoreFocus()
  }
}
