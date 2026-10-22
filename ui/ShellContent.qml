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
  signal closeOverlayRequested()
  // The owner sets activeTab; this item only asks for a change.
  signal tabRequested(string tabId)
  // The deck editor changed the deck: the panel saves it.
  signal deckEdited(var deck)

  color: Color.background
  focus: true

  Keys.onPressed: function(event) {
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

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: Style.space(16)
    spacing: Style.space(12)

    HeaderBar {
      Layout.fillWidth: true
      systemService: root.systemService
      surfaceService: root.surfaceService
      targetWorkspace: root.targetWorkspace
      onCloseAppRequested: root.closeAppRequested()
      onCloseOverlayRequested: root.closeAppRequested()
    }

    Item {
      Layout.fillWidth: true
      Layout.fillHeight: true

      BentoHomeView {
        anchors.fill: parent
        visible: root.activeTab === "home"
        calendarService: root.calendarService
        systemService: root.systemService
        surfaceService: root.surfaceService
        agentService: root.agentService
        onRequestViewChange: function(viewId) { root.tabRequested(viewId) }
      }

      CalendarFullView {
        anchors.fill: parent
        visible: root.activeTab === "calendar"
        calendarService: root.calendarService
      }

      MacroDeckView {
        anchors.fill: parent
        visible: root.activeTab === "deck"
        deckData: root.deckData
        systemService: root.systemService
        calendarService: root.calendarService
        agentService: root.agentService
        onDeckEdited: function(deck) { root.deckEdited(deck) }
      }

      WhiteboardView {
        anchors.fill: parent
        visible: root.activeTab === "board"
        surfaceService: root.surfaceService
      }

      SurfaceStudioView {
        anchors.fill: parent
        visible: root.activeTab === "studio"
        surfaceService: root.surfaceService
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
    anchors.fill: parent
    z: 100
    calendarService: root.calendarService
  }
}
