import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "shienze.muster"

  // The scan + alert loop lives in the plugin's service singleton, so the
  // chip only renders what the service knows. Probe the probe counter so the
  // binding re-evaluates once the service finishes mounting.
  property int serviceProbe: 0
  readonly property var svc: {
    var probe = serviceProbe
    if (probe < 0) return null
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
  // One mark per agent that has a session, in the order the service sorted them
  // (blocked first, then working), so whatever needs attention comes first. A
  // vertical bar lists its widgets downwards, so there the marks run down the
  // bar and travel up through the one slot the chip occupies; a horizontal bar
  // runs them left to right and travels sideways. Either way every agent gets a
  // mark: the chip is one slot wide (or tall) and the marks move through it.
  // The marks are omarchy's own, taken from the menu's `setup.default.agent.*`
  // entries: no invented logos.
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

  // Every mark carries the state of its own session, the way a panel card puts
  // the state on its rim and title: blocked is the urgent colour, a running
  // agent the theme accent, an idle one plain bar text. A record that never
  // reported a state we recognise fades back instead of pretending to be idle.
  // The chip as a whole still tracks the aggregate (the button's active tint
  // below), so "something needs you" stays visible at a glance.
  function markColor(state) {
    if (state === "blocked") return bar ? bar.urgent : Commons.Color.urgent
    if (state === "working") return Commons.Color.accent
    if (state === "idle") return chipForeground
    return Util.alpha(chipForeground, 0.45)
  }

  readonly property string chipFont: bar ? bar.fontFamily : Style.font.family

  // A mark takes the same fixed slot an icon-only WidgetButton takes, so the
  // chip keeps the bar's rhythm whatever glyph it carries: omarchy's own brand
  // marks are a full em wide, a Nerd Font mark only six tenths of one, so a
  // chip sized off the glyph's advance came out wider than every neighbour
  // beside it — and narrower than all of them when the bell showed instead.
  // The slot is the padding; the mark is centred in it, as the tray's icons are.
  readonly property real markSlot: Style.bar.iconSlot

  // Long content scrolls rather than pushing the bar around: the window is one
  // slot in both directions, never wider or taller for a busier bar, and the
  // marks travel through it the way omarchy's media widget runs a long track
  // title. So the second agent already scrolls — the chip does not grow into its
  // neighbours' room, and a bar with ten sessions still reads as one icon.
  implicitWidth: horizontal
    ? markSlot
    : (bar ? bar.barSize : Style.bar.sizeHorizontal)
  implicitHeight: bar ? bar.barSize : Style.bar.sizeHorizontal

  readonly property string tooltip: {
    if (sessions.length === 0) return "No agent sessions · click for details"
    var lines = []
    for (var i = 0; i < sessions.length && i < 8; i++) {
      var session = sessions[i]
      var where = Model.folderLabel(session)
      lines.push(session.agentLabel + " · " + session.title + " · " + Model.stateLabel(session.state)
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

  IpcHandler {
    target: "shienze.muster"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function refresh(): void { root.refresh() }
    function test(): void { if (root.svc && root.svc.testAlert) root.svc.testAlert() }
    function status(): string {
      var states = []
      var details = []
      for (var i = 0; i < root.sessions.length; i++) {
        var session = root.sessions[i]
        states.push(session.agent + ":" + session.state)
        details.push({
          agent: session.agent,
          state: session.state,
          folder: Model.folderLabel(session),
          pid: session.pid,
          completedRuns: session.completedRuns,
          window: session.windowAddress,
          pane: session.herdrPane,
          tmux: session.tmuxPane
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

  // Both layouts draw the same mark, so the delegate is written once and shared:
  // a vertical bar lays the marks out in a Column, a horizontal one in a Row.
  // Each mark keeps the slot as its padding, as the tray's icons do, so two
  // marks sit as far apart as two icons of the bar do.
  Component {
    id: markDelegate

    Text {
      required property var modelData
      // A glyph mark sits in its slot, centred, like an icon on the bar. A
      // record whose agent has no glyph shows its label instead, and that label
      // keeps whatever width its text needs.
      width: Math.max(root.markSlot, implicitWidth)
      height: Math.max(root.markSlot, implicitHeight)
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: modelData === null ? Model.IDLE_GLYPH
        : (modelData.agentIcon !== "" ? modelData.agentIcon : modelData.agentLabel)
      color: modelData === null ? root.chipForeground : root.markColor(modelData.state)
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
        running: chipRow.needsScroll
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
        running: chipColumn.needsScroll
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
