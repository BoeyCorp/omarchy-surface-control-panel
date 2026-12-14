import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../theme"
import "../components"
import "../../model/SurfaceModel.js" as Model

// Surface & Accessory Settings: every setting of the surfaced daemon (Pen, Dial,
// Touch), device information, and the pen scratchpad. Replaces the
// boeycorp.surface bar panel with touch-sized controls.
Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var surfaceService: null
  readonly property var svc: surfaceService
  readonly property var daemon: svc ? svc.daemon : null
  readonly property var config: svc ? svc.config : null
  readonly property bool configReady: !!(svc && svc.configReady)
  readonly property bool dialReady: !!(svc && svc.dialReady)
  readonly property string page: svc ? svc.studioPage : "device"
  readonly property bool narrow: width < Style.space(1080)
  readonly property bool compactDial: width < Style.space(1280)

  signal focusRestoreRequested()

  readonly property color fg: Color.foreground
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.72)
  readonly property color urgent: Color.urgent

  function setPage(p) { if (svc) svc.studioPage = p }

  onVisibleChanged: if (visible && svc) {
    svc.daemon.refresh()
    svc.refreshTouch()
    if (page === "device") svc.refreshDeviceInfo()
  }
  onPageChanged: if (visible && svc) {
    if (page === "device") svc.refreshDeviceInfo()
    if (page === "touch") svc.refreshTouch()
  }

  // ------------------------------------------------------------ helpers
  component Message: Text {
    Layout.fillWidth: true
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    color: root.dim
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }

  component ActionButton: Rectangle {
    id: action
    property string text: ""
    property bool primary: false
    signal clicked()
    Layout.preferredHeight: Style.space(38)
    Layout.preferredWidth: actionText.implicitWidth + Style.space(22)
    Layout.maximumWidth: parent ? parent.width : Style.space(420)
    radius: Style.space(6)
    color: primary ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, actionArea.pressed ? 0.4 : 0.2)
      : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, actionArea.pressed ? 0.18 : 0.07)
    border.width: 1
    border.color: primary ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)
    opacity: enabled ? 1 : 0.4
    clip: true
    Text {
      id: actionText
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      horizontalAlignment: Text.AlignHCenter
      text: action.text
      textFormat: Text.PlainText
      color: action.primary ? Color.accent : root.fg
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
      elide: Text.ElideRight
    }
    MouseArea { id: actionArea; anchors.fill: parent; enabled: action.enabled; onClicked: action.clicked() }
  }

  // A scrollable column for one side of a page.
  // A curve for the Scratchpad page: y = curve(x) for x in 0..1 (y in
  // 0..1), and a marker at the pen's current value (`marker` < 0 hides it).
  component CurveGraph: Canvas {
    id: graph
    property var curve: function(x) { return x }
    property real marker: -1
    property color tint: Color.accent
    property color gridFg: root.fg
    // Any change here draws the curve again.
    property var inputs: []
    Layout.fillWidth: true
    Layout.preferredHeight: Style.space(150)
    onInputsChanged: requestPaint()
    onMarkerChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onTintChanged: requestPaint()
    onGridFgChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      var w = width, h = height, pad = 4
      ctx.clearRect(0, 0, w, h)
      ctx.strokeStyle = String(Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12))
      ctx.lineWidth = 1
      for (var g = 0; g <= 4; g++) {
        var gy = pad + (h - 2 * pad) * g / 4
        ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(w, gy); ctx.stroke()
      }
      ctx.strokeStyle = String(graph.tint)
      ctx.lineWidth = 2.5
      ctx.beginPath()
      for (var i = 0; i <= 64; i++) {
        var x = i / 64
        var y = Math.max(0, Math.min(1, graph.curve(x)))
        var px = x * w, py = h - pad - y * (h - 2 * pad)
        if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py)
      }
      ctx.stroke()
      if (graph.marker >= 0) {
        var mx = Math.min(1, graph.marker)
        var my = h - pad - Math.max(0, Math.min(1, graph.curve(mx))) * (h - 2 * pad)
        ctx.strokeStyle = String(Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4))
        ctx.lineWidth = 1
        ctx.beginPath(); ctx.moveTo(mx * w, 0); ctx.lineTo(mx * w, h); ctx.stroke()
        ctx.fillStyle = String(graph.tint)
        ctx.beginPath(); ctx.arc(mx * w, my, 6, 0, 2 * Math.PI); ctx.fill()
      }
    }
  }

  component PageColumn: Flickable {
    default property alias content: col.data
    Layout.fillWidth: true
    Layout.fillHeight: true
    contentWidth: width
    contentHeight: col.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    ColumnLayout {
      id: col
      width: parent.width
      spacing: Style.space(12)
    }
  }

  component InfoRow: RowLayout {
    id: info
    property string label: ""
    property string value: ""
    Layout.fillWidth: true
    Text {
      Layout.preferredWidth: Style.space(150)
      text: info.label
      textFormat: Text.PlainText
      color: root.dim
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }
    Text {
      Layout.fillWidth: true
      text: info.value || "–"
      textFormat: Text.PlainText
      color: root.fg
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }
  }

  readonly property var deviceData: svc && svc.deviceInfo ? svc.deviceInfo.device : null
  readonly property var batteryData: svc && svc.deviceInfo ? svc.deviceInfo.battery : null
  readonly property var batteryHealth: batteryData ? Model.batteryHealth(batteryData.full, batteryData.design, strings.t) : Model.batteryHealth(0, 0, strings.t)

  ColumnLayout {
    anchors.fill: parent
    spacing: Style.space(12)

    // --------------------------------------------------- page selector
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(8)

      Flickable {
        Layout.fillWidth: true
        Layout.preferredHeight: Style.space(40)
        contentWidth: pageTabsRow.implicitWidth
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Row {
          id: pageTabsRow
          spacing: Style.space(8)

          Repeater {
            model: [
              { id: "device", label: strings.t("studio.device") },
              { id: "pen", label: strings.t("header.pen") },
              { id: "dial", label: strings.t("header.dial") },
              { id: "touch", label: strings.t("studio.touch") },
              { id: "scratchpad", label: strings.t("studio.scratchpad") }
            ]
            delegate: Rectangle {
              readonly property bool current: root.page === modelData.id
              width: root.narrow ? Math.max(Style.space(96), pageTabLabel.implicitWidth + Style.space(24)) : Style.space(130)
              height: Style.space(40)
              radius: Style.space(8)
              color: current ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
                : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, pageArea.pressed ? 0.14 : 0.05)
              border.width: current ? 2 : 1
              border.color: current ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
              Text {
                id: pageTabLabel
                anchors.centerIn: parent
                text: modelData.label
                textFormat: Text.PlainText
                color: root.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: parent.current
              }
              MouseArea { id: pageArea; anchors.fill: parent; onClicked: root.setPage(modelData.id) }
            }
          }
        }
      }

      Text {
        visible: !root.narrow
        text: root.svc && root.daemon ? Model.heroMeta(root.daemon.ready, root.svc.pen, root.svc.dial, strings.t) : ""
        textFormat: Text.PlainText
        color: root.dim
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
      Text {
        visible: !root.narrow && !!(root.daemon && root.daemon.daemonVersion)
        text: root.daemon ? "· surfaced " + root.daemon.daemonVersion : ""
        textFormat: Text.PlainText
        color: root.dim
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    // ------------------------------------------- daemon problem banner
    Rectangle {
      id: problemBanner
      readonly property bool notConnected: !!(root.daemon && !root.daemon.connected)
      readonly property bool hookMissing: !!(root.daemon && root.daemon.ready && root.daemon.status && root.daemon.status.hook_installed === false)
      readonly property bool hasError: !!(root.daemon && (root.daemon.apiError !== "" || root.daemon.lastError !== "" || root.daemon.warnings.length > 0))
      Layout.fillWidth: true
      visible: notConnected || hookMissing || hasError
      implicitHeight: bannerCol.implicitHeight + Style.space(20)
      radius: Style.space(8)
      color: Qt.rgba(root.urgent.r, root.urgent.g, root.urgent.b, 0.1)
      border.width: 1
      border.color: Qt.rgba(root.urgent.r, root.urgent.g, root.urgent.b, 0.5)

      ColumnLayout {
        id: bannerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(10)
        spacing: Style.space(6)

        RowLayout {
          Layout.fillWidth: true
          visible: problemBanner.notConnected
          Message {
            text: root.svc ? Model.daemonProblem(root.svc.daemonInstalled, strings.t) : ""
            color: root.urgent
          }
          ActionButton {
            primary: true
            text: root.svc && root.svc.daemonInstalled ? strings.t("studio.startSurfaced") : strings.t("studio.installOmarchySurface")
            onClicked: root.svc.fixDaemon()
          }
        }
        Message {
          visible: !!(root.daemon && root.daemon.apiError !== "")
          text: root.daemon ? root.daemon.apiError : ""
          color: root.urgent
        }
        Message {
          visible: !!(root.daemon && root.daemon.lastError !== "")
          text: root.daemon ? root.daemon.lastError : ""
          color: root.urgent
        }
        Message {
          visible: !!(root.daemon && root.daemon.warnings.length > 0)
          text: root.daemon ? root.daemon.warnings.join("\n") : ""
        }
        RowLayout {
          Layout.fillWidth: true
          visible: problemBanner.hookMissing
          Message {
            text: strings.t("studio.hyprlandDoesNotLoadSurface")
            color: root.urgent
          }
          ActionButton { primary: true; text: strings.t("studio.addTheHook"); onClicked: root.svc.applyHook() }
        }
      }
    }

    // ============================================================ PEN
    GridLayout {
      visible: root.page === "pen"
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: root.narrow ? 1 : 2
      columnSpacing: Style.space(14)
      rowSpacing: Style.space(14)

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: root.svc ? String(root.svc.pen.name).toUpperCase() : strings.t("studio.surfacePen")
          trailing: root.svc ? Model.stateText(root.svc.pen, strings.t) : ""
          Message {
            text: strings.t("studio.pairThePenInThe")
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.topButton")
          Repeater {
            model: Model.buttons(strings.t)
            delegate: ColumnLayout {
              id: gesture
              readonly property string choice: root.configReady && root.svc
                ? Model.buttonChoiceValue(root.config, modelData.key, root.svc.editingCommand[modelData.key] === true) : "none"
              Layout.fillWidth: true
              spacing: Style.space(6)
              ChoiceChips {
                Layout.fillWidth: true
                label: modelData.label
                enabled: root.configReady
                options: Model.buttonChoices(strings.t)
                value: gesture.choice
                onChosen: function(v) { root.svc.setButtonChoice(modelData.key, v) }
              }
              CommandField {
                visible: gesture.choice === "command"
                text: root.configReady ? Model.buttonCommand(root.config, modelData.key) : ""
                placeholder: strings.t("studio.commandForExampleRnote")
                onSubmitted: function(t) { root.svc.setButtonCommand(modelData.key, t) }
                onFocusReleased: root.focusRestoreRequested()
              }
            }
          }
        }

        // An older surfaced has no pen.side_button.
        StudioCard {
          id: sideButtonCard
          readonly property bool supported: root.configReady && root.config.pen.side_button !== undefined
          Layout.fillWidth: true
          title: strings.t("studio.sideButton")
          ChoiceChips {
            Layout.fillWidth: true
            label: strings.t("studio.pressTheSideButtonWhile")
            enabled: sideButtonCard.supported
            options: [{ value: "right-click", label: strings.t("studio.rightClick") }, { value: "none", label: strings.t("studio.nothing") }]
            value: sideButtonCard.supported ? String(root.config.pen.side_button) : "none"
            onChosen: function(v) { root.svc.setPen("side_button", v) }
          }
          Message {
            text: sideButtonCard.supported
              ? strings.t("studio.rightClickWorksInEvery")
              : strings.t("studio.updateSurfacedToUseThe")
          }
        }
      }

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.display")
          ChoiceChips {
            Layout.fillWidth: true
            label: strings.t("studio.mapThePenTo")
            enabled: root.configReady
            options: Model.monitorOptions(root.daemon ? root.daemon.monitors : [], root.configReady ? root.config.pen.output : "", "", strings.t)
            value: root.configReady ? String(root.config.pen.output) : ""
            onChosen: function(v) { root.svc.setPen("output", v) }
          }
          ChoiceChips {
            Layout.fillWidth: true
            label: strings.t("studio.orientation")
            enabled: root.configReady
            options: Model.orientationOptions()
            value: root.configReady ? String(root.config.pen.transform) : "0"
            onChosen: function(v) { root.svc.setPen("transform", Number(v)) }
          }
          ToggleRow {
            label: strings.t("studio.leftHanded")
            description: strings.t("studio.turnThePenInput180")
            enabled: root.configReady
            checked: root.configReady && root.config.pen.left_handed === true
            onToggled: root.svc.setPen("left_handed", !checked)
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.activeAreaMm0Full")
          Repeater {
            model: [
              { label: strings.t("studio.width"), setting: "active_area_size", axis: 0 },
              { label: strings.t("studio.height"), setting: "active_area_size", axis: 1 },
              { label: strings.t("studio.leftOffset"), setting: "active_area_position", axis: 0 },
              { label: strings.t("studio.topOffset"), setting: "active_area_position", axis: 1 }
            ]
            delegate: StepperRow {
              label: modelData.label
              enabled: root.configReady
              from: 0
              to: 1000
              stepSize: 5
              suffix: " mm"
              value: root.configReady ? Math.round(Number(root.config.pen[modelData.setting][modelData.axis])) : 0
              onChanged: function(v) {
                var pair = root.config.pen[modelData.setting].slice()
                pair[modelData.axis] = v
                root.svc.setPen(modelData.setting, pair)
              }
            }
          }
        }
      }
    }

    // ============================================================ DIAL
    GridLayout {
      visible: root.page === "dial"
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: root.narrow ? 1 : (root.compactDial ? 2 : 3)
      columnSpacing: Style.space(14)
      rowSpacing: Style.space(14)

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.surfaceDial")
          trailing: root.svc ? Model.stateText(root.svc.dial, strings.t) : ""
          RowLayout {
            Layout.fillWidth: true
            Message {
              text: root.daemon ? Model.dialStateText(root.daemon.dial, strings.t) : ""
              color: root.daemon && root.daemon.dial && root.daemon.dial.error ? root.urgent : root.dim
            }
            ActionButton {
              visible: !!(root.daemon && root.daemon.dial && root.daemon.dial.connected)
              text: strings.t("studio.testHaptic")
              onClicked: root.svc.testHaptic()
            }
          }
          Message {
            visible: text !== ""
            text: root.daemon ? Model.appModeText(root.daemon.dial, strings.t) : ""
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.currentMode")
          GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: Style.space(8)
            rowSpacing: Style.space(8)
            Repeater {
              model: root.dialReady ? root.config.dial.modes : []
              delegate: Rectangle {
                id: modeTile
                readonly property var info: Model.dialModeInfo(modelData, strings.t)
                readonly property bool current: !!(root.daemon && root.daemon.dial && root.daemon.dial.mode === modelData)
                Layout.fillWidth: true
                Layout.preferredHeight: Style.space(58)
                radius: Style.space(8)
                color: current ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.26)
                  : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, modeArea.pressed ? 0.16 : 0.06)
                border.width: current ? 2 : 1
                border.color: current ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)
                RowLayout {
                  anchors.fill: parent
                  anchors.margins: Style.space(10)
                  spacing: Style.space(10)
                  Text {
                    text: modeTile.info.icon
                    textFormat: Text.PlainText
                    color: modeTile.current ? Color.accent : root.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.heading + 4
                  }
                  Text {
                    Layout.fillWidth: true
                    text: modeTile.info.label
                    textFormat: Text.PlainText
                    color: root.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: modeTile.current
                    elide: Text.ElideRight
                  }
                }
                MouseArea { id: modeArea; anchors.fill: parent; onClicked: root.svc.setDialMode(modelData) }
              }
            }
          }
        }
      }

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.wheelMenuHoldTheDial")
          Repeater {
            model: Model.dialModeRows(root.dialReady ? root.config.dial.modes : [], strings.t)
            delegate: RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              opacity: modelData.enabled ? 1 : 0.55
              Text {
                Layout.preferredWidth: Style.space(26)
                text: modelData.icon
                textFormat: Text.PlainText
                color: root.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.heading
              }
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                  Layout.fillWidth: true
                  text: modelData.label
                  textFormat: Text.PlainText
                  color: root.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                }
                Text {
                  Layout.fillWidth: true
                  text: modelData.hint
                  textFormat: Text.PlainText
                  color: root.dim
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }
              ActionButton {
                text: "▲"
                enabled: modelData.position > 0
                onClicked: root.svc.moveDialMode(modelData.id, -1)
              }
              ActionButton {
                text: "▼"
                enabled: modelData.position >= 0 && modelData.position < modelData.count - 1
                onClicked: root.svc.moveDialMode(modelData.id, 1)
              }
              ToggleRow {
                Layout.fillWidth: false
                Layout.preferredWidth: Style.space(56)
                checked: modelData.enabled
                // The last mode cannot go off.
                enabled: !(modelData.enabled && modelData.count <= 1)
                onToggled: root.svc.toggleDialMode(modelData.id)
              }
            }
          }
        }
      }

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.feel")
          ToggleRow {
            label: strings.t("studio.useTheDial")
            description: strings.t("studio.useTheDialHint")
            enabled: root.dialReady
            checked: root.dialReady && root.config.dial.enabled === true
            onToggled: root.svc.setDial("enabled", !checked)
          }
          ToggleRow {
            label: strings.t("studio.radialMenu")
            description: strings.t("studio.holdToOpenARing")
            enabled: root.dialReady
            checked: root.dialReady && root.config.dial.menu === true
            onToggled: root.svc.setDial("menu", !checked)
          }
          ToggleRow {
            label: strings.t("studio.haptics")
            description: strings.t("studio.aClickAtEachDetent")
            enabled: root.dialReady
            checked: root.dialReady && root.config.dial.haptics === true
            onToggled: root.svc.setDial("haptics", !checked)
          }
          ChoiceChips {
            Layout.fillWidth: true
            label: strings.t("studio.holdTime")
            enabled: root.dialReady
            options: Model.holdOptions(root.dialReady ? root.config.dial.hold_ms : 500, strings.t)
            value: root.dialReady ? String(root.config.dial.hold_ms) : "500"
            onChosen: function(v) { root.svc.setDial("hold_ms", Number(v)) }
          }
          StepperRow {
            label: strings.t("studio.clicksPerTurn"); from: 6; to: 360; stepSize: 6
            enabled: root.dialReady
            value: root.dialReady ? Number(root.config.dial.detents) : 36
            onChanged: function(v) { root.svc.setDial("detents", v) }
          }
          StepperRow {
            label: strings.t("studio.volumeStep"); from: 1; to: 25; suffix: "%"
            enabled: root.dialReady
            value: root.dialReady ? Number(root.config.dial.volume_step) : 2
            onChanged: function(v) { root.svc.setDial("volume_step", v) }
          }
          StepperRow {
            label: strings.t("studio.brightnessStep"); from: 1; to: 25; suffix: "%"
            enabled: root.dialReady
            value: root.dialReady ? Number(root.config.dial.brightness_step) : 2
            onChanged: function(v) { root.svc.setDial("brightness_step", v) }
          }
          StepperRow {
            label: strings.t("studio.scrollLinesPerClick"); from: 1; to: 10
            enabled: root.dialReady
            value: root.dialReady ? Number(root.config.dial.scroll_lines) : 1
            onChanged: function(v) { root.svc.setDial("scroll_lines", v) }
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.appModes")
          ToggleRow {
            label: strings.t("studio.modesForEachApp")
            description: strings.t("studio.onAnAppWithA")
            enabled: root.dialReady
            checked: root.dialReady && root.config.dial.app_modes === true
            onToggled: root.svc.setDial("app_modes", !checked)
          }
          Repeater {
            model: root.dialReady && root.config.dial.app_modes === true ? root.config.dial.app_rules : []
            delegate: ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(4)
              RowLayout {
                Layout.fillWidth: true
                Text {
                  Layout.fillWidth: true
                  text: modelData.class
                  textFormat: Text.PlainText
                  color: root.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: true
                  elide: Text.ElideRight
                }
                ActionButton {
                  text: strings.t("common.delete")
                  onClicked: root.svc.setAppRules(Model.removeAppRule(root.config.dial.app_rules, index))
                }
              }
              ChoiceChips {
                Layout.fillWidth: true
                options: Model.allDialModeOptions(strings.t)
                value: String(modelData.mode)
                onChosen: function(v) { root.svc.setAppRules(Model.setAppRuleMode(root.config.dial.app_rules, index, v)) }
              }
            }
          }
          ColumnLayout {
            id: addRule
            Layout.fillWidth: true
            visible: root.dialReady && root.config.dial.app_modes === true
            spacing: Style.space(6)
            readonly property string focused: root.daemon && root.daemon.dial ? String(root.daemon.dial.window_class || "") : ""
            ActionButton {
              primary: true
              text: addRule.focused === "" ? strings.t("studio.noAppHasFocus") : strings.t("studio.addTheLastFocusedApp").arg(addRule.focused)
              enabled: addRule.focused !== "" && root.dialReady && !Model.hasAppRule(root.config.dial.app_rules, addRule.focused)
              onClicked: root.svc.addAppRule(addRule.focused)
            }
            CommandField {
              placeholder: strings.t("studio.windowClassForExampleFirefox")
              buttonText: strings.t("common.add")
              onSubmitted: function(t) { root.svc.addAppRule(t) }
              onFocusReleased: root.focusRestoreRequested()
            }
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.customMode")
          Message {
            visible: !!(root.svc && root.svc.customNeedsCommand)
            text: strings.t("studio.enterAtLeastOneCommand")
            color: root.urgent
          }
          Repeater {
            model: [
              { key: "clockwise", label: strings.t("studio.turnClockwise") },
              { key: "counterclockwise", label: strings.t("studio.turnCounterclockwise") },
              { key: "press", label: strings.t("studio.press") }
            ]
            delegate: CommandField {
              label: modelData.label
              text: root.dialReady ? String(root.config.dial.custom[modelData.key] || "") : ""
              placeholder: strings.t("studio.forExampleWtypeKRight")
              onSubmitted: function(t) { root.svc.setCustomCommand(modelData.key, t) }
              onFocusReleased: root.focusRestoreRequested()
            }
          }
        }
      }
    }

    // ============================================================ TOUCH
    GridLayout {
      visible: root.page === "touch"
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: root.narrow ? 1 : 2
      columnSpacing: Style.space(14)
      rowSpacing: Style.space(14)

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.touchscreenIptsd")
          Message {
            visible: text !== ""
            text: root.svc ? root.svc.touchProblem : ""
            color: root.svc && root.svc.touchUsable ? root.dim : root.urgent
          }
          Message {
            visible: text !== ""
            text: root.svc ? root.svc.touchError : ""
            color: root.urgent
          }
          ToggleRow {
            label: strings.t("studio.touchscreen")
            description: strings.t("studio.offTheScreenIgnoresAll")
            enabled: !!(root.svc && root.svc.touchUsable && !root.svc.touchBusy)
            checked: !!(root.svc && root.svc.touch && root.svc.touch.settings.touchscreen === true)
            onToggled: root.svc.setTouch("touchscreen")
          }
          ToggleRow {
            label: strings.t("studio.palmRejection")
            description: strings.t("studio.ignoreAllTouchWhileA")
            enabled: !!(root.svc && root.svc.touchUsable && !root.svc.touchBusy)
            checked: !!(root.svc && root.svc.touch && root.svc.touch.settings.disable_on_palm === true)
            onToggled: root.svc.setTouch("disable_on_palm")
          }
          ToggleRow {
            label: strings.t("studio.offNearThePen")
            description: strings.t("studio.ignoreAllTouchWhileThe")
            enabled: !!(root.svc && root.svc.touchUsable && !root.svc.touchBusy)
            checked: !!(root.svc && root.svc.touch && root.svc.touch.settings.disable_on_stylus === true)
            onToggled: root.svc.setTouch("disable_on_stylus")
          }
          Message {
            text: root.svc && root.svc.touchBusy
              ? strings.t("studio.waitingForThePasswordDialog")
              : strings.t("studio.touchPasswordNote")
          }
        }
      }

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.display")
          ChoiceChips {
            Layout.fillWidth: true
            label: strings.t("studio.mapTouchTo")
            enabled: root.configReady
            options: Model.monitorOptions(root.daemon ? root.daemon.monitors : [], root.configReady ? root.config.touch.output : "", strings.t("studio.automatic"), strings.t)
            value: root.configReady ? String(root.config.touch.output) : ""
            onChosen: function(v) { root.svc.setTouchOutput(v) }
          }
        }
      }
    }

    // ============================================================ DEVICE
    GridLayout {
      visible: root.page === "device"
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: root.narrow ? 1 : 2
      columnSpacing: Style.space(14)
      rowSpacing: Style.space(14)

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.accessories")
          trailing: root.svc ? root.svc.accessories.length + (root.svc.accessories.length === 1 ? " accessory" : " accessories") : ""
          Repeater {
            model: root.svc ? root.svc.accessories : []
            delegate: RowLayout {
              id: accessory
              readonly property bool low: modelData.battery >= 0 && modelData.battery <= (root.svc ? root.svc.lowBattery : 20)
              // The settings page of this accessory ("" if it has none).
              readonly property string settingsPage: Model.accessoryPage(modelData.art)
              Layout.fillWidth: true
              spacing: Style.space(12)

              // Tap a Pen or a Dial to open its settings page.
              TapHandler {
                enabled: accessory.settingsPage !== ""
                onTapped: root.setPage(accessory.settingsPage)
              }
              HoverHandler {
                enabled: accessory.settingsPage !== ""
                cursorShape: Qt.PointingHandCursor
              }

              Rectangle {
                Layout.preferredWidth: Style.space(72)
                Layout.preferredHeight: Style.space(72)
                radius: Style.space(10)
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.05)
                border.width: 1
                border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)
                AccessoryArt {
                  anchors.fill: parent
                  anchors.margins: Style.space(2)
                  art: modelData.art
                  active: modelData.connected
                }
              }

              ColumnLayout {
                Layout.fillWidth: true
                spacing: Style.space(4)
                RowLayout {
                  Layout.fillWidth: true
                  Text {
                    Layout.fillWidth: true
                    text: modelData.name
                    textFormat: Text.PlainText
                    color: root.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                  }
                  Text {
                    text: Model.accessoryStatus(modelData, strings.t)
                    textFormat: Text.PlainText
                    color: accessory.low ? root.urgent : root.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }
                }
                Rectangle {
                  Layout.fillWidth: true
                  Layout.preferredHeight: Style.space(6)
                  visible: modelData.battery >= 0
                  radius: height / 2
                  color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)
                  Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, modelData.battery / 100))
                    height: parent.height
                    radius: height / 2
                    color: accessory.low ? root.urgent : ThemeColors.green
                  }
                }
                Text {
                  Layout.fillWidth: true
                  text: [modelData.modelKey ? strings.t(modelData.modelKey, modelData.model) : (modelData.model || ""), modelData.source,
                         modelData.battery < 0 && modelData.lastBattery >= 0 ? strings.t("studio.lastBattery").arg(I18n.formatNumber(modelData.lastBattery)) : "",
                         modelData.updated ? Model.updatedText(modelData.updated, root.svc.nowMs, strings.t) : ""]
                        .filter(function(part) { return part !== "" }).join(" · ")
                  textFormat: Text.PlainText
                  color: root.dim
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }
            }
          }
          Message {
            visible: !!(root.svc && root.svc.accessories.length === 0)
            text: strings.t("studio.noPairedAccessoryFoundPair")
          }
        }
      }

      PageColumn {
        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.deviceTitle")
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(14)

            Rectangle {
              Layout.preferredWidth: Style.space(112)
              Layout.preferredHeight: Style.space(96)
              radius: Style.space(10)
              color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.05)
              border.width: 1
              border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)
              AccessoryArt {
                anchors.fill: parent
                anchors.margins: Style.space(4)
                art: Model.deviceArt(root.deviceData ? root.deviceData.product : "")
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(6)
              InfoRow { label: strings.t("studio.model"); value: root.deviceData ? root.deviceData.product : "" }
              InfoRow { label: strings.t("studio.maker"); value: root.deviceData ? root.deviceData.vendor : "" }
              InfoRow {
                label: strings.t("studio.firmwareUefi")
                value: root.deviceData ? root.deviceData.firmware + (root.deviceData.firmwareDate ? " (" + root.deviceData.firmwareDate + ")" : "") : ""
              }
            }
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.battery")
          InfoRow { label: strings.t("studio.charge"); value: root.svc ? root.svc.batteryText : "" }
          InfoRow { label: strings.t("studio.health"); value: root.batteryHealth.text }
          InfoRow {
            label: strings.t("studio.capacity")
            value: root.batteryData && root.batteryData.full > 0
              ? strings.t("studio.capacityValue").arg(I18n.formatNumber(root.batteryData.full / 1e6, 1)).arg(I18n.formatNumber(root.batteryData.design / 1e6, 1)) : ""
          }
          InfoRow { label: strings.t("studio.chargeCycles"); value: root.batteryData && root.batteryData.cycles >= 0 ? String(root.batteryData.cycles) : "" }
        }

        StudioCard {
          id: powerCard
          Layout.fillWidth: true
          title: strings.t("studio.powerModeTlp")
          readonly property bool tlp: !!(root.svc && root.svc.deviceInfo && root.svc.deviceInfo.power && root.svc.deviceInfo.power.tlp)
          ChoiceChips {
            Layout.fillWidth: true
            enabled: powerCard.tlp && !!(root.svc && !root.svc.powerBusy)
            options: Model.powerProfiles(strings.t)
            value: root.svc ? root.svc.powerProfile : ""
            onChosen: function(v) { root.svc.setPowerProfile(v) }
          }
          Message {
            visible: text !== ""
            text: root.svc ? root.svc.powerError : ""
            color: root.urgent
          }
          Message {
            text: !powerCard.tlp
              ? strings.t("studio.tlpIsNotAvailableSo")
              : (root.svc && root.svc.powerBusy ? strings.t("studio.waitingForThePasswordDialog") : strings.t("studio.powerPasswordNote"))
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.refreshRate").arg(root.svc ? root.svc.displayMonitor : "")
          ChoiceChips {
            Layout.fillWidth: true
            enabled: !!(root.svc && !root.svc.displayBusy)
            options: root.svc ? root.svc.refreshChoices : []
            value: root.svc ? root.svc.refreshValue : ""
            onChosen: function(v) { root.svc.setRefreshRate(v) }
          }
          Message {
            visible: !!(root.svc && root.svc.displayError !== "")
            text: root.svc ? root.svc.displayError : ""
            color: root.urgent
          }
          Message {
            text: "60 Hz uses less battery. The change lasts until Hyprland reloads its config."
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.screenRotation").arg(root.svc ? root.svc.displayMonitor : "")
          ChoiceChips {
            Layout.fillWidth: true
            enabled: !!(root.svc && !root.svc.displayBusy)
            options: [
              { value: "0", label: strings.t("studio.normal") }, { value: "1", label: "90\u00b0" },
              { value: "2", label: "180\u00b0" }, { value: "3", label: "270\u00b0" }
            ]
            value: root.svc ? String(root.svc.rotationValue) : "0"
            onChosen: function(v) { root.svc.setRotation(Number(v)) }
          }
          Message {
            visible: !!(root.svc && root.svc.rotationError !== "")
            text: root.svc ? root.svc.rotationError : ""
            color: root.urgent
          }
          Message {
            text: strings.t("studio.thePenAndTouchInput")
          }
        }
      }
    }

    // ======================================================= SCRATCHPAD
    // The drawing pad, with the pressure and tilt curves on the left (or on
    // top in narrow/portrait layouts): draw, and the markers show the pen's values.
    GridLayout {
      visible: root.page === "scratchpad"
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: root.narrow ? 1 : 2
      columnSpacing: Style.space(14)
      rowSpacing: Style.space(14)

      // A fixed width in landscape: with fillWidth, the layout gave the column
      // 0 px because the pad's wide toolbar asks for all the space.
      PageColumn {
        Layout.fillWidth: root.narrow
        Layout.fillHeight: !root.narrow
        Layout.preferredWidth: root.narrow ? -1 : Style.space(420)
        Layout.minimumWidth: root.narrow ? 0 : Style.space(360)
        Layout.preferredHeight: root.narrow ? Style.space(340) : -1

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.pressureCurve")
          trailing: strings.t("studio.pressureNow").arg(I18n.formatNumber(Math.round(testPad.lastPressure * 100)))
          CurveGraph {
            curve: function(x) { return Model.pressureWidth(1, x, root.svc ? root.svc.penFirmness : 1, root.svc ? root.svc.penMinWidth : 0.1) }
            inputs: [root.svc ? root.svc.penFirmness : 1, root.svc ? root.svc.penMinWidth : 0.1]
            marker: testPad.lastPressure > 0 ? testPad.lastPressure : -1
          }
          Message { text: strings.t("studio.acrossHowHardYouPress") }
          TouchSlider {
            Layout.fillWidth: true
            label: strings.t("studio.firmness")
            minimumValue: 40
            maximumValue: 400
            value: root.svc ? Math.round(root.svc.penFirmness * 100) : 100
            valueText: !root.svc ? "" : root.svc.penFirmness < 0.85 ? strings.t("studio.soft") : root.svc.penFirmness > 1.25 ? strings.t("studio.firm") : strings.t("studio.normal")
            onValueMoved: function(v) { root.svc.setPenFeel("firmness", v / 100) }
          }
          TouchSlider {
            Layout.fillWidth: true
            label: strings.t("studio.lightestLine")
            minimumValue: 2
            maximumValue: 60
            value: root.svc ? Math.round(root.svc.penMinWidth * 100) : 10
            valueText: strings.t("studio.percentOfWidth").arg(I18n.formatNumber(value))
            onValueMoved: function(v) { root.svc.setPenFeel("minWidth", v / 100) }
          }
        }

        StudioCard {
          Layout.fillWidth: true
          title: strings.t("studio.tiltCurve")
          trailing: strings.t("studio.tiltNow").arg(I18n.formatNumber(Math.round(testPad.tiltAngle)))
          CurveGraph {
            tint: ThemeColors.cyan
            // Up: the width with the lean, from 1x (bottom) to 6x (top).
            curve: function(x) {
              return (Model.tiltWidth(1, x * 90, root.svc ? root.svc.penTiltShade : 2,
                root.svc ? root.svc.penTiltFullAngle : 70, root.svc ? root.svc.penTiltStartAngle : 40) - 1) / 5
            }
            inputs: [root.svc ? root.svc.penTiltShade : 2, root.svc ? root.svc.penTiltFullAngle : 70,
              root.svc ? root.svc.penTiltStartAngle : 40]
            marker: testPad.tiltError === "" ? testPad.tiltAngle / 90 : -1
          }
          Message {
            text: testPad.tiltError === "" || testPad.tiltError === "waiting"
              ? strings.t("studio.acrossTheLean0To")
              : strings.t("studio.tiltIsNotAvailable").arg(testPad.tiltError)
          }
          TouchSlider {
            Layout.fillWidth: true
            label: strings.t("studio.shading")
            minimumValue: 0
            maximumValue: 500
            accentRole: "green"
            value: root.svc ? Math.round(root.svc.penTiltShade * 100) : 200
            valueText: value === 0 ? strings.t("studio.off") : strings.t("studio.upToTimes").arg(I18n.formatNumber((value + 100) / 100, 1))
            onValueMoved: function(v) { root.svc.setPenFeel("tiltShade", v / 100) }
          }
          TouchSlider {
            Layout.fillWidth: true
            label: strings.t("studio.shadingStartsAt")
            minimumValue: 0
            maximumValue: 75
            accentRole: "green"
            value: root.svc ? Math.round(root.svc.penTiltStartAngle) : 40
            valueText: strings.t("studio.degreesLean").arg(I18n.formatNumber(value))
            onValueMoved: function(v) { root.svc.setPenFeel("tiltStartAngle", v) }
          }
          TouchSlider {
            Layout.fillWidth: true
            label: strings.t("studio.fullShadeAt")
            minimumValue: 20
            maximumValue: 85
            accentRole: "green"
            value: root.svc ? Math.round(root.svc.penTiltFullAngle) : 70
            valueText: strings.t("studio.degreesLean").arg(I18n.formatNumber(value))
            onValueMoved: function(v) { root.svc.setPenFeel("tiltFullAngle", v) }
          }
          RowLayout {
            Layout.fillWidth: true
            Message {
              Layout.fillWidth: true
              text: strings.t("studio.theValuesChangeThePanel")
            }
            Rectangle {
              Layout.preferredWidth: resetText.implicitWidth + Style.space(24)
              Layout.preferredHeight: Style.space(40)
              radius: Style.space(8)
              color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, resetArea.pressed ? 0.16 : 0.06)
              border.width: 1
              border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.2)
              Text {
                id: resetText
                anchors.centerIn: parent
                text: strings.t("studio.reset")
                textFormat: Text.PlainText
                color: root.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
              }
              MouseArea { id: resetArea; anchors.fill: parent; onClicked: root.svc.resetPenFeel() }
            }
          }
        }
      }

      InkPad {
        id: testPad
        svc: root.svc
        curveChips: false
        Layout.fillWidth: true
        Layout.fillHeight: true
      }
    }
  }
}
