.pragma library

// Pure helpers for the muster plugin. Nothing here touches QML objects,
// so the file can be shared by the service, the bar widget and the panel.

// A record is a handful of fields. The reader caps every read at this many
// bytes so a large file cannot be pulled into the long-lived shell; anything
// longer is not a record and is dropped unparsed.
var MAX_RECORD_BYTES = 65536

// Every agent Muster can name, keyed by an id `omarchy default agent` accepts
// (bin/omarchy-default-agent), and marked with a glyph that font actually has:
// `font: "omarchy"` is a named codepoint in
// /usr/share/fonts/omarchy/omarchy.ttf (U+E900–U+E923), otherwise the bar's Nerd
// Font renders it (Copilot, U+F4B8, is the one left there). Labels are
// cross-checked against the menu's `install.ai.cli.*` rows in
// /usr/share/omarchy/default/omarchy/omarchy-menu.jsonc and against that
// command's own names, which is why grok is "Grok" here although the menu's row
// now reads "Grok Build" after 4.6 renamed the Cursor editor. Two entries go
// beyond the 4.6 default list in either direction: kiro-cli (U+E914) and
// commandcode (U+E91A) are no longer selectable defaults but the font still
// carries their glyphs, and goose (U+E913), mistral (U+E915) and phantombot
// (U+E91B) are glyphs with no 4.6 default-agent id, kept so a record naming one
// still gets its mark. Listed in codepoint order, which is the order Service.qml's
// markScript writes them in; tests/security.py holds the two tables to each
// other.
var AGENTS = {
  // Label-only: `omarchy default agent local` exists and upstream draws a
  // local.svg for it, but the font has no glyph, so this entry draws no mark.
  local: { label: "Local model", icon: 0, font: "" },
  pi: { label: "Pi", icon: 0xe901, font: "omarchy" },
  opencode: { label: "OpenCode", icon: 0xe902, font: "omarchy" },
  omp: { label: "omp", icon: 0xe903, font: "omarchy" },
  grok: { label: "Grok", icon: 0xe904, font: "omarchy" },
  codex: { label: "Codex", icon: 0xe905, font: "omarchy" },
  ori: { label: "Ori", icon: 0xe909, font: "omarchy" },
  hermes: { label: "Hermes", icon: 0xe90a, font: "omarchy" },
  openclaw: { label: "OpenClaw", icon: 0xe90c, font: "omarchy" },
  "cursor-agent": { label: "Cursor CLI", icon: 0xe90d, font: "omarchy" },
  claude: { label: "Claude", icon: 0xe90e, font: "omarchy" },
  qwen: { label: "Qwen Code", icon: 0xe910, font: "omarchy" },
  dsh: { label: "DeepSeek Harness", icon: 0xe911, font: "omarchy" },
  mcode: { label: "MiniMax Code", icon: 0xe912, font: "omarchy" },
  goose: { label: "Goose", icon: 0xe913, font: "omarchy" },
  "kiro-cli": { label: "Kiro CLI", icon: 0xe914, font: "omarchy" },
  mistral: { label: "Mistral", icon: 0xe915, font: "omarchy" },
  freebuff: { label: "Freebuff", icon: 0xe916, font: "omarchy" },
  kilo: { label: "Kilo", icon: 0xe917, font: "omarchy" },
  devin: { label: "Devin CLI", icon: 0xe918, font: "omarchy" },
  amp: { label: "Amp", icon: 0xe919, font: "omarchy" },
  commandcode: { label: "Command Code", icon: 0xe91a, font: "omarchy" },
  phantombot: { label: "Phantom", icon: 0xe91b, font: "omarchy" },
  agy: { label: "Antigravity", icon: 0xe91c, font: "omarchy" },
  kimi: { label: "Kimi", icon: 0xe91d, font: "omarchy" },
  crush: { label: "Crush", icon: 0xe91e, font: "omarchy" },
  muse: { label: "Muse Code", icon: 0xe91f, font: "omarchy" },
  copilot: { label: "Copilot", icon: 0xf4b8, font: "" }
}

// Spellings an integration might reasonably use for the same agent. The first
// group is every alias `omarchy-default-agent` itself folds, so a record written
// with one of them groups with the canonical agent instead of becoming a second
// one; gemini and its old spellings fold into agy, which is where omarchy sends
// them now that Antigravity replaced the Gemini CLI. The rest are spellings only
// this plugin folds.
var ALIASES = {
  "oh-my-pi": "omp",
  "open-code": "opencode",
  "claude-code": "claude",
  "openai-codex": "codex",
  gemini: "agy",
  "gemini-cli": "agy",
  antigravity: "agy",
  "antigravity-cli": "agy",
  "github-copilot": "copilot",
  "muse-code": "muse",
  musecode: "muse",
  cursor: "cursor-agent",
  "kimi-code": "kimi",
  "qwen-code": "qwen",
  deepseek: "dsh",
  "deepseek-harness": "dsh",
  "minimax-code": "mcode",
  minimax: "mcode",
  kiro: "kiro-cli",
  kilocode: "kilo",
  "kilo-code": "kilo",
  "devin-cli": "devin",
  ampcode: "amp",
  "command-code": "commandcode",
  cmdc: "commandcode",
  openrouter: "ori",
  anthropic: "claude",
  "pi-coding-agent": "pi",
  "cursor-cli": "cursor-agent",
  "google-antigravity": "agy"
}

// JSON.parse produces only strings, numbers, booleans, null, arrays and plain
// objects — but String() and Number() are not total over those: an object whose
// toString/valueOf are not callable ({"toString":1}) makes them throw, and an
// exception here reached the service's rebuild() and froze every card and
// alert. So a value is converted only when its type is one that has a defined
// conversion, and anything else becomes empty.
function asText(value) {
  if (typeof value === "string") return value
  if (typeof value === "number" || typeof value === "boolean") return String(value)
  return ""
}

// The id of a record is written by same-user code and is otherwise free text:
// it names a file under the sessions directory, it is shown as the card's
// agent label, and it is used to build the notification's icon path. A record
// could therefore carry 64 KiB of text or a `../../..` traversal. Every id
// that is not one of the ids above is reduced here to a short, plain, path-safe
// token, so nothing downstream has to trust it: no separator, no traversal, no
// unbounded length, nothing that needs escaping.
// hasOwnProperty, not `obj[key]`: AGENTS and ALIASES are plain object literals,
// so a record naming its agent "constructor" or "__proto__" would otherwise
// match an inherited Object.prototype member and return a function or an object
// instead of a string — the one thing this function exists to prevent.
function hasOwn(table, key) {
  return Object.prototype.hasOwnProperty.call(table, key)
}

function safeAgentId(raw) {
  var key = asText(raw).toLowerCase()
  if (hasOwn(AGENTS, key)) return key
  if (hasOwn(ALIASES, key)) return ALIASES[key]
  var cleaned = key.replace(/[^a-z0-9]+/g, "-").replace(/^[-.]+/, "").replace(/-+$/, "")
  return cleaned.slice(0, 24)
}

var DEFAULT_AGENT = { label: "agent" }

// The widget's own mark for "no sessions": Material Design's double check, which
// reads as "nothing needs you" at the bar's 13px icon size — a list-shaped mark
// (the panel hero's, md-format_list_checks) turns into a smudge there. It is a
// Material Design codepoint (U+F012D), not one of omarchy's brand glyphs
// (U+E900–U+E923) or an agent's Nerd Font mark, so an empty chip can never be
// mistaken for an agent that is running.
var IDLE_GLYPH = "󰄭"

var STATES = ["working", "blocked", "idle", "unknown"]

// Returns the canonical id alongside the label and mark, so a record written
// as "claude-code" groups with "claude" instead of becoming a second agent.
// `font` says which family draws the mark: omarchy's own for the brand
// codepoints, the bar's Nerd Font for the rest. An entry with no codepoint is
// label-only (local), and returns an empty icon so the chip falls back to the
// label instead of drawing U+0000.
function agentMeta(agent) {
  var key = safeAgentId(agent)
  if (key === "") return { id: "", label: "", icon: "", font: "" }
  if (hasOwn(ALIASES, key)) key = ALIASES[key]
  var def = hasOwn(AGENTS, key) ? AGENTS[key] : undefined
  if (def) {
    return {
      id: key,
      label: def.label,
      icon: def.icon > 0 ? String.fromCodePoint(def.icon) : "",
      font: String(def.font || "")
    }
  }
  return { id: key, label: key !== "" ? key : DEFAULT_AGENT.label, icon: "", font: "" }
}

// The agent id is the only record field that reaches omarchy's notification
// sender, which puts the summary and body on its command line, and the engine
// keeps them under ~/.local/state/omarchy/notifications/. So the label that
// goes there is bounded and stripped here, once, and an id that is not a plain
// id yields no icon path at all. Everything else in a record stays in the
// record.
function safeAgentLabel(session) {
  var id = safeAgentId(session ? session.agent : "")
  if (id === "") return { id: "", label: "agent" }
  var label = asText(session.agentLabel) || id
  label = label.replace(/[^A-Za-z0-9 ._-]/g, "").slice(0, 24)
  if (label === "") label = id.slice(0, 24)
  return { id: id, label: label }
}

// ------------------------------------------------------------- records

// Display and identifier text from a record is stripped of control characters
// and bidi overrides: a record is untrusted input, and a newline or a U+202E in
// a project name forges card text, tooltips and the doctor's report. No path or
// prompt needs those bytes.
function printable(value, cap) {
  return asText(value)
    .replace(/[\u0000-\u001f\u007f-\u009f\u061c\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]/g, "")
    .slice(0, cap)
}

function projectFromCwd(cwd) {
  var value = asText(cwd).replace(/\/+$/, "")
  if (!value || value === "/") return ""
  var parts = value.split("/")
  return parts[parts.length - 1] || value
}

function toNumber(value, fallback) {
  // Only a number or a numeric string is converted; Number({}) is NaN but
  // Number({"valueOf":1}) throws the same way String() does.
  if (typeof value === "number") return isFinite(value) ? value : fallback
  if (typeof value === "string" && value.trim() !== "") {
    var n = Number(value)
    return isFinite(n) ? n : fallback
  }
  return fallback
}

// The focus command passes these two values to the multiplexers as data, but
// only the shapes the multiplexers themselves write are accepted. A leading
// dash is not a pane id and a `.`/`..` component is not a socket this plugin
// should select; dropping the value keeps the click on its default target.
function safeHerdrPane(value) {
  var text = asText(value)
  return /^[A-Za-z0-9][A-Za-z0-9:_.-]{0,63}$/.test(text) ? text : ""
}

// A Hyprland window address is `0x` plus at most 16 hex digits. It is the one
// record value that is placed inside the focus command's Lua string, so its
// shape is enforced here, in normalizeRecord, and again by focusCommand when a
// caller passes a value that did not come through a record.
function safeWindowAddress(value) {
  var text = asText(value)
  return /^0x[0-9a-fA-F]{1,16}$/.test(text) ? text : ""
}

// A tmux pane id is '%' plus at most six digits. Like the socket it reaches the
// click command as positional data, never as shell source, and a value that is
// not that shape is dropped rather than passed on.
function safeTmuxPane(value) {
  var text = asText(value)
  return /^%[0-9]{1,6}$/.test(text) ? text : ""
}

// The blocked kind is a fixed keyword from the Program Status Protocol:
// permission (approve something), question (type an answer), auth (sign in).
// It is not text, so only an exact member survives; an older record, a hostile
// value or a kind on a card that is not blocked has no kind at all, and the
// panel and the alert keep their generic wording.
function safeKind(value) {
  var text = asText(value)
  return text === "permission" || text === "question" || text === "auth" ? text : ""
}

// A multiplexer server socket: an absolute path of plain segments. tmux and
// herdr both name a per-user server this way, and the value is handed to the
// click command as data, so a `.`/`..` segment or an odd byte would select a
// different server than the record names and is dropped.
function safeSocketPath(value) {
  var text = asText(value)
  if (text.length === 0 || text.length > 256 || text.charAt(0) !== "/") return ""
  var parts = text.slice(1).split("/")
  for (var i = 0; i < parts.length; i++) {
    var part = parts[i]
    if (part === "" || part === "." || part === "..") return ""
    if (!/^[A-Za-z0-9._-]+$/.test(part)) return ""
  }
  return text
}

// Turn one raw JSON record into the shape the UI binds against. Returns null
// for records that cannot be trusted (no agent, wrong type). Every string is
// bounded here: a record is untrusted input, and one field of 64 KiB must not
// become a 64 KiB label, a filename or a notification argument. The caps match
// the writers (bin/muster-report, pi/muster.ts) so a well-written record is
// never shortened.
function normalizeRecord(raw, path) {
  if (!raw || typeof raw !== "object") return null
  var meta = agentMeta(raw.agent)
  if (meta.id === "") return null

  var state = (asText(raw.state) || "unknown").toLowerCase()
  if (STATES.indexOf(state) === -1) state = "unknown"

  var cwd = printable(raw.cwd, 1024)
  var declared = printable(raw.project, 256)
  var project = declared !== "" ? declared : projectFromCwd(cwd)
  var name = printable(raw.name, 80).trim()

  return {
    path: asText(path),
    agent: meta.id,
    agentLabel: meta.label,
    agentIcon: meta.icon,
    agentFont: meta.font,
    name: name,
    title: name !== "" ? name : (project !== "" ? project : meta.label),
    cwd: cwd,
    project: project,
    state: state,
    message: printable(raw.message, 240),
    // Only a blocked card can carry a kind. A record that names one alongside
    // another state is normalized to empty here, so a hostile record cannot put
    // a kind on a card that is not blocked.
    kind: state === "blocked" ? safeKind(raw.kind) : "",
    lastPrompt: printable(raw.lastPrompt, 240),
    pid: toNumber(raw.pid, 0),
    // Only a plain window address or pane id can ever reach a command line, so
    // a record cannot smuggle anything into the focus command.
    windowAddress: safeWindowAddress(raw.windowAddress),
    herdrPane: safeHerdrPane(raw.herdrPane),
    // The herdr server the pane belongs to: a named herdr session has its own
    // socket, and the click command points the herdr binary at it.
    herdrSocket: safeSocketPath(raw.herdrSocket),
    // A tmux pane id is '%' + digits; the socket is an absolute path. Both are
    // passed to the click command as positional data, never as shell source,
    // and a value that is not one of those shapes is dropped here too.
    tmuxPane: safeTmuxPane(raw.tmuxPane),
    tmuxSocket: safeSocketPath(raw.tmuxSocket),
    updatedAt: toNumber(raw.updatedAt, 0),
    completedRuns: toNumber(raw.completedRuns, 0),
    seq: toNumber(raw.seq, 0)
  }
}

// ------------------------------------------------------------- ordering

function stateRank(state) {
  // blocked is what needs the user, so it outranks working for the top of the
  // list; unknown means an agent reported without a state we recognise.
  if (state === "blocked") return 0
  if (state === "working") return 1
  if (state === "unknown") return 2
  if (state === "idle") return 3
  return 4
}

function sortSessions(list) {
  var copy = list.slice()
  copy.sort(function(a, b) {
    var rank = stateRank(a.state) - stateRank(b.state)
    if (rank !== 0) return rank
    if (b.updatedAt !== a.updatedAt) return b.updatedAt - a.updatedAt
    return String(a.title).localeCompare(String(b.title))
  })
  return copy
}

function isStale(session, now, staleAfterSec) {
  if (!staleAfterSec || staleAfterSec <= 0) return false
  // A record with no timestamp is malformed, not timeless: treating 0 as "not
  // stale" would let a writer pin a card forever, since nothing else ages it
  // out. Drop it like any other stale record.
  if (!session.updatedAt || session.updatedAt <= 0) return true
  // A timestamp in the future (a clock change, a buggy writer) would pin the
  // record forever, because now - updatedAt only ever goes negative.
  if (session.updatedAt > now + staleAfterSec * 1000) return true
  return (now - session.updatedAt) > staleAfterSec * 1000
}

// One line per session for the chip's tooltip: agent · [name ·] state ·
// folder. A session without a name of its own carries its folder as its title,
// so the title is shown only when it says something the folder does not —
// otherwise the line reads "Pi · shienze · working · shienze". Two sessions in
// one folder in one state therefore still read the same, and that is the truth:
// they are two sessions, and the tooltip stays short rather than growing a pid
// nobody reads. `stateWord(session)` supplies the translated state word; the
// limit caps the lines and a trailing "…" marks the rest.
function tooltipLines(sessions, stateWord, limit) {
  var lines = []
  var capped = Math.max(0, Number(limit) || 0)
  var count = Math.min(sessions.length, capped)
  for (var i = 0; i < count; i++) {
    var session = sessions[i]
    var where = folderLabel(session)
    var title = asText(session.title)
    var head = asText(session.agentLabel) + " · "
    if (title !== "" && title !== where) head += title + " · "
    lines.push(head + asText(stateWord ? stateWord(session) : stateLabel(session.state))
      + (where !== "" ? " · " + where : ""))
  }
  if (sessions.length > count) lines.push("…")
  return lines
}

function summarize(sessions) {
  var out = { working: 0, blocked: 0, idle: 0, unknown: 0 }
  for (var i = 0; i < sessions.length; i++) {
    var state = sessions[i].state
    if (out[state] === undefined) out.unknown += 1
    else out[state] += 1
  }
  return out
}

// ------------------------------------------------------------------ card

function folderLabel(session) {
  if (session.project !== "") return session.project
  return session.cwd !== "" ? session.cwd : ""
}

function stateLabel(state) {
  if (state === "working") return "working"
  if (state === "blocked") return "needs you"
  if (state === "idle") return "ready"
  return "unknown"
}

// ------------------------------------------------------------------ text

function truncate(text, limit) {
  var value = asText(text).replace(/\s+/g, " ").trim()
  if (value.length <= limit) return value
  // QML's JS engine has no String.prototype.trimEnd (ES2019), so drop the
  // trailing space with a regex instead. Short text returns above and never
  // reached this line, which is why only long prompts broke the panel card
  // and the notification body.
  var cut = value.slice(0, Math.max(0, limit - 1)).replace(/\s+$/, "")
  // Never keep half of a surrogate pair: a lone surrogate renders as a
  // replacement box in Qt.
  if (cut.length > 0) {
    var last = cut.charCodeAt(cut.length - 1)
    if (last >= 0xd800 && last <= 0xdbff) cut = cut.slice(0, -1)
  }
  return cut + "…"
}

function stateBase(xdgStateHome, home) {
  var base = String(xdgStateHome || "")
  // XDG paths are absolute by definition. A relative one would put the state
  // directory wherever the shell's cwd happens to be, and a value starting
  // with "-" would be read as an option by the tools that take the path, so
  // anything that is not absolute falls back to the home default.
  if (base === "" || base.charAt(0) !== "/") {
    // The home fallback is checked the same way: with no absolute home there is
    // no safe place for a file that holds a prompt, and a relative one would be
    // resolved against the shell's cwd by every reader below. This stays
    // non-writable on purpose — it must fail loudly, never fall back to a
    // shared directory such as /tmp, and never be scanned relative to a cwd.
    var h = String(home || "")
    base = (h.charAt(0) === "/" ? h : "") + "/.local/state"
  }
  // All slashes must stay one slash: stripping them would leave "" (a relative
  // path) or, for "//", an empty base the scripts then refuse.
  return /^\/+$/.test(base) ? "/" : base.replace(/\/+$/, "")
}
