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
  property string activeTab: "home"

  signal closeAppRequested()
  signal closeOverlayRequested()

  readonly property var tabs: ["home", "calendar", "deck", "studio"]

  function cycleTab(forward) {
    var idx = tabs.indexOf(root.activeTab)
    if (idx === -1) idx = 0
    if (forward) {
      idx = (idx + 1) % tabs.length
    } else {
      idx = (idx - 1 + tabs.length) % tabs.length
    }
    root.activeTab = tabs[idx]
  }

  color: Color.background || "#1a1b26"
  focus: true

  Keys.onPressed: function(event) {
    if (event.key === Qt.Key_1 || event.text === "1") {
      root.activeTab = "home"
      event.accepted = true
    } else if (event.key === Qt.Key_2 || event.text === "2") {
      root.activeTab = "calendar"
      event.accepted = true
    } else if (event.key === Qt.Key_3 || event.text === "3") {
      root.activeTab = "deck"
      event.accepted = true
    } else if (event.key === Qt.Key_4 || event.text === "4") {
      root.activeTab = "studio"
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
        onRequestViewChange: function(viewId) { root.activeTab = viewId }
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
      onTabSelected: function(tabId) { root.activeTab = tabId }

      WheelHandler {
        target: bottomDock
        orientation: Qt.Horizontal | Qt.Vertical
        onWheel: function(event) {
          var dy = event.angleDelta.y
          var dx = event.angleDelta.x
          var delta = Math.abs(dy) >= Math.abs(dx) ? dy : dx
          if (delta < 0) {
            root.cycleTab(true)
          } else if (delta > 0) {
            root.cycleTab(false)
          }
        }
      }

      DragHandler {
        target: null
        xAxis.enabled: true
        yAxis.enabled: false
        property real startX: 0
        onActiveChanged: {
          if (active) {
            startX = centroid.position.x
          } else {
            var dx = centroid.position.x - startX
            if (Math.abs(dx) > 30) {
              if (dx < 0) {
                root.cycleTab(true)
              } else {
                root.cycleTab(false)
              }
            }
          }
        }
      }
    }
  }

  // Full-window details popup for a tapped calendar event.
  EventDetailPopup {
    anchors.fill: parent
    z: 100
    calendarService: root.calendarService
  }
}
