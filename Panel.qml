import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The popup behind the bar chip. A display: it renders whatever the plugin's
// service has discovered and forwards the two actions worth having — focus a
// session's terminal, and toggle the alerts.
Panel {
  id: root
  moduleName: "shienze.muster"
  ipcTarget: "shienze.muster"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var service: null

  // The panel's own words — the hero, the empty state, the tiles — follow the
  // language picked under Setup > Region > Language. The catalogue lives beside
  // the QML, so it ships and updates with the plugin.
  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color accentColor: Commons.Color.accent
  readonly property color urgentColor: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dimColor: Qt.darker(contentForeground, 1.35)
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family

  // The plugin's own mark, in the hero beside the name: a Material Design
  // glyph, not an omarchy brand codepoint or an agent's Nerd Font mark, so it
  // cannot be mistaken for an agent with a session. The chip's empty state uses
  // the blunter md-check_all, because the bar draws at 13px and this smudges.
  // md-format_list_checks, U+F0756.
  readonly property string brandGlyph: "󰝖"

  property int cursor: 0
  property var sessions: service && service.sessions ? service.sessions : []
  readonly property var summary: Model.summarize(sessions)

  // ------------------------------------------------------------- reveal
  //
  // The surface already grows out of the bar icon (KeyboardPanel), so the
  // content only needs a small arrival: hero and empty state fade in together,
  // and the cards rise a few pixels one after another.
  readonly property bool revealed: root.opened

  // Records that have already arrived during this opening, keyed by path. A
  // heartbeat that changes the list re-creates every delegate, and a card
  // already on screen must mount settled rather than replay its entrance; only
  // a record not on screen yet enters on its own. The path is the identity a
  // record keeps across a rebuild.
  property var arrived: ({})

  function hasArrived(session) {
    return session && session.path !== undefined && root.arrived[session.path] === true
  }

  function markArrived(session) {
    if (session && session.path !== undefined) root.arrived[session.path] = true
  }

  // A fresh opening starts the reveal from the top; the map holds one opening
  // at a time.
  onOpenedChanged: if (!root.opened) root.arrived = ({})

  // One breathing clock for the whole panel.
  //
  // The Repeater re-creates every delegate on each list change (every
  // heartbeat, every state change), so a per-card animation restarted mid-breath
  // and looked like a reset. The phase lives here instead, and a linear 0→1 ramp
  // through a cosine is continuous across the loop point *and* gives the ease.
  property real breathPhase: 0
  // `omarchy toggle animations` turns animation off for the shell
  // (Style.reduceMotion). A 0 ms infinite loop would still be a loop, so the
  // clock does not run then and the rim holds a steady halfway value: a still rim
  // still reads as "working" through the title colour and its own tint.
  readonly property real breath: Style.reduceMotion ? 0.5 : 0.5 - 0.5 * Math.cos(2 * Math.PI * breathPhase)

  NumberAnimation on breathPhase {
    running: root.opened && !Style.reduceMotion
    loops: Animation.Infinite
    from: 0
    to: 1
    duration: 3400
  }

  onSessionsChanged: if (cursor >= sessions.length) cursor = Math.max(0, sessions.length - 1)

  function open() {
    root.refresh()
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.hostWidget || root, direction)
    return false
  }

  function refresh() {
    if (service && typeof service.refresh === "function") service.refresh()
  }

  // Left click focuses a session's terminal; right click fires its alert path,
  // marked as a test. A notification click focuses too, so the surfaces match.
  function activate(session) {
    if (!session) return
    if (service && typeof service.focusSession === "function") service.focusSession(session)
  }

  function testSession(session) {
    if (!session) return
    if (service && typeof service.testAlert === "function") service.testAlert(session)
  }

  // Rewrite the widget's inline entry in ~/.config/omarchy/shell.json through
  // the shell facade, the way every shell widget persists a setting.
  function persist(newSettings) {
    var entry = { id: root.moduleName }
    // Own, safe keys only: shell.json is user-editable, and JSON.parse can give
    // an object its own __proto__ key, whose assignment would hit the prototype
    // setter instead of storing a field; constructors are not settings either.
    function dangerous(k) {
      return k === "__proto__" || k === "constructor" || k === "prototype"
    }
    function own(obj, k) {
      return Object.prototype.hasOwnProperty.call(obj, k)
    }
    for (var k in root.settings)
      if (k !== "id" && !dangerous(k) && own(root.settings, k)) entry[k] = root.settings[k]
    for (var key in newSettings)
      if (!dangerous(key) && own(newSettings, key)) entry[key] = newSettings[key]

    root.settings = entry
    if (root.hostWidget && "settings" in root.hostWidget) root.hostWidget.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  // ------------------------------------------------------------- card

  // One session. The interior is always the same grey; the state is carried by
  // the rim and the title, so a mixed list still reads.
  //
  // Type hierarchy: hero title 14 bold, folder title 12 demi, prompt 10, tiles
  // 12, empty state 11 with 1.45 leading. The card sits two steps under the hero
  // and one under `subtitle` (13). Weight, not size, carries its identity: the
  // title is always demi — the state is the colour — so an idle card stays
  // structurally equal to a working one.
  component SessionCard: BorderSurface {
    id: card
    required property var session
    required property int cardIndex
    property bool hasCursor: false

    // Entrance: the card fades in and rises six pixels. `revealed` is true once
    // the card has arrived, and the two behaviours below are one-shot — a card
    // rebuilt by a heartbeat already carries it, so nothing here animates while
    // the panel sits closed.
    property bool revealed: root.revealed && root.hasArrived(card.session)
    property bool staggered: false
    // Thirty milliseconds between cards, capped so the whole reveal lands well
    // under 250ms. A card that arrives while the panel is open enters at once.
    readonly property int revealDelay: staggered ? Math.min(cardIndex, 3) * 30 : 0

    opacity: revealed ? 1 : 0
    Behavior on opacity {
      NumberAnimation {
        duration: Style.duration(140)
        easing.type: Easing.Bezier
        easing.bezierCurve: Style.easeOut
      }
    }
    transform: Translate {
      // A translate, not the card's own y, so the layout does not move.
      y: card.revealed ? 0 : 6
      Behavior on y {
        NumberAnimation {
          duration: Style.duration(140)
          easing.type: Easing.Bezier
          easing.bezierCurve: Style.easeOut
        }
      }
    }

    readonly property bool hot: hasCursor || mouse.containsMouse
    readonly property bool running: session.state === "working"
    readonly property bool blocked: session.state === "blocked"
    readonly property bool alive: running || blocked

    // Only a working card's rim moves.
    readonly property color cardFill: Qt.rgba(root.contentForeground.r, root.contentForeground.g,
      root.contentForeground.b, hot ? 0.10 : 0.06)
    readonly property color titleColor: blocked ? root.urgentColor
      : (running ? root.accentColor : root.contentForeground)
    // The working rim's base colour; the rectangle below is the one place that
    // turns it into a rim, so there is no second border source.
    readonly property color ringColor: Qt.lighter(root.accentColor, 1.45)

    Component.onCompleted: {
      // A card already on screen when the panel opened took its stagger turn;
      // one that arrives later enters on its own, at once.
      staggered = !root.opened
      if (root.opened && !revealed) entrance.restart()
    }

    // One shot per opening: wait this card's stagger turn, then arrive. Nothing
    // runs while the panel is closed.
    SequentialAnimation {
      id: entrance
      PauseAnimation { duration: Style.duration(card.revealDelay) }
      ScriptAction {
        script: {
          card.revealed = true
          root.markArrived(card.session)
        }
      }
    }

    // Opening replays the arrival from the top; closing puts the flag back so
    // the cards fade out with the panel and get their stagger slot again.
    Connections {
      target: root
      function onOpenedChanged() {
        if (root.opened) {
          if (!card.revealed) entrance.restart()
        } else {
          card.revealed = false
          card.staggered = true
        }
      }
    }

    width: parent ? parent.width : implicitWidth
    implicitHeight: body.implicitHeight + Style.spacing.huge
    radius: Style.cornerRadius
    color: cardFill
    // The border spec carries interaction only. The session state lives on the
    // rim rectangle below, so a focused or hovered card adds a frame without
    // painting the same state rim twice.
    borderSpec: hasCursor ? Border.controlSpec("focus", root.contentForeground,
        root.accentColor, root.urgentColor)
      : (hot ? Border.controlSpec("hover-cursor", root.contentForeground,
        root.accentColor, root.urgentColor) : Border.none())
    // The interaction frame eases in and out as the cursor crosses the list
    // instead of flashing. Only its colour moves; its widths stay the spec's, so
    // a card never resizes under the pointer.
    Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

    Rectangle {
      anchors.fill: parent
      // Sit inside the interaction frame so a focused or hovered card can show
      // that frame and its own state rim together; with no interaction border
      // this is the outer edge.
      anchors.margins: Math.max(Border.top(card.borderSpec), Border.right(card.borderSpec),
        Border.bottom(card.borderSpec), Border.left(card.borderSpec))
      radius: Math.max(0, card.radius - anchors.margins)
      color: "transparent"
      // The one rim: blocked holds the urgent colour, working breathes the
      // lightened accent, idle keeps a foreground hairline. The breath lives in
      // the rectangle's opacity below, so this colour changes only with the state
      // (or cursor) and can cross-fade without restarting every frame.
      readonly property color rimColor: card.blocked ? root.urgentColor
        : (card.running ? card.ringColor : root.contentForeground)
      border.width: card.alive ? Math.max(1, Style.space(2)) : Style.spacing.hairline
      // The selected card's rim lifts a touch, so the cursor reads on the rim
      // as well as on the frame.
      border.color: card.hasCursor ? Qt.lighter(rimColor, 1.15) : rimColor
      // The breath, untouched: the same alpha the colour used to carry, now
      // multiplying a rectangle that has no fill, so it looks as it did.
      opacity: card.blocked ? 0.85
        : (card.running ? 0.22 + 0.58 * root.breath : 0.32)
      Behavior on border.color { ColorAnimation { duration: Style.duration(180) } }
      antialiasing: true
    }

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: function(m) {
        if (m.button === Qt.RightButton) root.testSession(card.session)
        else root.activate(card.session)
      }
      onContainsMouseChanged: if (containsMouse) root.cursor = card.cardIndex
    }

    Column {
      id: body
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.spacing.xxl
      anchors.rightMargin: Style.spacing.xxl
      // A token of air between the mark row and the text under it; the rows
      // themselves stay tight enough to read as one block.
      spacing: Style.spacing.md

      // The agent's own mark, then the folder it is working in. No agent name:
      // the mark says who, the folder says where.
      Item {
        width: parent.width
        implicitHeight: Math.max(agentMark.implicitHeight, folderLabelText.implicitHeight)

        Text {
          id: agentMark
          textFormat: Text.PlainText
          visible: card.session.agentIcon !== ""
          text: card.session.agentIcon
          color: card.titleColor
          // A state flip crosses the title over instead of snapping it.
          Behavior on color { ColorAnimation { duration: Style.duration(180) } }
          font.family: card.session.agentFont === "omarchy" ? "omarchy" : root.contentFontFamily
          font.pixelSize: Style.font.body
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
        }

        Text {
          id: folderLabelText
          textFormat: Text.PlainText
          width: parent.width - (agentMark.visible ? agentMark.width + Style.spacing.lg : 0)
          text: Model.folderLabel(card.session)
          color: card.titleColor
          // A state flip crosses the title over instead of snapping it.
          Behavior on color { ColorAnimation { duration: Style.duration(180) } }
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
          font.weight: Font.DemiBold
          font.letterSpacing: 0.2
          elide: Text.ElideRight
          anchors.left: agentMark.visible ? agentMark.right : parent.left
          anchors.leftMargin: agentMark.visible ? Style.spacing.lg : 0
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        // A blocked card says what kind of block it is: the catalogue entry
        // ("needs permission") comes before the writer's message, and stands
        // alone when there is none. A kind with no entry — an unknown value, or
        // a record from an older writer — is skipped, so the line never shows
        // an empty prefix or a raw key.
        readonly property string kindText: card.session.kind !== ""
          ? strings.t("kind." + card.session.kind, "") : ""
        visible: card.session.state === "blocked"
          && (card.session.message !== "" || kindText !== "")
        text: "! " + (kindText === "" ? card.session.message
          : (card.session.message === "" ? kindText : kindText + " · " + card.session.message))
        color: root.urgentColor
        font.family: root.contentFontFamily
        font.pixelSize: Style.font.bodySmall
        font.weight: Font.DemiBold
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        visible: card.session.lastPrompt !== ""
        text: "› " + Model.truncate(card.session.lastPrompt, 140)
        color: root.dimColor
        font.family: root.contentFontFamily
        font.pixelSize: Style.font.caption
        font.letterSpacing: 0.1
        elide: Text.ElideRight
      }
    }
  }

  // Two tiles split by a hairline seam: the outer corners follow the theme's
  // rounding, the inner ones stay square so the pair reads as one control.
  component SettingTile: Rectangle {
    id: tile
    required property string label
    property bool checked: false
    property bool outerLeft: false
    property bool outerRight: false
    signal clicked()

    readonly property real corner: Style.cornerRadius
    readonly property bool hot: tileMouse.containsMouse
    readonly property color fill: checked
      ? root.accentColor
      : Qt.rgba(root.contentForeground.r, root.contentForeground.g, root.contentForeground.b,
          hot ? 0.20 : 0.12)

    implicitHeight: Style.space(44)
    topLeftRadius: outerLeft ? corner : 0
    bottomLeftRadius: outerLeft ? corner : 0
    topRightRadius: outerRight ? corner : 0
    bottomRightRadius: outerRight ? corner : 0
    color: fill

    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    Text {
      anchors.centerIn: parent
      text: tile.label
      textFormat: Text.PlainText
      color: tile.checked
        ? (root.bar && root.bar.background ? root.bar.background : Commons.Color.background)
        : root.contentForeground
      font.family: root.contentFontFamily
      font.pixelSize: Style.font.body
      font.weight: tile.checked ? Font.DemiBold : Font.Medium
      font.letterSpacing: 0.5
    }

    MouseArea {
      id: tileMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tile.clicked()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(mainColumn.implicitHeight, Style.space(540))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent

      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: root.activate(root.sessions[root.cursor])
      onMoveRequested: function(dx, dy) {
        if (dy === 0) return
        root.cursor = Math.max(0, Math.min(root.sessions.length - 1, root.cursor + dy))
      }
      onTextKey: function(t) {
        if (t === "t" || t === "T") {
          if (root.sessions.length > 0) root.testSession(root.sessions[root.cursor])
          else if (root.service && root.service.testAlert) root.service.testAlert()
        }
      }

      Flickable {
        id: panelScroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: mainColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height

        Column {
          id: mainColumn
          // Keep the content one hairline off the Flickable's clip edge: a 1px
          // border exactly on that edge is dropped, so an idle card's left rim
          // vanished. Two hairlines cost nothing visible and keep rims inside.
          x: Style.spacing.hairline
          width: panelScroll.width - Style.spacing.hairline * 2
          spacing: Style.spacing.xxxl

          PanelHero {
            width: parent.width
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            title: "Muster"
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: root.brandGlyph
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.display
              }
            }
            // The hero's meta line counts sessions; the catalogue keeps the
            // cap style in English and gives zh-CN its natural wording, with
            // the counts as placeholders because the order differs by language.
            meta: root.sessions.length === 0
              ? strings.t("panel.nothingRunning")
              : (root.summary.blocked > 0
                ? strings.t("panel.needsYouWorking").arg(root.summary.blocked).arg(root.summary.working)
                : strings.t("panel.workingReady").arg(root.summary.working).arg(root.summary.idle))
            // The surface grows out of the bar on its own; the hero and the
            // empty state simply fade in behind it, together and with no slide.
            opacity: root.revealed ? 1 : 0
            Behavior on opacity {
              NumberAnimation {
                duration: Style.duration(140)
                easing.type: Easing.Bezier
                easing.bezierCurve: Style.easeOut
              }
            }
          }

          Text {
            width: parent.width
            visible: root.sessions.length === 0
            text: strings.t("panel.empty")
            textFormat: Text.PlainText
            color: root.dimColor
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            font.weight: Font.Normal
            lineHeight: 1.45
            lineHeightMode: Text.ProportionalHeight
            wrapMode: Text.WordWrap
            opacity: root.revealed ? 1 : 0
            Behavior on opacity {
              NumberAnimation {
                duration: Style.duration(140)
                easing.type: Easing.Bezier
                easing.bezierCurve: Style.easeOut
              }
            }
          }

          Column {
            width: parent.width
            spacing: Style.spacing.lg

            Repeater {
              model: root.sessions

              delegate: SessionCard {
                required property var modelData
                required property int index
                session: modelData
                cardIndex: index
                hasCursor: root.cursor === index
              }
            }
          }

          Row {
            id: tiles
            width: parent.width
            spacing: 0

            readonly property int dividerWidth: Style.spacing.hairline
            readonly property int leftWidth: Math.floor((width - dividerWidth) / 2)

            SettingTile {
              width: tiles.leftWidth
              outerLeft: true
              label: strings.t("settings.sound")
              checked: root.setting("soundEnabled", true) === true
              onClicked: root.persist({ soundEnabled: !checked })
            }

            // The pair reads as one segmented control, so the inner seam keeps
            // a split line even though the section separator is gone.
            Rectangle {
              width: tiles.dividerWidth
              height: Style.space(44)
              color: Qt.rgba(0, 0, 0, 0.28)
            }

            SettingTile {
              width: tiles.width - tiles.leftWidth - tiles.dividerWidth
              outerRight: true
              label: strings.t("settings.notification")
              checked: root.setting("notifyEnabled", true) === true
              onClicked: root.persist({ notifyEnabled: !checked })
            }
          }
        }
      }

      ScrollBar {
        id: scrollBar
        anchors.left: panelScroll.right
        anchors.leftMargin: Style.space(4)
        anchors.top: panelScroll.top
        anchors.bottom: panelScroll.bottom
        orientation: Qt.Vertical
        policy: panelScroll.interactive ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        width: Style.space(4)
        padding: 0
        size: panelScroll.height / Math.max(panelScroll.height, panelScroll.contentHeight)
        position: panelScroll.contentY / Math.max(1, panelScroll.contentHeight)

        onPositionChanged: {
          if (scrollBar.pressed) panelScroll.contentY = position * panelScroll.contentHeight
        }

        contentItem: Rectangle {
          implicitWidth: Style.space(4)
          radius: width / 2
          color: root.accentColor
          opacity: scrollBar.pressed ? 0.95 : (scrollBar.hovered ? 0.8 : (panelScroll.moving || panelScroll.flicking ? 0.65 : 0.35))

          Behavior on opacity { NumberAnimation { duration: Style.duration(150) } }
        }
      }
    }
  }
}
