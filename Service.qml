import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model
import "Walk.js" as Walk

// The single source of truth for agent sessions: a headless singleton, so
// exactly one instance exists however many monitors the shell renders. Bar
// widgets read `sessions` and push their settings in; the completion sound and
// notification fire here, once, because a bar surface exists per monitor.
//
// Records are files: any integration — the pi bridge, muster-report, a future
// hook — writes one JSON object per session into the sessions directory, and
// this service discovers, watches and reacts to them, never guessing a state.
Item {
  id: root
  visible: false

  // Pushed by the bar widget (a service gets no inline shell.json entry).
  property var settings: ({})

  // The alert text goes into the engine's card, which this plugin never sees, so
  // it follows Setup > Region > Language like the shell's own cards. Translations
  // watches the catalogue files, so a language switch reaches the next alert (and
  // every binding) without a shell restart.
  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property string home: Quickshell.env("HOME") || ""
  // One vetted base for every path this plugin owns, so the scan, the setup
  // walk, the readers and the marks cannot disagree about where it is.
  readonly property string stateBase: Model.stateBase(Quickshell.env("XDG_STATE_HOME") || "", root.home)
  readonly property string stateDir: root.stateBase + "/omarchy/muster/sessions"

  // The completion toast cannot set its own font: it draws in omarchy's
  // notification font, where omarchy's brand glyphs (U+E900–U+E923) collide with
  // Nerd Font codepoints — U+E901 is a "cP", not pi. So every mark is a tiny SVG
  // handed over as an image, which also lets its fill follow the theme.
  readonly property string marksDir: root.stateBase + "/omarchy/muster/marks"
  // The marks are ours, so the fill is ours too: they mirror the bar/panel
  // palette — blocked urgent, working accent, idle the notification text
  // colour. (org.freedesktop.Notifications itself has no colour field.)
  readonly property color notificationText: Commons.Color.notifications.text
  readonly property color notificationAccent: Commons.Color.accent
  readonly property color notificationUrgent: Commons.Color.urgent
  onNotificationTextChanged: root.writeMarks()
  onNotificationAccentChanged: root.writeMarks()
  onNotificationUrgentChanged: root.writeMarks()

  function hexColor(c) {
    function pair(v) {
      var n = Math.round(Math.max(0, Math.min(1, Number(v))) * 255).toString(16)
      return n.length < 2 ? "0" + n : n
    }
    return "#" + pair(c.r) + pair(c.g) + pair(c.b)
  }

  // One line per agent: id, font family, codepoint, in Model.js's AGENTS order;
  // tests/security.py fails if the tables disagree. Brand marks use omarchy's
  // font, the rest the monospace alias. The write threat and the O_EXCL staging
  // are explained at the staging comment below; the marks hold no session data,
  // so they stay world-readable.
  readonly property string markScript: [
    "set -u",
    "dir=\"$1\"; text=\"$2\"; accent=\"$3\"; urgent=\"$4\"; b=\"$5\"",
    "umask 022",
    "[[ $b == /* ]] || { echo \"muster: the state path must be absolute\" >&2; exit 1; }",
    "[ \"$dir\" = \"$b/omarchy/muster/marks\" ] || { echo \"muster: unexpected marks path $dir\" >&2; exit 1; }",
    // The walk's threat model is Walk.js's header; it is shared with the other
    // scripts.
    Walk.STEP,
    "cd -P -- \"$b\" 2>/dev/null || { echo \"muster: cannot enter $b\" >&2; exit 1; }",
    "step omarchy || exit 1",
    "step muster || exit 1",
    "step marks || exit 1",
    "# The staging file is created by the same open that writes it, with O_EXCL:",
    "# a name that already exists — including one pre-created as a hardlink —",
    "# makes the open fail rather than be followed or truncated, so there is no",
    "# window between creating the name and writing to it. mktemp followed by a",
    "# separate redirect-by-name had exactly that window, and O_NOFOLLOW does not",
    "# close it because a hardlink is not a symlink. The mode comes from the",
    "# umask, so nothing has to chmod the path afterwards (a chmod by name is the",
    "# same reopen window), and the rename only ever moves a directory entry.",
    "rand=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \\n') || exit 1",
    "write() {",
    "  name=\"$1\"; font=\"$2\"; code=\"$3\"; fill=\"$4\"; y=\"$5\"",
    "  local n=0 cand tmp=\"\"",
    "  while [ -z \"$tmp\" ]; do",
    "    n=$((n + 1))",
    "    [ \"$n\" -le 5 ] || return 1",
    "    cand=\".mark.$rand.$n\"",
    "    printf \"%s\" \"<svg xmlns='http://www.w3.org/2000/svg' width='64' height='64' viewBox='0 0 64 64'><text x='32' y='$y' font-family='$font' font-size='56' text-anchor='middle' fill='$fill'>&#x$code;</text></svg>\" | dd of=\"$cand\" conv=excl status=none 2>/dev/null && tmp=\"$cand\"",
    "  done",
    "  mv -T -f -- \"$tmp\" \"$name.svg\"",
    "}",
    "mark() { write \"$1\" \"$2\" \"$3\" \"$text\" \"$4\"; write \"$1-working\" \"$2\" \"$3\" \"$accent\" \"$4\"; write \"$1-blocked\" \"$2\" \"$3\" \"$urgent\" \"$4\"; }",
    "mark pi omarchy E901 60",
    "mark opencode omarchy E902 60",
    "mark omp omarchy E903 60",
    "mark grok omarchy E904 60",
    "mark codex omarchy E905 60",
    "mark ori omarchy E909 60",
    "mark hermes omarchy E90A 60",
    "mark openclaw omarchy E90C 60",
    "mark cursor-agent omarchy E90D 60",
    "mark claude omarchy E90E 60",
    "mark qwen omarchy E910 60",
    "mark dsh omarchy E911 60",
    "mark mcode omarchy E912 60",
    "mark goose omarchy E913 60",
    "mark kiro-cli omarchy E914 60",
    "mark mistral omarchy E915 60",
    "mark freebuff omarchy E916 60",
    "mark kilo omarchy E917 60",
    "mark devin omarchy E918 60",
    "mark amp omarchy E919 60",
    "mark commandcode omarchy E91A 60",
    "mark phantombot omarchy E91B 60",
    "mark agy omarchy E91C 60",
    "mark kimi omarchy E91D 60",
    "mark crush omarchy E91E 60",
    "mark muse omarchy E91F 60",
    "mark copilot monospace F4B8 54"
  ].join("\n")

  function writeMarks() {
    // The colour bindings run before the setup walk, whose mkdir uses umask 077;
    // a mark written first would create …/omarchy group-traversable. Wait.
    if (!root._setupDone) return
    if (markWriter.running) {
      root._marksPending = true
      return
    }
    markWriter.running = true
  }

  property bool _setupDone: false
  property int _setupAttempts: 0
  property bool _watchPending: false
  property string _watchDirId: ""
  property bool _marksPending: false

  // Reassigned wholesale on every change so QML bindings re-evaluate.
  property var sessions: []

  // ------------------------------------------------------------- settings

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  // Only these two are user-facing; everything else is a constant, because a
  // stray setting that silences an alert is worse than tweaking a line.
  readonly property bool soundEnabled: setting("soundEnabled", true) === true
  readonly property bool notifyEnabled: setting("notifyEnabled", true) === true
  // Off by default: the content toast puts title and prompt in the sender's argv
  // and the engine's on-disk history, exposed to anything reading either.
  readonly property bool notifyContentEnabled: setting("notifyContent", false) === true

  readonly property int refreshIntervalSec: 2    // fallback rescan cadence; inotifywait makes new records instant
  readonly property int staleAfterSec: 120       // forget a record whose writer stopped (heartbeat is 30s)
  readonly property int debounceMs: 2000         // collapse several sessions finishing together
  readonly property int testAlertMinIntervalMs: 1000  // one test alert per second, at most

  // ----------------------------------------------------------------- chime
  // The chime's rules live in Chime.qml; it gets the sound switch and quiet path.
  Chime {
    id: chime
    enabled: root.soundEnabled
    // The shell's engine hardcodes HOME + "/.local/state/omarchy/notifications"
    // for quiet.json (see shell/plugins/notifications/Service.qml), so this must
    // be built from HOME too. With a non-default XDG_STATE_HOME the two differ,
    // and the chime would ring straight through Do Not Disturb.
    path: root.home + "/.local/state/omarchy/notifications/quiet.json"
  }

  // ------------------------------------------------------------ discovery

  property var recordPaths: []
  property var _seen: ({})

  function refresh() {
    // Nothing is safe to list until the setup walk has vetted the directory.
    if (!root._setupDone) return
    if (!listProcess.running) listProcess.running = true
  }

  // One inotify line is "<events>\t<name>". A changed record is reloaded here,
  // so a content change is seen even when mtime and size did not move.
  function onWatchEvent(line) {
    // Slice past the event tab rather than split("\t")[1]: a record name may
    // itself contain a tab, and split would keep only the first fragment.
    var raw = String(line)
    var cut = raw.indexOf("\t")
    var name = cut >= 0 ? raw.slice(cut + 1) : ""
    if (name.slice(-5) === ".json") {
      var path = String(root.stateDir) + "/" + name
      for (var i = 0; i < recordInstantiator.count; i++) {
        var watcher = recordInstantiator.objectAt(i)
        if (watcher && String(watcher.path) === path) watcher.reloadToken++
      }
    }
    // Coalesce a storm of events into one scan; see the pending timer below.
    root._watchPending = true
  }

  // Creates and vets the state directory chain, retried a bounded number of
  // times so a transient failure or a planted symlink does not strand the
  // plugin; the exit handler decides whether the attempt succeeded.
  function startSetup() {
    if (root._setupDone || mkdirProcess.running) return
    if (root._setupAttempts >= 4) return
    root._setupAttempts += 1
    mkdirProcess.running = true
  }

  Component.onCompleted: {
    // mkdirProcess owns the chain and creates it with umask 077; the first scan
    // and the marks start from its exit handler, so nothing runs under a
    // different umask or against a missing path.
    root.startSetup()
  }

  // Creates and vets the two directories the plugin owns, one level at a time.
  // Records hold the prompt and cwd, so sessions stays owner-only, and every
  // created component must be a real directory owned by this user (a symlink
  // would move it, records included, out of the state home). The state home is
  // never checked, and the walk's threat model is Walk.js's.
  readonly property string mkdirScript: [
    "set -u",
    "b=\"$1\"",
    "[[ $b == /* ]] || { echo \"muster: the state path must be absolute\" >&2; exit 1; }",
    "umask 077",
    "# The state home itself may not exist yet and may legitimately be a link:",
    "# a user who symlinks XDG_STATE_HOME into a dotfiles repo meant to.",
    "[ -d \"$b\" ] || mkdir -p -- \"$b\" || { echo \"muster: cannot create $b\" >&2; exit 1; }",
    // The walk's threat model is Walk.js's header; it is shared with the other
    // scripts.
    Walk.STEP,
    "# Only plain files are ever deleted here, never a link or a special file, and",
    "# the directory is pinned before the delete, which is the one thing in this",
    "# script that cannot be undone.",
    "prune() {",
    "  find -- . -maxdepth 1 -type f -name '*.json' -mtime +7 -delete 2>/dev/null || true",
    "  find -- . -maxdepth 1 -type f \\( -name '.muster.*' -o -name '.mark.*' -o -name '*.tmp' \\) -mmin +60 -delete 2>/dev/null || true",
    "}",
    "walk_to() {",
    "  cd -P -- \"$b\" 2>/dev/null || { echo \"muster: cannot enter $b\" >&2; return 1; }",
    "  step omarchy || return 1",
    "  step muster || return 1",
    "  step \"$1\" || return 1",
    "}",
    "walk_to sessions || exit 1",
    "# The records hold prompts and stay owner-only; the marks next to them are",
    "# generated SVGs with no session data and stay readable.",
    "chmod 700 . 2>/dev/null || true",
    "[ \"$(stat -c %a . 2>/dev/null)\" = 700 ] || echo \"muster: the records directory is not owner-only; records may be readable by other users\" >&2",
    "prune",
    "# Re-entered from the state home rather than from .. : .. is the current",
    "# directory's parent pointer, which a rename can change, so it is not the",
    "# inode that was pinned.",
    "walk_to marks || exit 1",
    "chmod 755 . 2>/dev/null || true",
    "prune"
  ].join("\n")

  // Re-vets the sessions directory on every scan: the startup walk proves the
  // path once, but a same-user writer can swap a component for a symlink and
  // redirect the listing and every read. Field order and the timeout are
  // explained in listProcess below.
  readonly property string listScript: [
    "set -u",
    "b=\"$1\"",
    "[[ $b == /* ]] || exit 1",
    // The walk is Walk.js's; it is shared with the other scripts.
    Walk.STEP_SILENT,
    "cd -P -- \"$b\" 2>/dev/null || exit 1",
    "step omarchy || exit 1",
    "step muster || exit 1",
    "step sessions || exit 1",
    "# The vetted directory's identity, so the service can notice a later swap or",
    "# recreation and restart its inotify watch instead of watching a dead inode.",
    "printf '#dir %s\\n' \"$(stat -c '%d:%i' . 2>/dev/null)\"",
    "find -- . -maxdepth 1 -type f -name '*.json' ! -name $'*\\n*' -printf '%T@\\t%s\\t%f\\n' 2>/dev/null | sort -k1,1nr | head -n 256"
  ].join("\n")

  Process {
    id: mkdirProcess
    running: false
    command: ["timeout", "-k", "2", "30", "bash", "-c", root.mkdirScript, "muster-mkdir",
      root.stateBase]
    // The marks live in a directory this script creates, so they are rewritten
    // once it exists; only watch it once it is ours.
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        // Retry a bounded number of times; see startSetup.
        if (root._setupAttempts < 4) setupRetry.restart()
        else console.warn("muster", "state directory setup failed after retries; session monitoring is off until the next shell restart")
        return
      }
      root._setupDone = true
      inotifyProbe.running = true
      root.writeMarks()
      root.refresh()
    }
  }

  Process {
    id: markWriter
    running: false
    // A colour change during a run is remembered, not dropped: the toast must
    // not point at a mark that never got written.
    onExited: {
      if (root._marksPending) {
        root._marksPending = false
        root.writeMarks()
      }
    }
    command: ["timeout", "-k", "2", "30", "bash", "-c", root.markScript, "muster-marks", root.marksDir,
      root.hexColor(root.notificationText), root.hexColor(root.notificationAccent),
      root.hexColor(root.notificationUrgent), root.stateBase]
  }

  // The scan tick can lag a new record by up to refreshIntervalSec; a directory
  // watch closes that gap. inotifywait is optional — without it the scan below
  // is still the fallback.
  Process {
    id: inotifyProbe
    running: false
    command: ["bash", "-c", "command -v inotifywait >/dev/null 2>&1"]
    onExited: function(exitCode) { if (exitCode === 0) watchProcess.running = true }
  }

  Process {
    id: watchProcess
    running: false
    // Content changes are watched too, not only renames: a writer that rewrites
    // in place and restores the mtime would never be re-read by the scan. The
    // event names the file, so exactly that record is re-read.
    command: ["inotifywait", "-m", "-q", "-e", "create", "-e", "delete",
      "-e", "moved_to", "-e", "moved_from", "-e", "modify", "-e", "close_write",
      "--format", "%e\t%f", "--", root.stateDir]
    stdout: SplitParser { onRead: line => root.onWatchEvent(line) }
    // If the watch dies (directory replaced, inotifywait killed), keep trying.
    onExited: watchRetry.restart()
    // `--` so a state path that begins with a dash (a relative XDG_STATE_HOME)
    // is a watch root, not an option.
  }

  Timer {
    id: watchRetry
    interval: 5000
    onTriggered: if (!watchProcess.running) watchProcess.running = true
  }

  Timer {
    id: setupRetry
    interval: 5000
    onTriggered: root.startSetup()
  }

  Timer {
    // One scan per burst of watch events. Driven by the pending flag, so the
    // timer only exists while a scan is owed and an idle widget spawns nothing.
    interval: 250
    running: root._watchPending
    repeat: false
    onTriggered: {
      if (root._watchPending) {
        root._watchPending = false
        root.refresh()
      }
    }
  }

  Timer {
    // With a live watch this is not the discovery path: it is what ages a record
    // past staleAfterSec (a stopped writer sends no event) and what keeps
    // scanning when the watch died without exiting. Without a watch it is the
    // whole fallback, at the cheap cadence; either way one tick is one scan.
    interval: watchProcess.running ? 15000 : root.refreshIntervalSec * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Process {
    id: listProcess
    running: false
    // The timeout bounds a filesystem that stops answering; without it `running`
    // stays true and every later scan is blocked. The listing drops a name with
    // a newline, caps at 256 newest-first so a flood cannot make the shell watch
    // an unbounded set, and uses mtime+size (mtime alone can be preserved) so a
    // scan reloads only changed records.
    command: ["timeout", "-k", "2", "5", "bash", "-c", root.listScript,
      "muster-list", root.stateBase]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyListing(text)
    }
  }

  // path -> mtime from the last listing, so an unchanged record is not read
  // again on a plain scan tick.
  property var _mtimes: ({})

  function applyListing(output) {
    var prefix = String(root.stateDir) + "/"
    var paths = []
    var mtimes = {}
    var lines = String(output || "").split("\n")
    var dirId = ""
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i]
      if (line === "") continue
      if (line.indexOf("#dir ") === 0) { dirId = line.slice(5); continue }
      // Fixed fields: mtime, size, name; the name is last and may contain tabs.
      var t1 = line.indexOf("\t")
      if (t1 <= 0) continue
      var t2 = line.indexOf("\t", t1 + 1)
      if (t2 <= t1) continue
      var name = line.slice(t2 + 1)
      if (name === "" || name.indexOf("/") !== -1 || name.slice(-5) !== ".json") continue
      var path = prefix + name
      paths.push(path)
      mtimes[path] = line.slice(0, t1) + "\t" + line.slice(t1 + 1, t2)
    }
    paths.sort()

    // A replaced directory leaves inotifywait on a dead inode (it never exits,
    // so watchRetry never fires): restart the watch when the vetted id moves.
    if (dirId !== "" && root._watchDirId !== "" && dirId !== root._watchDirId && watchProcess.running) {
      watchProcess.running = false
      watchRetry.restart()
    }
    if (dirId !== "") root._watchDirId = dirId

    var previous = root._mtimes
    var pathsChanged = JSON.stringify(paths) !== JSON.stringify(root.recordPaths)
    root._mtimes = mtimes
    if (pathsChanged) recordPaths = paths
    // A new path is read when its Record mounts; only a moved mtime needs a reload.
    for (var j = 0; j < recordInstantiator.count; j++) {
      var watcher = recordInstantiator.objectAt(j)
      if (!watcher) continue
      var current = String(watcher.path || "")
      if (current !== "" && previous[current] !== mtimes[current]) watcher.reloadToken++
    }
  }

  Instantiator {
    id: recordInstantiator
    model: root.recordPaths

    delegate: Record {
      required property var modelData
      path: modelData
      stateBase: root.stateBase
      onRecordChanged: root.scheduleRebuild()
    }

    onObjectAdded: root.scheduleRebuild()
    onObjectRemoved: root.scheduleRebuild()
  }

  // A burst of record reads arrives as many signals in one event turn; rebuilding
  // per signal is O(n²) in readers and reorders the list repeatedly. One
  // zero-delay pass after the burst is the same answer for less work.
  function scheduleRebuild() {
    rebuildTimer.restart()
  }

  Timer {
    id: rebuildTimer
    interval: 0
    repeat: false
    onTriggered: root.rebuild()
  }

  // ------------------------------------------------------------- sessions

  function rebuild() {
    var now = Date.now()
    // One live session per agent process: a stale record left behind by a
    // crash, or a hand-copied file, must not show up as a second session.
    var byKey = ({})
    var order = []
    for (var i = 0; i < recordInstantiator.count; i++) {
      var watcher = recordInstantiator.objectAt(i)
      if (!watcher) continue
      var session = Model.normalizeRecord(watcher.record, watcher.path)
      if (!session) continue
      if (Model.isStale(session, now, root.staleAfterSec)) continue
      var key = session.pid > 0 ? ("pid:" + session.pid) : ("path:" + session.path)
      var existing = byKey[key]
      if (!existing) {
        byKey[key] = session
        order.push(key)
        continue
      }
      if (session.updatedAt > existing.updatedAt
          || (session.updatedAt === existing.updatedAt && session.seq > existing.seq))
        byKey[key] = session
    }

    var collected = []
    for (var k = 0; k < order.length; k++) collected.push(byKey[order[k]])
    collected = Model.sortSessions(collected)
    // A card id is only useful while its session is listed: forget a gone
    // record's id so a later one cannot inherit it. The test card has no session.
    var live = ({})
    for (var p = 0; p < collected.length; p++) live[collected[p].path] = true
    var ids = root._notificationIds
    for (var known in ids)
      if (live[known] !== true) delete ids[known]
    root.detectCompletions(collected, now)

    var signature = root.signature(collected)
    if (signature === root._signature) return
    root._signature = signature
    root.sessions = collected
  }

  property string _signature: ""

  function signature(list) {
    // JSON, not a separator join: a crafted name containing the separator could
    // otherwise make two different session sets look identical and suppress the
    // UI update.
    var parts = []
    for (var i = 0; i < list.length; i++) {
      var session = list[i]
      parts.push(JSON.stringify([session.path, session.agent, session.state,
        session.completedRuns, session.updatedAt, session.name, session.message,
        session.lastPrompt, session.cwd, session.project]))
    }
    return parts.join("\n")
  }

  // ------------------------------------------------------------- alerts

  property real _lastAlertAt: 0
  property var _alertTimes: []
  readonly property int alertBurstLimit: 10
  readonly property int alertBurstWindowMs: 60000

  // A record "finished a run" when its completedRuns counter grows; comparing
  // counters survives a scan that missed a fast working→idle flip.
  function detectCompletions(list, now) {
    var previous = root._seen
    var next = {}
    for (var i = 0; i < list.length; i++) {
      var session = list[i]
      var before = previous[session.path]
      next[session.path] = { completedRuns: session.completedRuns, state: session.state }
      if (!before) continue
      if (session.completedRuns > (before.completedRuns || 0)) root.fireAlert(session, now)
    }
    root._seen = next
  }

  function fireAlert(session, now) {
    // The debounce collapses sessions that finish together; the rolling cap
    // stops a same-UID writer that keeps growing a record's completedRuns from
    // turning the alert into a sustained notification and sound stream.
    if (now - root._lastAlertAt < root.debounceMs) return
    var recent = []
    for (var i = 0; i < root._alertTimes.length; i++)
      if (now - root._alertTimes[i] < root.alertBurstWindowMs) recent.push(root._alertTimes[i])
    if (recent.length >= root.alertBurstLimit) return
    recent.push(now)
    root._alertTimes = recent
    root._lastAlertAt = now
    chime.request()
    if (root.notifyEnabled) root.queueNotification(session, false)
  }

  // The argv that focuses the session. A session is addressable as a Hyprland
  // window, or inside a multiplexer as a pane: herdr runs panes under a daemon,
  // so the window is the herdr client's and the pane is reached with
  // `herdr agent focus`; tmux keeps the pane under its server, so the window is
  // the attached client's and the pane with `tmux switch-client`. Move the
  // multiplexer first, then the window. Hyprland >= 0.56 with a Lua config reads
  // `dispatch` as Lua and rejects `focuswindow address:…`, so try the Lua form
  // and fall back, the pair omarchy-launch-or-focus uses. Every value goes in as
  // positional data, never shell source ($1 address, $2 herdr pane, $3 tmux
  // pane, $4 tmux socket, $5 herdr socket), each validated by its Model.js
  // helper before use, so the test and the value that runs cannot drift (the
  // address sits inside the Lua string below, which is why it is hex-only).
  function focusCommand(address, herdrPane, herdrSocket, tmuxPane, tmuxSocket) {
    // Every step is bounded (the click runs detached) and ends in `|| true`, so
    // a wedged compositor or multiplexer leaves no stray process and one
    // unavailable surface does not stop the others. Each value is bound once:
    // the argv carries the value that passed its check.
    var window = Model.safeWindowAddress(String(address || ""))
    var hpane = Model.safeHerdrPane(String(herdrPane || ""))
    var sock = Model.safeSocketPath(String(herdrSocket || ""))
    var tpane = Model.safeTmuxPane(String(tmuxPane || ""))
    var tsock = Model.safeSocketPath(String(tmuxSocket || ""))
    var steps = []
    if (hpane !== "") {
      // A named herdr session listens on its own socket, which the CLI reads from
      // HERDR_SOCKET_PATH; without it the jump lands on the default server.
      var herdrServer = sock !== "" ? 'env HERDR_SOCKET_PATH="$5" ' : ""
      // No `--` before the pane id: herdr's parser takes the target positionally
      // and rejects the separator outright (exit 2, usage on stderr), so a `--`
      // there silently broke every herdr jump. safeHerdrPane refuses a leading
      // dash, so nothing here needs the separator.
      steps.push('timeout 2 ' + herdrServer + 'herdr agent focus "$2" >/dev/null 2>&1 || true')
    }
    // select-window/select-pane set the session's active window and pane (they
    // work with no client attached); switch-client then moves a client there.
    // Order matters: a failing tmux command aborts the rest of a `\;`-joined
    // list, so switch-client — the only one that fails without a client — is last.
    if (tpane !== "") {
      var server = tsock !== "" ? ' -S "$4"' : ""
      steps.push('timeout 2 tmux' + server + ' select-window -t "$3" \\; select-pane -t "$3" \\; switch-client -t "$3" >/dev/null 2>&1 || true')
    }
    if (window !== "")
      steps.push('timeout 2 hyprctl dispatch "hl.dsp.focus({ window = \\"address:$1\\" })" || timeout 2 hyprctl dispatch focuswindow "address:$1"')
    if (steps.length === 0) return null
    return ["bash", "-c", steps.join("\n"), "muster-focus",
      window, hpane, tpane, tsock, sock]
  }

  // Left-clicking a card, and a notification click, run the same command.
  function focusSession(session) {
    var argv = root.focusCommand(session && session.windowAddress, session && session.herdrPane,
      session && session.herdrSocket, session && session.tmuxPane, session && session.tmuxSocket)
    if (argv) Quickshell.execDetached(argv)
  }

  // Notification identity. `-p` prints the id the engine gave the card and
  // `-r <id>` updates that card, so a session that finishes twice updates its
  // own toast instead of stacking another, as does the test alert. Ids live in
  // memory only: they mean nothing after a restart, and the engine's history
  // file is not ours to write.
  //
  // Keeping a dead id would make every later completion resend it and show no
  // card, so a failed `-r` forgets the id and retries the alert once as new.
  property var _notificationIds: ({})
  // A test alert belongs to no session and gets its own slot, so a test and a
  // real completion never replace each other's card.
  property int _testNotificationId: 0

  // A send is a Process, not execDetached, because -p writes the id to stdout.
  // Sends never overlap, so two alerts cannot race for a card or interleave ids.
  property var _sendQueue: []
  // One send in flight, reset as a whole when taken from the queue so no field
  // leaks between alerts; null when nothing is sent.
  property var _send: null   // { session, isTest, key, replaceId, retried, printedId }
  // Set by the watchdog so a late exit of a killed send is not taken for its
  // replacement's result.
  property bool _sendAborted: false

  // The record path is the session's identity: set on every record, stable
  // across a rewrite, unlike the pid. A session with no path (the test alert's
  // fallback) has no card to replace and always sends a new one.
  function sendKey(session) {
    return String(session && session.path ? session.path : "")
  }

  function queueNotification(session, isTest) {
    root._sendQueue.push({ session: session, isTest: isTest === true, retried: false })
    // A stuck sender must not grow the queue without bound: keep the newest 16
    // and drop the oldest. The debounce and burst cap normally admit far fewer.
    while (root._sendQueue.length > 16) root._sendQueue.shift()
    root.pumpNotifications()
  }

  function pumpNotifications() {
    if (notifyProcess.running || root._sendQueue.length === 0) return
    var item = root._sendQueue.shift()
    var key = root.sendKey(item.session)
    // -r 0 means "a new card", so a missing entry is 0 rather than an error.
    var previous = item.isTest ? root._testNotificationId
      : (key !== "" && root._notificationIds[key] !== undefined ? root._notificationIds[key] : 0)
    root._send = {
      session: item.session,
      isTest: item.isTest,
      key: key,
      replaceId: Number(previous) > 0 ? Number(previous) : 0,
      retried: item.retried === true,
      printedId: 0
    }
    notifyProcess.command = root.notificationCommand(item.session, item.isTest, previous)
    notifyProcess.running = true
    // A Process that cannot start never exits, so without this the first alert
    // with a missing sender would hold `running` true forever.
    notifyWatchdog.restart()
  }

  // A send gets 8 s, well past a D-Bus round trip; one that outlives it is
  // treated as failed, the only way to unstick a hung engine or a missing
  // sender whose Process never exits.
  Timer {
    id: notifyWatchdog
    interval: 8000
    repeat: false
    onTriggered: {
      root._sendAborted = true
      if (root._send) {
        root._send.printedId = 0
        root._send.replaceId = 0
      }
      if (notifyProcess.running) notifyProcess.running = false
      // A killed process still reports its exit and `onExited` pumps; a sender
      // that never started reports nothing, so this single-shot is the backup:
      // whichever clears the flag first pumps, the other finds the batch closed.
      notifySettle.restart()
    }
  }

  Timer {
    id: notifySettle
    interval: 250
    repeat: false
    onTriggered: {
      if (!root._sendAborted) return
      root._sendAborted = false
      root.pumpNotifications()
    }
  }

  Process {
    id: notifyProcess
    running: false
    stdout: StdioCollector {
      id: notifyOut
      waitForEnd: true
      // An aborted send's late stdout is not its result; onExited already refused it.
      onStreamFinished: if (!root._sendAborted) root.readPrintedId()
    }
    onExited: function(exitCode) {
      notifyWatchdog.stop()
      if (root._sendAborted) {
        // The watchdog already treated this send as failed; just move the queue on.
        root._sendAborted = false
        notifySettle.stop()
        root._send = null
        root.pumpNotifications()
        return
      }
      // Read the id here too: which of onExited and streamFinished lands first is
      // the shell's business, and a lost id would make every later completion a
      // new card.
      root.readPrintedId()
      if (exitCode === 0 && root._send.printedId > 0) {
        if (root._send.isTest) root._testNotificationId = root._send.printedId
        else if (root._send.key !== "") root._notificationIds[root._send.key] = root._send.printedId
        // A delivered card earns a fresh retry budget.
        root._send.retried = false
      } else if (exitCode !== 0 && root._send.replaceId > 0 && !root._send.retried) {
        // The card is gone. Forget it and retry the alert once as a new card;
        // `retried` keeps a sender that always fails from looping.
        if (root._send.isTest) root._testNotificationId = 0
        else if (root._send.key !== "") delete root._notificationIds[root._send.key]
        root._sendQueue.unshift({ session: root._send.session, isTest: root._send.isTest, retried: true })
      }
      root._send = null
      root.pumpNotifications()
    }
  }

  // `-p` prints the id and nothing else. Anything that is not a plain
  // non-negative integer — a warning, a changed sender — is ignored, so it can
  // never be remembered as a card to update later.
  function readPrintedId() {
    // A late stream with no send left has nothing to attach the id to.
    if (!root._send) return
    var printed = String(notifyOut.text || "").trim()
    root._send.printedId = /^\d+$/.test(printed) ? Number(printed) : 0
  }

  // The completion toast deliberately carries no session content: the text goes
  // through the sender's argv (visible under /proc/<pid>/cmdline) and the engine
  // persists it in its history.json on disk.
  //
  // The agent id is the one record field that reaches that path, so it is
  // bounded and stripped in one place (Model.safeAgentLabel): a same-user record
  // could otherwise put an arbitrary string, or an arbitrary --image path, into
  // another service's argv and history. A non-id falls back to a generic label.
  function notificationCommand(session, isTest, replaceId) {
    var who = Model.safeAgentLabel(session)
    // "test" is in the title, so it cannot be mistaken for a real completion.
    var subject, body
    if (isTest === true) {
      subject = strings.t("alert.testSubject")
      body = strings.t("alert.testBody")
    } else if (root.notifyContentEnabled) {
      subject = strings.t("alert.subjectAgent").arg(session.title)
      body = session.lastPrompt !== "" ? Model.truncate(session.lastPrompt, 180)
        : (session.cwd !== "" ? session.cwd : strings.t("alert.finishedFallback"))
    } else {
      subject = strings.t("alert.subjectAgent").arg(who.label)
      // A blocked record's kind narrows the generic "needs your input" to what
      // the user actually has to do. An absent or unknown kind — an older
      // writer, or one this protocol version does not know — keeps that line.
      if (session.state !== "blocked") {
        body = strings.t("alert.finished")
      } else if (session.kind === "permission") {
        body = strings.t("alert.needsPermission")
      } else if (session.kind === "question") {
        body = strings.t("alert.hasQuestion")
      } else if (session.kind === "auth") {
        body = strings.t("alert.needsSignIn")
      } else {
        body = strings.t("alert.needsInput")
      }
    }
    // omarchy-notification-send treats a dash-leading argument as text only when
    // it is not one of its flags: a body of exactly `--image=…` (or `-i`) would
    // be parsed as that option, and `--image` reads the named path. The headline
    // has the same exposure now that it comes from a user-writable `i18n/`
    // catalogue, so a leading space keeps either a description.
    if (subject.charAt(0) === "-") subject = " " + subject
    if (body.charAt(0) === "-") body = " " + body
    // The rewritten engine (Omapager) groups cards by app_name, applies Do Not
    // Disturb and snoozes, and keeps history. The sender's default name,
    // omarchy-action, is reserved for Omarchy's own confirmation toasts (it
    // bypasses quiet and is dropped when silenced), so Muster names itself.
    // -p captures the id so the next alert can update this card (see identity
    // above). Options are parsed only before the headline, so -p and -r go here,
    // ahead of the subject; --exec goes last because it consumes the rest.
    var args = ["omarchy-notification-send", "--app-name", "Muster", "-u", "normal", "-p"]
    if (Number(replaceId) > 0) args = args.concat(["-r", String(Math.floor(Number(replaceId)))])
    var mark = String(session.agentIcon || "")
    if (mark !== "" && who.id !== "") {
      var state = session.state === "working" ? "-working"
        : (session.state === "blocked" ? "-blocked" : "")
      // --image is the standard image-path hint that accepts a local file; -i is
      // a theme lookup.
      args = args.concat(["--image", root.marksDir + "/" + who.id + state + ".svg"])
    }
    args = args.concat([subject, body])
    // Clicking the notification jumps to the terminal that produced it.
    var focus = root.focusCommand(session.windowAddress, session.herdrPane,
      session.herdrSocket, session.tmuxPane, session.tmuxSocket)
    if (focus) args = args.concat(["--exec"]).concat(focus)
    return args
  }

  // Right-clicking a card, the chip's middle click and the `test` IPC all land
  // here, so the alert path can be checked without a real run finishing.
  property real _lastTestAt: 0

  function testAlert(session) {
    // A test alert is reachable from IPC, so it is rate-limited on its own:
    // nothing can turn it into a spawn storm of paplay and notification
    // processes or spam the log. It is not the completion debounce — a test is
    // asked for on purpose — so it has its own, shorter interval.
    var now = Date.now()
    if (now - root._lastTestAt < root.testAlertMinIntervalMs) return
    root._lastTestAt = now
    var subject = session && session.title ? session
      : (root.sessions.length > 0 ? root.sessions[0] : {
        title: "Muster",
        agent: "pi",
        agentIcon: Model.agentMeta("pi").icon,
        lastPrompt: "Test alert",
        cwd: "",
        windowAddress: ""
      })
    // Stamp the completion debounce rather than clearing it: clearing let the
    // next real completion bypass the 2 s window and stack two alerts.
    root._lastAlertAt = now
    chime.request()
    if (root.notifyEnabled) root.queueNotification(subject, true)
  }

}
