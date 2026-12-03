import QtQuick
import Quickshell
import Quickshell.Io

// The completion chime: the one piece of the service that decides whether a
// finished run may make a sound, and plays it. It is an Item with one entry
// point (`request()`) and the two inputs it cannot know itself (`enabled` and
// the state path), so the service keeps the session bookkeeping while this
// keeps the sound and the shell's two silence rules.
//
// Only the sound: the shell still owns the toast, so nothing here decides
// whether a card appears.
Item {
  id: root
  visible: false

  // The service pushes its `soundEnabled` setting in here. The name is the
  // question this file asks; a request while it is false is dropped before it
  // queues, so turning the sound off starts no read and no probe.
  property bool enabled: true

  // Where the shell keeps its Do Not Disturb flag. The service builds it from
  // HOME, because the shell's notification engine does the same (see the
  // instantiation for why that is not the XDG state home).
  property string path: ""

  readonly property string soundFile: "/usr/share/sounds/freedesktop/stereo/complete.oga"
  readonly property string soundPlayer: "paplay"

  // Case one is the shell's Do Not Disturb switch, which
  // `omarchy-shell notifications setDnd` / `toggle` drive and which the
  // shell's notification service persists as `{"dnd":false}`.
  //
  // Read when an alert is about to ring, never at startup and never watched.
  // A FileView would read the path at mount and follow every change, turning a
  // FIFO (or a symlink to /dev/zero) planted there by any same-user process
  // into a blocked or unbounded read inside the long-lived shell. Same rule as
  // the record reader: only when needed, only a plain file, only a bounded read.
  //
  // A file that is missing, empty, unreadable or malformed reads as "not
  // silent" — a broken state file must never cost an alert.
  property bool shellDnd: false

  // The read is a script the way a record read is: the checks and the read are
  // one operation bounded by `timeout`, and dd's nonblock means a special file
  // that slipped past the checks cannot hold the shell open. 4096 bytes is
  // plenty for `{"dnd":false}`; anything larger is not this file and is not
  // read at all. The checks exit 0 with nothing on stdout and a failed dd
  // exits non-zero; both make the exit handler keep the non-skipping answer.
  readonly property string quietScript: [
    "set -u",
    "# A regular file this user owns, never a link: -f follows the path and -L",
    "# then refuses it, so a symlink to a regular file is refused as well.",
    "[ -f \"$1\" ] && [ ! -L \"$1\" ] && [ -O \"$1\" ] || exit 0",
    "size=$(stat -c %s -- \"$1\" 2>/dev/null) || exit 0",
    "[ \"$size\" -le 4096 ] || exit 0",
    "# nofollow so the read does not follow a link swapped in after the checks,",
    "# nonblock so a FIFO swapped in after them cannot make it wait.",
    "dd if=\"$1\" iflag=nofollow,nonblock bs=4096 count=1 status=none 2>/dev/null"
  ].join("\n")

  function parseDnd(content) {
    try {
      var parsed = JSON.parse(String(content || ""))
      return !!parsed && typeof parsed === "object" && parsed.dnd === true
    } catch (e) {
      return false
    }
  }

  // Case two is a real fullscreen window on the display a card would land on.
  // The decision, and the paplay with it, waits for the whole batch, and an
  // alert that arrives while the batch runs is already covered by its sound.
  property bool _chimePending: false
  property int _chimeProbes: 0
  property bool fullscreenOnFocused: false
  property int _focusedMonitorId: -1
  property string _clientsJson: ""

  // The decision, named as one so the alert path reads as a question rather
  // than a chain of conditions. This mirrors the shell's own silence rules and
  // gates only the chime.
  readonly property bool chimeAllowed: root.enabled && !root.shellDnd && !root.fullscreenOnFocused

  function request() {
    if (!root.enabled) return
    // A batch already on its way will sound once; another alert inside it is
    // covered by that sound, so it must not arm a second one.
    if (root._chimeProbes > 0) return
    root._chimePending = true
    root.answerChime()
  }

  function answerChime() {
    if (!root._chimePending || root._chimeProbes > 0) return
    root._chimePending = false
    // Every batch starts from "not silent" and "not fullscreen": those are the
    // non-skipping answers, so a probe that never returns cannot outlive the
    // watchdog as a stale decision from the previous alert.
    root.shellDnd = false
    root.fullscreenOnFocused = false
    root._focusedMonitorId = -1
    root._clientsJson = ""
    root._chimeProbes = 3
    // The DnD read goes first because it is local and cheapest; the two
    // compositor queries follow, and the batch settles when all three answer or
    // the watchdog closes it.
    quietProbe.running = true
    clientsProbe.running = true
    monitorsProbe.running = true
    // A missing or wedged reader or hyprctl would otherwise hold the chime for
    // good: a Process that cannot start never exits, so not every callback
    // runs. The watchdog settles the batch as "not silent" and "not
    // fullscreen" and moves the queue on; a late probe finds it closed.
    chimeWatchdog.restart()
  }

  function finishChimeProbe() {
    // A batch the watchdog already closed is over; a late answer must not
    // chime a second time.
    if (root._chimeProbes <= 0) return
    root._chimeProbes -= 1
    if (root._chimeProbes > 0) return
    chimeWatchdog.stop()
    root.fullscreenOnFocused = root.fullscreenOnOutput(root._clientsJson, root._focusedMonitorId)
    if (root.chimeAllowed) root.playSound()
    root.answerChime()
  }

  Timer {
    id: chimeWatchdog
    interval: 1000
    repeat: false
    onTriggered: {
      if (root._chimeProbes <= 0) return
      root._chimeProbes = 0
      root.fullscreenOnFocused = false
      if (root.chimeAllowed) root.playSound()
      root.answerChime()
    }
  }

  function focusedMonitorId(content) {
    try {
      var monitors = JSON.parse(String(content || ""))
      if (!Array.isArray(monitors)) return -1
      for (var i = 0; i < monitors.length; i++) {
        var monitor = monitors[i]
        if (monitor && typeof monitor === "object" && monitor.focused === true)
          return Number(monitor.id)
      }
    } catch (e) {
      return -1
    }
    return -1
  }

  // Is a real fullscreen window on the focused monitor? Bit 2 is *true*
  // fullscreen, the same test the shell's own fullscreenOn() makes: a maximized
  // window also reports as fullscreen, and only bit 2 is one the shell steps
  // aside for. The focused monitor stands in for the target display; this only
  // gates the chime. A failing query or unparsable JSON means "not fullscreen":
  // a misbehaving tool must not silence an alert.
  function fullscreenOnOutput(clientsText, monitorId) {
    if (!(monitorId >= 0)) return false
    try {
      var clients = JSON.parse(String(clientsText || ""))
      if (!Array.isArray(clients)) return false
      for (var i = 0; i < clients.length; i++) {
        var client = clients[i]
        if (!client || typeof client !== "object") continue
        if (Number(client.monitor) !== monitorId) continue
        if ((Number(client.fullscreen) & 2) !== 0) return true
      }
    } catch (e) {
      return false
    }
    return false
  }

  Process {
    id: quietProbe
    running: false
    command: ["timeout", "-k", "2", "5", "bash", "-c", root.quietScript, "muster-quiet", root.path]
    stdout: StdioCollector { id: quietOut; waitForEnd: true }
    onExited: function(exitCode) {
      // A failed read (non-zero, timeout, missing dd) keeps "not silent": the
      // file's answer is only trusted when the whole script succeeded.
      root.shellDnd = exitCode === 0 ? root.parseDnd(quietOut.text) : false
      root.finishChimeProbe()
    }
  }

  Process {
    id: clientsProbe
    running: false
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector { id: clientsOut; waitForEnd: true }
    onExited: function(exitCode) {
      // A failed query keeps "no fullscreen", which is the non-skipping side.
      root._clientsJson = exitCode === 0 ? String(clientsOut.text || "") : ""
      root.finishChimeProbe()
    }
  }

  Process {
    id: monitorsProbe
    running: false
    command: ["hyprctl", "-j", "monitors"]
    stdout: StdioCollector { id: monitorsOut; waitForEnd: true }
    onExited: function(exitCode) {
      root._focusedMonitorId = exitCode === 0 ? root.focusedMonitorId(monitorsOut.text) : -1
      root.finishChimeProbe()
    }
  }

  function playSound() {
    if (root.soundPlayer.indexOf("mpv") !== -1)
      Quickshell.execDetached([root.soundPlayer, "--no-video", root.soundFile])
    else
      Quickshell.execDetached([root.soundPlayer, root.soundFile])
  }
}
