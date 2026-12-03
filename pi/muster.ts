// @ts-nocheck
//
// Pi → Muster bridge.
//
// Writes one JSON session record per pi process into
//   $XDG_STATE_HOME/omarchy/muster/sessions/  (default ~/.local/state/...)
// which the `shienze.muster` Omarchy shell plugin watches. The plugin is a pure
// display: it only reads records. The record is the integration contract;
// bin/muster-report is the shell-friendly writer for the other agents.
//
// State mapping: working → a run is in flight; blocked → pi waits on a prompt;
// idle → settled. `completedRuns` increments once per settled run, so the
// watcher need not catch a working→idle transition mid-scan.

import { execFileSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { chmodSync, lstatSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join } from "node:path";

const AGENT = "pi";
const SCHEMA_VERSION = 1;
const HEARTBEAT_MS = 30000;

function stateBase() {
	const configured = String(process.env.XDG_STATE_HOME || "");
	// All slashes collapse to one: stripping them would leave "" or "//".
	if (/^\/+$/.test(configured)) return "/";
	if (configured.startsWith("/")) return configured.replace(/\/+$/, "");
	// XDG paths are absolute by definition. A relative one would put the state
	// directory wherever the agent's cwd happens to be, and one starting with
	// "-" would be read as an option. join() must never see an empty string:
	// join("", ".local", "state") is relative. With no absolute home the path
	// cannot be created, so the write fails instead of landing somewhere unintended.
	const home = homedir();
	return home.startsWith("/") ? join(home, ".local", "state") : "/nonexistent-home/.local/state";
}

function stateDir() {
	return join(stateBase(), "omarchy", "muster", "sessions");
}

// Every component this plugin creates under the state home must be a real
// directory owned by this user: mkdirSync({recursive:true}) and every later open
// follow a symlinked component, so a link at …/omarchy/muster would move the
// sessions directory, records included. One level is created and re-checked at a
// time, so an existing directory is never reached through a link. The state home
// itself is left alone: a deliberate dotfiles symlink is the user's choice.
// The leaf (dev:inode) captured when the path was vetted is re-checked on every
// write, because vetting happens once at session start while the heartbeat runs
// for the session's life: a directory replaced in between would otherwise
// receive the prompt unnoticed.
let stateDirIdentity = "";

function identityOf(path) {
	try {
		const info = lstatSync(path, { bigint: true });
		return `${info.dev}:${info.ino}`;
	} catch {
		return "";
	}
}

function stateDirIsPinned() {
	return stateDirIdentity !== "" && identityOf(stateDir()) === stateDirIdentity;
}

function privateStateDir() {
	// The state home itself is only created when missing, never vetted: a user
	// who symlinks XDG_STATE_HOME into a dotfiles repo did that on purpose.
	const base = stateBase();
	if (!lstatSafe(base)) mkdirSync(base, { recursive: true, mode: 0o700 });
	let current = base;
	const parts = ["omarchy", "muster", "sessions"];
	for (const [index, part] of parts.entries()) {
		current = join(current, part);
		const leaf = index === parts.length - 1;
		let info = lstatSafe(current);
		if (!info) {
			// 0700 from the start: mkdirSync's mode is filtered through the process
			// umask, and the chmod below repairs whatever it took off. The directory
			// can appear between the lstat and the mkdir (another integration starting
			// at the same moment); only a failure that leaves nothing behind is an error.
			try {
				mkdirSync(current, { mode: 0o700 });
			} catch (error) {
				if (error?.code !== "EEXIST") throw error;
			}
			info = lstatSync(current);
		}
		if (info.isSymbolicLink() || !info.isDirectory() || info.uid !== process.getuid()) {
			throw new Error(`muster state path is not a directory owned by this user: ${current}`);
		}
		// Only the leaf holds records, so only the leaf is forced owner-only.
		// `omarchy` is shared with every other plugin's state: tightening it would
		// change a directory this plugin does not own. The intermediate directories
		// only have to be real, owned and not symlinks, which the check above does.
		if (!leaf) continue;
		try {
			chmodSync(current, 0o700);
		} catch {
			// Best effort; the check below decides whether the result is usable.
		}
		// A chmod that silently does nothing — a filesystem that does not enforce
		// POSIX modes, such as FAT or some FUSE/network mounts — would leave the
		// prompt readable by every local user. A wrong mode means no record is
		// written at all, instead of being leaked quietly.
		if ((lstatSync(current).mode & 0o777) !== 0o700) {
			throw new Error(`muster state path is not owner-only: ${current}`);
		}
		stateDirIdentity = identityOf(current);
	}
	return current;
}

function lstatSafe(path) {
	try {
		return lstatSync(path);
	} catch {
		return null;
	}
}

function sanitize(value) {
	return String(value || "")
		.replace(/[^a-zA-Z0-9._-]/g, "_")
		.slice(0, 80);
}

// C0/C1 control and bidi/format code points, the same set bin/muster-report and
// Model.js strip: a record is rendered by a terminal and a card, and a raw
// ESC/OSC or bidi override in a project name would drive them. A JS regex is
// code-point aware, so unlike a byte-range tr it cannot corrupt multi-byte text.
function stripControl(value) {
	return String(value || "").replace(/[\u0000-\u001f\u007f-\u009f\u061c\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]/g, "");
}

// A short, deterministic digest folded into the record file name. sanitize()
// caps at 80 characters, so two session ids that share that prefix would
// otherwise publish to the same record and one stopSession() would delete the
// other's file.
function shortHash(value) {
	return createHash("sha1").update(String(value)).digest("hex").slice(0, 8);
}

function validWindowAddress(value) {
	const address = String(value || "");
	return /^0x[0-9a-fA-F]{1,16}$/.test(address) ? address : "";
}

// The 64 KiB the reader accepts, enforced on this side too: the record is a
// fixed small object, and one that the reader would refuse is never written.
const MAX_RECORD_BYTES = 65536;

function truncate(text, limit) {
	const value = stripControl(text).replace(/\s+/g, " ").trim();
	if (value.length <= limit) return value;
	let cut = value.slice(0, limit - 1).trimEnd();
	// Never keep half of a surrogate pair; a lone surrogate reaches Qt as a
	// replacement box when the record is parsed.
	if (cut.length > 0) {
		const last = cut.charCodeAt(cut.length - 1);
		if (last >= 0xd800 && last <= 0xdbff) cut = cut.slice(0, -1);
	}
	return cut + "…";
}

// Pi's own prompt kinds are not the protocol's. The Program Status Protocol
// distinguishes permission (approve something), question (type an answer) and
// auth (sign in); a pi confirm is an approval, select/input/editor are answer
// prompts, and a custom prompt has no kind the protocol can name, so it stays
// empty and the panel and the alert keep their generic wording.
function promptKind(kind) {
	switch (String(kind || "")) {
		case "confirm":
			return "permission";
		case "select":
		case "input":
		case "editor":
			return "question";
		default:
			return "";
	}
}

// --------------------------------------------------------------- window id
//
// hyprctl reports the PID that owns each window — normally the terminal
// emulator — so walking our own parent chain finds it even under a shell or
// omarchy-launch-tui.
//
// A daemon-based multiplexer is the exception: herdr panes run under
// `herdr server`, so no ancestor owns a window. Those sessions get `herdrPane`
// and fall back to the focused window (the herdr UI the prompt was typed in).

function parentChain(pid) {
	const chain = [];
	let current = Number(pid) || 0;
	for (let i = 0; i < 16 && current > 1; i++) {
		chain.push(current);
		try {
			const stat = readFileSync(`/proc/${current}/stat`, "utf8");
			const close = stat.lastIndexOf(")");
			const fields = stat.slice(close + 2).split(" ");
			current = Number(fields[1]); // state then ppid
		} catch {
			break;
		}
	}
	return chain;
}

function activeWindowAddress() {
	try {
		const raw = execFileSync("hyprctl", ["-j", "activewindow"], {
			timeout: 1500,
			encoding: "utf8",
			stdio: ["ignore", "pipe", "ignore"],
		});
		const win = JSON.parse(raw);
		return String(win?.address || "");
	} catch {
		return "";
	}
}

// The pane a herdr-managed agent runs in, read from the environment herdr
// injects. Only a plain pane id is accepted, and it must start with an
// alphanumeric: `herdr agent focus "$2"` passes the id bare (herdr rejects a
// `--` separator), so a leading `-` or `.` could be read as an option.
// bin/muster-report and Model.js's safeHerdrPane hold the same shape.
function herdrPane() {
	if (String(process.env.HERDR_ENV || "") !== "1") return "";
	const pane = String(process.env.HERDR_PANE_ID || "");
	// Capped like every other field: an uncapped pane id would push the record
	// past the 64 KiB the reader accepts and make the session vanish silently.
	return /^[A-Za-z0-9][A-Za-z0-9:_.-]{0,63}$/.test(pane) ? pane : "";
}

// A multiplexer socket is an absolute path of plain segments: an empty, `.` or
// `..` segment would select a different server, and a segment outside
// [A-Za-z0-9._-] is a shape no writer or reader accepts. Only that shape is kept.
//
// The same rule is implemented three times on purpose — here, muster-report's
// socket_path_ok() and Model.js's safeSocketPath() — because each writer
// validates before it writes and none can call the others. A shared test table
// pins all three; change them together.
function socketPath(value) {
	const text = String(value || "");
	if (text.length === 0 || text.length > 256 || text.charAt(0) !== "/") return "";
	const parts = text.slice(1).split("/");
	for (const part of parts) {
		if (part === "" || part === "." || part === "..") return "";
		if (!/^[A-Za-z0-9._-]+$/.test(part)) return "";
	}
	return text;
}

// The socket of the herdr server this pane belongs to. A named herdr session
// (`herdr --session work`) listens on its own socket, and the click command has
// to point the herdr binary at it; empty in the default session. Only a plain
// absolute path is kept, like every other value that reaches the click command.
function herdrSocket() {
	if (herdrPane() === "") return "";
	return socketPath(process.env.HERDR_SOCKET_PATH || "");
}

// The tmux pane pi runs in, read from the environment tmux injects. Empty when
// pi is not inside tmux. tmux writes the id as '%' followed by digits, and a
// value from anywhere else is dropped rather than written to the record, so
// only a shape tmux itself produces can reach the click command.
function tmuxPane() {
	const pane = String(process.env.TMUX_PANE || "");
	return /^%[0-9]{1,6}$/.test(pane) ? pane : "";
}

// The tmux server socket, the first field of $TMUX
// ("<socket>,<pid>,<session>"). Empty means the default server. Only a plain
// absolute path is kept; a stray string would otherwise ride into the click
// command, while the pane id alone still focuses the default server.
function tmuxSocket() {
	if (tmuxPane() === "") return "";
	return socketPath(String(process.env.TMUX || "").split(",")[0]);
}

function resolveWindow() {
	try {
		const raw = execFileSync("hyprctl", ["-j", "clients"], {
			timeout: 1500,
			encoding: "utf8",
			stdio: ["ignore", "pipe", "ignore"],
		});
		const clients = JSON.parse(raw);
		let matches = [];
		for (const pid of parentChain(process.pid)) {
			const found = clients.filter((client) => Number(client.pid) === pid);
			if (found.length > 0) {
				matches = found;
				break;
			}
		}
		if (matches.length === 0) {
			// A multiplexer pane has no terminal window in its ancestry: herdr
			// panes are parented to the herdr server, a tmux pane to the tmux
			// server. The prompt was submitted from the client, so the focused
			// window is it.
			return herdrPane() !== "" || tmuxPane() !== "" ? activeWindowAddress() : "";
		}
		if (matches.length === 1) return String(matches[0].address || "");
		// A single-instance terminal (ghostty, kitty) reports one pid for every
		// window, so the parent chain cannot tell them apart. The window the user
		// just typed in is this session's, so prefer the focused one, then the
		// most recently focused.
		const focused = activeWindowAddress();
		const hit = matches.find((client) => String(client.address) === focused);
		if (hit) return String(hit.address || "");
		matches.sort((a, b) => (Number(a.focusHistoryID) || 1e9) - (Number(b.focusHistoryID) || 1e9));
		return String(matches[0].address || "");
	} catch {
		// Not Hyprland, or hyprctl is unavailable. The record still works; the
		// panel just cannot focus a window for it.
	}
	return "";
}

// ------------------------------------------------------------------ writer

// The last thing the user typed, read back from a resumed session so the card
// is not blank until the next prompt. `getBranch()` returns SessionEntry[];
// user messages carry `message.content` as a string or text blocks.
function messageText(message) {
	const content = message?.content;
	if (typeof content === "string") return content;
	if (Array.isArray(content)) {
		return content
			.filter((part) => part?.type === "text" && typeof part.text === "string")
			.map((part) => part.text)
			.join(" ");
	}
	return "";
}

function lastUserPrompt(ctx) {
	try {
		const branch = ctx?.sessionManager?.getBranch?.() || [];
		for (let i = branch.length - 1; i >= 0; i--) {
			const entry = branch[i];
			if (entry?.type !== "message" || entry.message?.role !== "user") continue;
			const text = messageText(entry.message).trim();
			if (text) return text;
		}
	} catch {
		// No session manager, or no history yet.
	}
	return "";
}

let recordFile = "";
let record = null;
let heartbeat = null;

function writeRecord() {
	if (!recordFile || !record) return;
	// The directory that was vetted at session start is not necessarily the
	// directory this write would land in; if it is no longer there, skip the
	// write rather than publish a prompt somewhere else.
	if (!stateDirIsPinned()) return;
	// Stage in an exclusive, unpredictable temp file: the `wx` flag is
	// O_CREAT|O_EXCL and refuses an existing path, including a symlink, and the
	// random suffix cannot be predicted and pre-created. The old `${recordFile}.tmp`
	// was predictable and opened with `w`, which follows a symlink and can truncate
	// another file. The rename publishes atomically.
	const payload = JSON.stringify(record);
	// Every field is capped, so this is a backstop: a record the reader would
	// refuse is never written in the first place.
	if (new TextEncoder().encode(payload).length > MAX_RECORD_BYTES) return;
	const tmp = `${recordFile}.${randomBytes(8).toString("hex")}.tmp`;
	try {
		writeFileSync(tmp, payload, { mode: 0o600, flag: "wx" });
		try {
			chmodSync(tmp, 0o600);
		} catch {
			// Best effort; the check below decides whether it is publishable.
		}
		// The staged record is verified before it is published: a filesystem that
		// ignores the mode would otherwise put the prompt somewhere other local
		// users can read.
		if ((lstatSync(tmp).mode & 0o777) !== 0o600) {
			throw new Error("muster staging file is not owner-only");
		}
		renameSync(tmp, recordFile);
	} catch {
		// A failed status write must never break the agent loop, and it must not
		// leave a staging file behind.
		try {
			rmSync(tmp, { force: true });
		} catch {
			// Nothing more to do.
		}
	}
}

function touch(extra) {
	if (!record) return;
	record.updatedAt = Date.now();
	record.seq = (record.seq || 0) + 1;
	if (extra) Object.assign(record, extra);
	writeRecord();
}

function startSession(pi, ctx) {
	try {
		privateStateDir();
	} catch {
		return;
	}

	let sessionId = "";
	try {
		sessionId = String(ctx?.sessionManager?.getSessionId?.() || "");
	} catch {
		// Session manager not ready; fall back to the process id below.
	}

	let name = "";
	try {
		// Capped like every other writer: a record is a fixed small object, and
		// the shell re-reads and re-renders it on every scan.
		name = stripControl(pi?.getSessionName?.() || "").slice(0, 80);
	} catch {
		name = "";
	}

	// Capped like bin/muster-report: the shell re-reads and re-renders this on
	// every scan, and a path longer than this is not a path worth showing.
	const cwd = stripControl(ctx?.cwd || process.cwd() || "").slice(0, 1024);
	// The file name carries a short hash of the session id, so it cannot collide
	// with bin/muster-report's `<agent>~<session>.json` or with another id that
	// sanitises to the same prefix; the bridge is the only writer for it.
	const sessionKey = sessionId || String(process.pid);
	recordFile = join(stateDir(), `${AGENT}-${sanitize(sessionKey)}-${shortHash(sessionKey)}.json`);
	record = {
		schemaVersion: SCHEMA_VERSION,
		agent: AGENT,
		sessionId: stripControl(sessionId || String(process.pid)).slice(0, 120),
		name,
		cwd,
		project: basename(cwd).slice(0, 256),
		state: ctx?.isIdle?.() === false ? "working" : "idle",
		message: "",
		kind: "",
		pid: process.pid,
		windowAddress: validWindowAddress(resolveWindow()),
		herdrPane: herdrPane(),
		herdrSocket: herdrSocket(),
		tmuxPane: tmuxPane(),
		tmuxSocket: tmuxSocket(),
		updatedAt: Date.now(),
		completedRuns: 0,
		lastPrompt: truncate(lastUserPrompt(ctx), 240),
		seq: 1,
	};
	writeRecord();

	if (!heartbeat) {
		heartbeat = setInterval(() => touch(), HEARTBEAT_MS);
		heartbeat.unref?.();
	}
}

function stopSession() {
	if (heartbeat) {
		clearInterval(heartbeat);
		heartbeat = null;
	}
	// Only clean up inside the directory that was vetted at session start. If it
	// was replaced since, this path names someone else's directory and the unlink
	// would delete a record there.
	if (recordFile && stateDirIsPinned()) {
		try {
			rmSync(recordFile, { force: true });
		} catch {
			// Nothing to clean up.
		}
	}
	recordFile = "";
	record = null;
}

// ------------------------------------------------------------------- hooks

export default function (pi) {
	let rootSession = false;
	let runActive = false;
	let uiPrompts = 0;

	function enabled(ctx) {
		return rootSession && ctx?.mode === "tui";
	}

	function setState(state, extra) {
		if (!record) return;
		// The bridge replaces the whole record rather than merging, so every
		// transition that is not blocked clears the kind with the message.
		touch({ state, message: "", kind: "", ...extra });
	}

	pi.on("session_start", async (_event, ctx) => {
		// TUI only: print/JSON runs have no terminal for the panel to focus,
		// and RPC reports a UI while still being headless.
		if (ctx?.mode !== "tui") return;
		rootSession = true;
		runActive = false;
		uiPrompts = 0;
		startSession(pi, ctx);
	});

	pi.on("session_shutdown", async () => {
		if (!rootSession) return;
		stopSession();
		rootSession = false;
	});

	pi.on("session_info_changed", async (event) => {
		if (!rootSession || !record) return;
		// Capped like the name in startSession: an uncapped rename would push the
		// record past the reader's 64 KiB limit and make the session vanish from
		// the widget with no diagnostic.
		touch({ name: stripControl(event?.name || "").slice(0, 80) });
	});

	pi.on("before_agent_start", async (event, ctx) => {
		if (!enabled(ctx)) return;
		runActive = true;
		// The user just submitted this prompt, so the focused window is this
		// session's terminal. Re-resolving here pins a single-instance
		// terminal's per-window address that the chain alone cannot pick.
		setState("working", {
			lastPrompt: truncate(event?.prompt, 240),
			windowAddress: validWindowAddress(resolveWindow()),
			herdrPane: herdrPane(),
			herdrSocket: herdrSocket(),
			tmuxPane: tmuxPane(),
			tmuxSocket: tmuxSocket(),
		});
	});

	pi.on("agent_start", async (_event, ctx) => {
		if (!enabled(ctx)) return;
		if (runActive) return;
		runActive = true;
		setState("working");
	});

	// Blocking UI prompts are the "needs you" state. Coalesced the same way
	// the shell treats nested prompts.
	pi.on("ui_prompt_start", async (event, ctx) => {
		if (!enabled(ctx)) return;
		uiPrompts += 1;
		touch({
			state: "blocked",
			kind: promptKind(event?.kind),
			message: truncate(event?.title || event?.kind || "waiting for input", 120),
		});
	});

	pi.on("ui_prompt_end", async (_event, ctx) => {
		if (!enabled(ctx)) return;
		uiPrompts = Math.max(0, uiPrompts - 1);
		if (uiPrompts > 0) return;
		setState(ctx?.isIdle?.() === true ? "idle" : "working");
	});

	// agent_settled is the only "pi will not continue on its own" signal:
	// agent_end can still be followed by a retry, compaction, or a queued
	// follow-up. completedRuns is what makes the watcher alert exactly once.
	pi.on("agent_settled", async (_event, ctx) => {
		if (!enabled(ctx)) return;
		if (ctx?.isIdle?.() !== true) return;
		runActive = false;
		uiPrompts = 0;
		touch({
			state: "idle",
			message: "",
			kind: "",
			completedRuns: (record?.completedRuns || 0) + 1,
		});
	});
}
