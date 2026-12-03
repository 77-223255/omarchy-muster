import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "shienze.muster"

  // The chip's tooltip is its only text, and it follows the language picked
  // under Setup > Region > Language: the catalogue ships beside the QML. The
  // tooltip is a binding, so a language switch re-renders it in place.
  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // The scan + alert loop lives in the plugin's service singleton, so the
  // chip only renders what the service knows. The probe counter is read, not
  // tested (it only ever counts up), because the read is what makes the
  // binding re-evaluate once the service finishes mounting.
  property int serviceProbe: 0
  readonly property var svc: {
    serviceProbe
    if (!bar || !bar.shell || typeof bar.shell.serviceFor !== "function") return null
    return bar.shell.serviceFor(moduleName)
  }

  readonly property var sessions: svc && svc.sessions ? svc.sessions : []
  readonly property var summary: Model.summarize(sessions)
  readonly property bool anyBlocked: summary.blocked > 0
  readonly property bool anyWorking: summary.working > 0 || anyBlocked
  readonly property bool horizontal: !(bar && bar.vertical)

  // Always visible: the chip is the way into the panel, so it keeps a bell
  // instead of disappearing — a chip that vanishes is a chip you cannot click.
  //
  // One mark per agent with a session, in the service's order (blocked first),
  // so whatever needs attention comes first. The chip is one slot wide (or
  // tall) and the marks travel through it, so every agent still gets a mark —
  // downwards in a vertical bar, left to right in a horizontal one. The marks
  // are omarchy's own brand-font glyphs (U+E900–U+E923), not invented logos.
  readonly property var chipMarks: {
    var marks = []
    var seen = {}
    for (var i = 0; i < sessions.length; i++) {
      var session = sessions[i]
      if (seen[session.agent] === true) continue
      seen[session.agent] = true
      marks.push(session)
    }
    if (marks.length === 0) marks.push(null)
    return marks
  }

  // The marks are drawn twice so the travel can wrap without a gap: the
  // animation moves exactly one set and restarts, and the copy behind it means
  // the slot is never empty at the seam. One mark is not repeated — there is
  // nothing to travel past it.
  readonly property var chipLoopMarks: chipMarks.length > 1
    ? chipMarks.concat(chipMarks) : chipMarks

  // One set of marks takes this long to pass, so every mark gets its moment
  // whatever the count: two agents and ten agents both read at the same pace.
  readonly property int chipTravelMs: Math.max(6000, chipMarks.length * 2500)

  readonly property color chipForeground: bar ? bar.barForeground : Commons.Color.foreground

  // Every mark carries its own session's state, the way a card puts it on the
  // rim and title: blocked urgent, working accent, idle plain bar text. An
  // unknown state fades back instead of pretending to be idle, while the chip
  // as a whole still tracks the aggregate (the button's active tint below).
  function markColor(state) {
    if (state === "blocked") return bar ? bar.urgent : Commons.Color.urgent
    if (state === "working") return Commons.Color.accent
    if (state === "idle") return chipForeground
    return Util.alpha(chipForeground, 0.45)
  }

  readonly property string chipFont: bar ? bar.fontFamily : Style.font.family

  // A mark takes the same fixed slot an icon-only WidgetButton takes, so the
  // chip keeps the bar's rhythm whatever glyph it carries: brand marks are a
  // full em wide, a Nerd Font mark six tenths, so sizing off the advance made
  // the chip wider than its neighbours — or narrower when the bell showed. The
  // slot is the padding; the mark is centred in it, as the tray's icons are.
  readonly property real markSlot: Style.bar.iconSlot

  // Long content scrolls rather than pushing the bar around: the window is one
  // slot in both directions, so a busier bar never grows and ten sessions still
  // read as one icon.
  implicitWidth: horizontal
    ? markSlot
    : (bar ? bar.barSize : Style.bar.sizeHorizontal)
  implicitHeight: bar ? bar.barSize : Style.bar.sizeHorizontal

  readonly property string tooltip: {
    if (sessions.length === 0) return strings.t("chip.tooltipEmpty")
    var lines = []
    for (var i = 0; i < sessions.length && i < 8; i++) {
      var session = sessions[i]
      var where = Model.folderLabel(session)
      // The state word comes from the catalogue, with Model's English word as
      // the fallback so an unknown state (or a catalogue missing the entry)
      // still says something.
      lines.push(session.agentLabel + " · " + session.title + " · "
        + strings.t("state." + session.state, Model.stateLabel(session.state))
        + (where !== "" ? " · " + where : ""))
    }
    if (sessions.length > 8) lines.push("…")
    return lines.join("\n")
  }

  function pushSettings() {
    if (svc && "settings" in svc) svc.settings = settings || ({})
  }

  onSvcChanged: {
    pushSettings()
    injectPanel()
  }
  onSettingsChanged: {
    pushSettings()
    injectPanel()
  }
  onBarChanged: injectPanel()
  Component.onCompleted: pushSettings()

  Timer {
    interval: 2000
    repeat: true
    running: root.svc === null
    onTriggered: root.serviceProbe++
  }

  // Contract for shell.summon / hide / toggle and Bar panel routing.
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function togglePanel() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function refresh() {
    if (svc && typeof svc.refresh === "function") svc.refresh()
  }

  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("service" in target) target.service = root.svc
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  // A jump is reachable from IPC the way a test alert is, and each one spawns
  // bash, timeout and a multiplexer or compositor command — a fork amplifier
  // for any same-user process or repeating keybinding. One jump per second.
  property real _lastFocusAt: 0
  property int focusMinIntervalMs: 1000

  IpcHandler {
    target: "shienze.muster"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function refresh(): void { root.refresh() }
    function test(): void { if (root.svc && root.svc.testAlert) root.svc.testAlert() }
    // Jump to a session without the panel — the same code a card's left click
    // and a notification's click run. The argument is typed because the IPC
    // layer refuses an untyped one: the panel index `status` lists (`"0"`), or
    // the address a session is focused by (`0x…` window, `%3` tmux pane,
    // `w1:p2` herdr pane), resolved now instead of by a number that a new
    // session can shift. Anything else means the first blocked session, then
    // the first session.
    function focus(target: string): void {
      if (!root.svc || !root.svc.focusSession) return
      // The limit is checked before anything is resolved, so a burst costs a
      // comparison each; it is stamped only on the jump itself, below, because
      // a target that resolves to no session spawns nothing and must not spend
      // the budget.
      var now = Date.now()
      if (now - root._lastFocusAt < root.focusMinIntervalMs) return
      var asked = String(target).trim()
      var index = -1
      if (/^[0-9]{1,3}$/.test(asked)) {
        index = Number(asked)
      } else if (asked !== "") {
        // More than one record can name the same address — a multiplexer pane
        // outlives the agent in it, and a dead record lingers until it goes
        // stale — so the freshest match wins: that is the session still being
        // written, and the stale one would only address a server that is gone.
        var newest = -1
        for (var i = 0; i < root.sessions.length; i++) {
          var session = root.sessions[i]
          if (session.windowAddress !== asked && session.herdrPane !== asked
              && session.tmuxPane !== asked) continue
          if (Number(session.updatedAt) >= newest) { newest = Number(session.updatedAt); index = i }
        }
      } else {
        for (var j = 0; j < root.sessions.length; j++) {
          if (root.sessions[j].state === "blocked") { index = j; break }
        }
        if (index < 0 && root.sessions.length > 0) index = 0
      }
      if (index < 0 || index >= root.sessions.length) return
      root._lastFocusAt = now
      // Only the session record reaches the service — never `target` — so the
      // caller chooses which session to jump to, not what the command is built
      // from.
      root.svc.focusSession(root.sessions[index])
    }
    function status(): string {
      var states = []
      var details = []
      for (var i = 0; i < root.sessions.length; i++) {
        var session = root.sessions[i]
        states.push(session.agent + ":" + session.state)
        details.push({
          agent: session.agent,
          state: session.state,
          kind: session.kind,
          folder: Model.folderLabel(session),
          pid: session.pid,
          completedRuns: session.completedRuns,
          window: session.windowAddress,
          pane: session.herdrPane,
          herdrSocket: session.herdrSocket,
          tmux: session.tmuxPane,
          tmuxSocket: session.tmuxSocket
        })
      }
      return JSON.stringify({
        service: root.svc !== null,
        sessions: root.sessions.length,
        states: states,
        details: details
      })
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    hasVisualContent: true
    labelVisible: false
    keepSpace: true
    active: root.anyWorking
    activeColor: root.anyBlocked ? (root.bar ? root.bar.urgent : Commons.Color.urgent) : Commons.Color.accent
    tooltipText: root.tooltip

    onPressed: function(b) {
      if (b === Qt.MiddleButton) {
        if (root.svc && root.svc.testAlert) root.svc.testAlert()
      } else if (b === Qt.LeftButton) {
        root.togglePanel()
      }
    }
  }

  // Both layouts draw the same mark, so the delegate is shared: a vertical bar
  // lays the marks out in a Column, a horizontal one in a Row.
  Component {
    id: markDelegate

    Text {
      required property var modelData
      // A glyph sits centred in its slot, like a bar icon; a record whose agent
      // has no glyph shows its label at whatever width the text needs.
      width: Math.max(root.markSlot, implicitWidth)
      height: Math.max(root.markSlot, implicitHeight)
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: modelData === null ? Model.IDLE_GLYPH
        : (modelData.agentIcon !== "" ? modelData.agentIcon : modelData.agentLabel)
      color: modelData === null ? root.chipForeground : root.markColor(modelData.state)
      // A state flip crosses the mark over instead of snapping it: blocked →
      // urgent, working → accent, idle → bar text. The travel above is left
      // alone; this only eases the colour.
      Behavior on color { ColorAnimation { duration: Style.duration(160) } }
      font.family: modelData && modelData.agentFont === "omarchy" ? "omarchy" : root.chipFont
      font.pixelSize: Style.bar.iconFont
      renderType: Text.NativeRendering
    }
  }

  Item {
    id: labelClip
    anchors.centerIn: parent
    // One slot, always: the room the bar gives a single icon. The marks travel
    // through it — sideways in a horizontal bar, up in a vertical one — because
    // growing the chip instead would push every widget beside (or below) it.
    width: root.markSlot
    height: root.markSlot
    clip: true

    Row {
      id: chipRow
      visible: root.horizontal
      anchors.verticalCenter: parent.verticalCenter
      spacing: 0

      readonly property bool needsScroll: root.horizontal && implicitWidth > labelClip.width

      NumberAnimation on x {
        // `omarchy toggle animations` (Style.reduceMotion) turns motion off for
        // the whole shell. A 0-duration infinite loop would still be a loop —
        // a strobe instead of a scroll — so the travel does not run at all, and
        // the chip keeps its first mark in the slot.
        running: chipRow.needsScroll && !Style.reduceMotion
        loops: Animation.Infinite
        // Half of the row is the second copy, so one set is the distance that
        // brings the row back to where it started.
        duration: root.chipTravelMs
        from: 0
        to: -chipRow.implicitWidth / 2
        easing.type: Easing.Linear
        // Without this the row keeps whatever x it had when the scrolling
        // stopped (the list shrinking below the window is the common case),
        // leaving the marks parked off-screen.
        onRunningChanged: if (!running) chipRow.x = 0
      }

      Repeater {
        model: root.chipLoopMarks
        delegate: markDelegate
      }
    }

    Column {
      id: chipColumn
      visible: !root.horizontal
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 0

      readonly property bool needsScroll: !root.horizontal && implicitHeight > labelClip.height

      NumberAnimation on y {
        // Same reason as the horizontal row above: with motion reduced the
        // chip stays on its first mark rather than strobing through all of them.
        running: chipColumn.needsScroll && !Style.reduceMotion
        loops: Animation.Infinite
        duration: root.chipTravelMs
        from: 0
        to: -chipColumn.implicitHeight / 2
        easing.type: Easing.Linear
        onRunningChanged: if (!running) chipColumn.y = 0
      }

      Repeater {
        model: root.chipLoopMarks
        delegate: markDelegate
      }
    }
  }
}
