# Muster

**English** · [中文](README.zh.md)

Live coding-agent sessions in the Omarchy bar, with a completion sound and a
desktop notification — no multiplexer required, and a click jumps to the right
pane when you do use one (tmux or herdr).

- **Bar chip** — one mark per agent that has a session, in the order that needs
  attention (blocked first, then working). Each mark is coloured by its own
  session's state — the urgent colour when that agent is blocked, the theme
  accent while it runs, plain bar text when it is idle — so a mixed bar reads at
  a glance instead of turning one colour. The marks are omarchy's own — the
  named glyphs in its brand font — rather than invented symbols. The chip is one
  icon slot, in a bar of either direction, and never grows with the number of
  sessions: from the second agent
  on, the marks travel through that slot — sideways in a horizontal bar, up in a
  vertical one — and wrap without a gap, the way the media widget runs a long
  track title. So a busy bar never pushes the clock around, and every agent gets
  a mark however many are running. Always visible; a double check when nothing
  is running, because a chip that disappears is a chip you cannot click.
- **Panel** (click the chip) — one card per session: the agent's mark and the
  folder it is working in, then whatever the state has to say (the last prompt,
  or, when it is blocked, which kind of block it is — needs permission, has a
  question, needs sign-in — and the writer's message). No agent name on the
  card — the mark says who, the folder says where. The card interior is always
  the same grey; the state lives on the rim and in the title: a working card
  gets a soft theme-coloured rim that breathes, a blocked card the urgent
  colour, idle nothing. No elapsed timers: the panel answers "is anything running and does it
  need me".
- **Alerts** — when a run finishes, a sound and an Omarchy notification.
  Clicking the notification focuses that session's terminal — and, for a session
  inside tmux or herdr, switches the multiplexer to the pane it runs in. In the
  panel, **left-clicking a card** focuses that session's terminal too, and
  **right-clicking** one fires the same alert on demand, with `test` in the
  notification title so it cannot be mistaken for a real completion.

## Screenshot

![The panel: a blocked card with its message, two working sessions and an idle one](preview.png)

One image, and it doubles as the marketplace listing card: the panel alone, cut
out of a real 1:1 capture, on a transparent canvas with no desktop behind it.
The four sessions in it are synthetic records, so the shot is not somebody's own
work.

## How it gets state

**Records only.** Agents write one small JSON file per session and the plugin
watches the directory. The state is never inferred from a window title or a
process list, and there is no rule engine — nothing that can guess a state
wrong or silently stop working. (The window id *is* looked up from the parent
chain when a record is written, but only to make a click focus the right
terminal; it never decides a session's state.) The bundled pi bridge reports exact `working` / `blocked` / `idle`,
plus a `completedRuns` counter that makes "a run just finished" unmissable.

Adding an agent is therefore also exact: write records. See
*Adding another agent* below.

## Install

```bash
# 1. the shell plugin
omarchy plugin add https://github.com/77-223255/omarchy-muster.git --enable
omarchy plugin enable shienze.muster left     # placement, if you skipped --enable

# 2. the pi bridge: add the plugin's own file to ~/.pi/agent/settings.json
#    "extensions": ["~/.config/omarchy/plugins/shienze.muster/pi/muster.ts"]

# 3. verify every dependency it shells out to
~/.config/omarchy/plugins/shienze.muster/bin/muster-doctor
```

The `extensions` entry is the recommended way to load the bridge: it points at
the plugin's own file, so `omarchy plugin update shienze.muster` updates the
bridge in place, and removing the plugin cannot leave a dangling link behind.

The older symlink still works:

```bash
ln -sfn ~/.config/omarchy/plugins/shienze.muster/pi/muster.ts \
        ~/.pi/agent/extensions/muster.ts
```

Its one caveat: `omarchy plugin remove shienze.muster` deletes the target and
leaves a broken symlink in `~/.pi/agent/extensions/`, so delete that file
yourself.

Restart pi for the bridge to load. Changing a `.qml` file hot-reloads the
widget, but `Model.js` (a cached QML library) and the IPC target only change
on `omarchy restart shell`.

### Working from a checkout

`omarchy plugin add` already leaves a Git checkout at
`~/.config/omarchy/plugins/shienze.muster/`, complete with its `origin` remote,
so edit the files there: the widget hot-reloads on every `.qml` save, and you can
branch, commit, and push from that directory like any other clone.
`omarchy plugin update shienze.muster` brings new upstream commits into it.

If you would rather work in a checkout you keep elsewhere, point the plugin path
at it with a symlink — the shell follows the symlink, and the plugin id still
comes from `manifest.json`:

```bash
ln -sfn ~/Projects/omarchy-muster ~/.config/omarchy/plugins/shienze.muster
omarchy-shell shell rescanPlugins
omarchy plugin enable shienze.muster left
```

## Removal

```bash
# 1. the pi bridge: delete its entry in ~/.pi/agent/settings.json's
#    "extensions" array — or, if you used the symlink, remove the link
rm -f ~/.pi/agent/extensions/muster.ts

# 2. the shell plugin (removes the bar entry and the plugin directory)
omarchy plugin disable shienze.muster
omarchy plugin remove shienze.muster

# 3. the session records it read
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/muster"
```

`omarchy plugin remove` deletes the plugin directory and its entry in
`~/.config/omarchy/shell.json`, and nothing else. Omarchy's notification state
under `~/.local/state/omarchy/notifications/` (`live.json`, `history.json`,
`quiet.json`) is the shell's own; delete it too if you want the toast history
and quiet state gone. If you installed from a
checkout with the symlink above, delete the symlink and your clone instead:

```bash
rm -f ~/.config/omarchy/plugins/shienze.muster
rm -rf ~/Projects/omarchy-muster
```

Nothing outside `~/.config/omarchy/`, the state home and the shell's own log is
written, and no user configuration is overwritten without you doing it from the
panel. The state home is `$XDG_STATE_HOME` (or `~/.local/state`), and the plugin
creates `omarchy/muster/sessions` and `omarchy/muster/marks` under it — plus
`omarchy` itself and `~/.local/state` if they are not there yet. (A record that
cannot be parsed is reported once in the shell log, so the shell journal can
contain that file's name.) Removing the plugin does not remove that state; the
uninstall step above does. (The
completion alert also asks omarchy's own notification service to show a toast,
and that service keeps its state under `~/.local/state/omarchy/notifications/`;
the plugin sends it no prompt, message, session name or working directory —
only the agent's label, a fixed state word, and the window id the click needs.)

**Privacy.** A record includes the last user prompt and the working directory.
That state never leaves this machine. The `sessions/` directory and its
records are created owner-only (`0700` / `0600`) so another local user cannot
read them, and `muster-doctor` reports the modes if you want to check.

The prompt, the blocked detail, the session name and the working directory
never travel as a command-line argument, where any local process could read
them from `/proc/<pid>/cmdline`. `bin/muster-report` takes them on file
descriptors
(`--prompt-fd`, `--message-fd`, `--name-fd`, `--cwd-fd`) and hands them to `jq`
through `--rawfile`, so the values themselves never appear in any process's
command line — only `/dev/fd/N` does. There is no `--name` / `--cwd` /
`--prompt` / `--message` option to fall back on: they are refused. Every value
that reaches a command line is held to a shape that cannot carry text:
`--agent` and `--session` name the record file and are limited to a plain id
charset (`[A-Za-z0-9._-]`), `--pid` to digits because it reaches bash
arithmetic, `--window` to `auto`/`none`/a hex address, `--state` to the four
state words, `--kind` to `permission`/`question`/`auth` (or empty), `--herdr-pane`
to a 64-character pane id, `--tmux-pane` to a `%`
plus digits (or empty, outside tmux), and `--herdr-socket` / `--tmux-socket`
to an absolute path of plain segments (each `[A-Za-z0-9._-]`, none empty, `.`
or `..`). A socket that is not that shape is dropped, not fatal: the jump
falls back to the default server.

The path is vetted the same way: every component under the state home that
this plugin creates must be a real directory owned by you, so a symlink dropped
at `…/omarchy/muster` cannot move the sessions directory somewhere else. The
writer locks that directory read-only instead of taking a predictable lock
file, and stages each record with an exclusive create written by the same open
that fills it (`O_EXCL`), before the atomic rename — a same-user writer cannot
plant a symlink or a hardlink and redirect the write at another file — every record operation addresses
it through that locked descriptor, so a directory swapped out mid-run is not
followed. The shell's mark SVGs are written the same way: the directory chain is
entered and re-checked at each level before anything is staged. Every field is
capped (prompt/message 240 characters, name 80, cwd 1024, pane 64, project 256)
and the merged record is measured, so one record can never exceed the 64 KiB the
reader accepts. A record left behind by a killed agent is deleted a week later
when the shell next starts; a staging file from an interrupted write goes after
an hour.

The reader treats a record as untrusted: it refuses to follow a symlink,
refuses anything that is not a plain file, and reads at most 64 KiB, so a
record an agent writes cannot point the shell at another file, make it wait on
a special file, or make it read without bound. The `quiet.json` read follows
the same rule: only when an alert is about to ring, only a plain file you own,
only a bounded read — a missing, unreadable or malformed file reads as "not
silent", so a broken state file never costs an alert.

## Notification content

The toast ships content-free — the agent and a fixed state word, not the prompt
— because the text still travels through `omarchy-notification-send`'s argv
(visible from `/proc/<pid>/cmdline`) and the notification engine persists the
summary and body in its history under
`~/.local/state/omarchy/notifications/`, so a prompt placed there would be
visible in the sender's argv and kept on disk. The content variant is the
widget's `notifyContent` setting (off by default), exposed by the manifest
schema; it is an explicit opt-in, not a hidden source edit.

The toast names its sender as `Muster`, so the current Omarchy notification
engine groups Muster's cards, applies Do Not Disturb and per-source snoozes,
and keeps them in history. (The sender's default name, `omarchy-action`, is
reserved for Omarchy's own confirmation toasts: it bypasses quiet and is
dropped when silenced.) The state mark is sent with `--image`; the engine's
`-i` is a themed icon name, not a file path.

The chime follows the shell's own silence rules, not the toast alone: it stays
quiet while Do Not Disturb is on (the shell persists it at
`~/.local/state/omarchy/notifications/quiet.json`; the chime reads that file
with a bounded `bash` check only when an alert is about to ring, never watches
it — a FIFO or symlink planted there must not be able to block the long-lived
shell) and while a real fullscreen window is on the focused monitor, where the
shell silences cards too. Only the sound is gated — whether a card appears is
still the shell's decision, and a `hyprctl` that fails is read as "not
fullscreen" so a broken tool never costs an alert.

A repeat completion updates its own card instead of stacking a second one: the
sender prints the id it was given (`-p`) and the next alert for that session
hands it back (`-r`); the key is the session's record, not the pid. If that
update fails, the id is dropped and the alert is retried once as a new card, so
a sender hiccup cannot silence that session forever — and a watchdog plus a
16-item queue bound a sender that hangs or vanishes.

## Using it

| Where | Action |
|-------|--------|
| Bar chip | left click = panel, middle click = test alert |
| Panel card | left click = focus that session's terminal, right click = test alert |
| Panel keys | `j`/`k` move, Enter focuses the selected card, `t` tests it, Esc closes |
| IPC | `omarchy-shell shienze.muster <open\|close\|toggle\|test\|focus\|status>` |

```bash
omarchy-shell shienze.muster status | jq '.details[]'
# {"agent":"pi","state":"working","folder":"tiny-model-primitives",
#  "pid":835161,"completedRuns":3,"window":"0x601dc3f347b0","pane":"","herdrSocket":"",
#  "tmux":"%3","tmuxSocket":"/tmp/tmux-1000/default"}
```

`focus` jumps without the panel — the same code a card's left click runs — by
the index `status` lists or by the address the session is focused by, so a
keybinding can reach a session too:

```bash
omarchy-shell shienze.muster focus 0        # the first session status lists
omarchy-shell shienze.muster focus w1:p2    # the session in that herdr pane
omarchy-shell shienze.muster focus 0x601dc3f347b0
```

An IPC jump is throttled to one per second — the method is reachable by any
same-user process and each jump spawns a shell, like a test alert. The panel's
own card click is not throttled.

## Settings

Two toggles, in the panel and in `~/.config/omarchy/shell.json`:

| Key | Default | Meaning |
|-----|---------|---------|
| `soundEnabled` | `true` | Chime when a run finishes |
| `notifyEnabled` | `true` | Desktop notification when a run finishes |

Everything else is deliberately internal — a widget whose alerts went quiet
because of a stray setting is worse than one you tune by editing a line. The
service constants live at the top of `Service.qml`, the two sound constants in
`Chime.qml`:

| Constant | Value | Meaning |
|----------|-------|---------|
| `refreshIntervalSec` | `2` | Fallback rescan cadence; `inotifywait` makes new records appear at once |
| `staleAfterSec` | `120` | Forget a record whose writer stopped (the bridge heartbeats every 30s) |
| `debounceMs` | `2000` | One alert per 2s: a completion inside the window is dropped |
| `soundFile` | freedesktop `complete.oga` | |
| `soundPlayer` | `paplay` | `pw-play` / `mpv` work too |

## Motion

The panel's content arrives with a short fade and a 6 px rise (cards staggered
~30 ms apart, the whole reveal under 250 ms), and state changes cross-fade their
rim and title rather than snap. Every duration goes through the shell's
`Style.duration()`, so `omarchy toggle animations off` turns all of it into an
instant state change — the working card's breathing rim included. Nothing
animates while the panel is closed.

## Language

The panel, the chip's tooltip and the alert text follow the language picked
under **Setup › Region › Language** live, the way the shell's own strings do:
the catalogues in `i18n/` are read through the shell's `Commons.Translations`,
and a missing entry falls back to English. English and Simplified Chinese
(`zh-CN.json`) ship. Adding a language is one flat JSON file named for its
Omarchy code (`da.json`, `pt-BR.json`, … —
`$OMARCHY_PATH/default/i18n/locales.json` lists all fifty). Agent and product
names, the `Muster` brand and paths stay untranslated, and a state word keeps
its meaning rather than its spelling. `tests/security.py` holds the catalogues
to each other — same keys, same `%1` placeholders, no empty value — and to the
keys the QML actually asks for.

The plugin's name and description in `manifest.json` are not translated: they
are the shell's plugin list, not this plugin's own text.

## The record contract

One JSON object per session in
`$XDG_STATE_HOME/omarchy/muster/sessions/` (default
`~/.local/state/...`). Any filename ending in `.json`. Write it atomically
(temp file + `rename`) and re-touch it as a heartbeat.

| Field | Notes |
|-------|-------|
| `schemaVersion` | `1` |
| `agent` | required; any id works, and omarchy's own aliases (`claude-code`, `oh-my-pi`, `cursor`, …) fold into their canonical agent |
| `sessionId`, `name`, `cwd`, `project` | identity and display; `project` defaults to the basename of `cwd` |
| `state` | `working` \| `blocked` \| `idle` \| `unknown` |
| `kind` | `permission` \| `question` \| `auth`; blocked only — says whether the card waits on an approval, an answer or a sign-in. Empty for any other state, and a blocked report without it clears it. |
| `message` | shown when `blocked` |
| `lastPrompt` | shown on the card |
| `pid` | owning process; also how duplicate records are collapsed |
| `windowAddress` | Hyprland address; makes the notification's click focus that terminal |
| `herdrPane` | herdr pane id (`w1:p6`); a herdr session's pane has no window of its own, so a click switches to it with `herdr agent focus` |
| `herdrSocket` | herdr server socket (absolute path, from `$HERDR_SOCKET_PATH`); empty means the default session, and a named one (`herdr --session work`) needs it or the click would address the default server |
| `tmuxPane` | tmux pane id (`%3`); a click selects the window and pane and moves the attached client to it |
| `tmuxSocket` | tmux server socket (absolute path, from `$TMUX`); empty means the default server |
| `updatedAt` | ms epoch; drives staleness (`staleAfterSec`) |
| `completedRuns` | **the alert trigger** — increment once per finished run |
| `seq` | monotonic writer counter, used to pick the freshest of two records for one pid |

Both socket fields follow the same absolute-path rule as the CLI options. A
writer that inherits one re-validates it before publishing; a value that is not
that shape is stored empty rather than failing the write.

The alert fires on a `completedRuns` **increase**, not on a state change, so a
short run that goes `working → idle` between two scans still chimes exactly
once.

## The agents omarchy ships

All twenty-two agent ids `omarchy default agent` accepts, plus its `local`
entry, are known by name, along with the spellings that command itself folds —
`claude-code`, `oh-my-pi`, `open-code`, `cursor`, `github-copilot`, `gemini`,
`gemini-cli`, `antigravity`, `antigravity-cli`, `kimi-code`, `qwen-code`,
`deepseek`, `deepseek-harness`, `minimax`, `minimax-code`, `kilocode`,
`kilo-code`, `devin-cli`, `ampcode`, `openrouter`, `muse-code`, `musecode` —
and a few that only this plugin folds (`anthropic`, `openai-codex`,
`pi-coding-agent`, `cursor-cli`, `google-antigravity`, plus the retired `kiro`,
`command-code` and `cmdc`). A record written under any of them groups with the
canonical agent instead of becoming a second one. `gemini` and its old
spellings fold into `agy`: omarchy replaced the Gemini CLI with Antigravity and
sends them there too, so the mark and the label follow.

The ids and the aliases are `Model.js`'s `AGENTS` and `ALIASES` tables, which
mirror the list `omarchy default agent`
(`/usr/share/omarchy/bin/omarchy-default-agent`) prints. The marks are the
named glyphs in `/usr/share/fonts/omarchy/omarchy.ttf` (U+E900–U+E923) plus
Copilot's Nerd Font glyph; `tests/security.py` holds the mark tables to each
other.

`kiro-cli` and `commandcode` are no longer selectable defaults, but the font
keeps their glyphs (U+E914, U+E91A) for records written under them; `goose`,
`mistral` and `phantombot` are the reverse, glyphs (U+E913, U+E915, U+E91B) with
no default-agent id. `local` is label-only: omarchy draws `local.svg`, Muster
shows "Local model" with no mark. `grok` stays "Grok" although the menu's
`install.ai.cli.grok` row reads "Grok Build": the command still says "Grok".

Anything else works too and is shown under its own id (no mark until one is
given). Adding an agent is one line in the `AGENTS` table at the top of
`Model.js`, carrying omarchy's own codepoint for it — plus one line in
`Service.qml`'s `markScript` if you want the completion toast to carry that
agent's icon too, since the toast icon is a generated SVG named after the id.
The two tables are compared by `tests/security.py`, so an agent added to one
and not the other fails the suite instead of showing up as a missing mark.

## Adding another agent

`bin/muster-report` is the writer for everything that is not pi:

```bash
report=~/.config/omarchy/plugins/shienze.muster/bin/muster-report

$report --agent claude --session "$SESSION_ID" --state idle --completed  # chime + popup
$report --agent claude --session "$SESSION_ID" --state blocked --kind permission  # needs approval
```

`$report --help` lists every option, including the descriptor and multiplexer
overrides. Everything you would otherwise type goes in on a file descriptor —
`--prompt-fd`, `--message-fd`, `--name-fd`, `--cwd-fd` — never as an argument,
because a command line is world-readable through `/proc/<pid>/cmdline` while
the process runs. `0` is stdin; any other descriptor works too, and a here-string
(`3<<<"$TITLE"`) is the shortest way to hand one over. The working directory
defaults to the caller's `$PWD`, so `--cwd-fd` is only needed when the agent
runs somewhere else.

It resolves the terminal window from `--pid` (default `$PPID`) through the
Hyprland client list, so the notification's click focuses the right terminal
without extra plumbing. A multiplexer hides the pane from that window: the pane's
process either has no window in its ancestry (herdr's parent is the
`herdr server` daemon) or the window belongs to the server, not the pane.
Inside herdr the report records `$HERDR_PANE_ID` and `$HERDR_SOCKET_PATH`;
inside tmux it records `$TMUX_PANE` and the socket from `$TMUX`, so the click
moves the multiplexer to that pane as well as focusing the terminal.
`--herdr-pane`, `--herdr-socket`, `--tmux-pane` and `--tmux-socket` override
the environment when a wrapper knows better. A pane id
is stable for the life of the pane, so a later report that carries no pane
(a hook with no multiplexer in its environment) keeps the one already in the
record instead of erasing it. A Claude Code `Stop` hook is then one line:

```jsonc
// ~/.claude/settings.json
{ "hooks": { "Stop": [ { "hooks": [ { "type": "command",
  "command": "~/.config/omarchy/plugins/shienze.muster/bin/muster-report --agent claude --session \"$CLAUDE_SESSION_ID\" --state idle --completed" } ] } ] } }
```

### What omarchy does and does not provide

There is no unified agent-state hook to plug into. What exists is adjacent:

- `omarchy agent` launches the default agent and stamps every launched window
  with the class **`org.omarchy.agent`** (deliberately the same class for all of
  them, for window rules and themes). That is a reliable "this is an
  omarchy-launched agent window" signal, but it says nothing about which agent
  it is or whether it is working — and `--inline` skips it.
- `omarchy agent logo <id>` prints the path of the agents panel's SVG mark for
  that id (falling back to `local.svg` when the panel has no asset for it). The
  panel's asset set covers only about thirty ids, and has none for `pi`, `omp`,
  `ori`, `crush`, `freebuff`, `kilo` or `amp` — which is why the chip's marks
  are the font's named glyphs rather than those SVGs.
- `omarchy agent resume` arms a resume at the next login (or on every login),
  restoring a session rather than reporting its live state.
- `~/.config/omarchy/hooks/<event>.d/` are lifecycle hooks only:
  `battery-low`, `font-set`, `post-boot`, `post-update`, `pre-refresh-pacman`,
  `theme-set`. None of them fire on agent activity.
- Omarchy now installs herdr's agent integrations
  (`omarchy-agent-integrate-herdr`), so an agent it sets up reports its
  lifecycle state to herdr; that state lives in herdr (`herdr agent list`), not
  in a file the shell can read. It tells herdr the state of each integrated
  session, but it is not a substitute for the bar widget: Muster still needs its
  own record.
- `omarchy-agent-usage-<agent>` *is* a unified plugin interface, but for quota:
  one collector per agent, writing one JSON record that `omarchy.agents` reads.
  This plugin deliberately mirrors that shape for live state.

So state has to come from the agent itself: a hook where the agent has one
(Claude's `Stop`, Codex's `notify`, pi's extension API), or a wrapper where it
has not. Either way the sink is the same one-line call above.

## Security checks

`python3 tests/security.py` is the adversarial suite distilled from the
[agent-security-playbook](https://github.com/77-223255/agent-security-playbook).
It uses temporary state homes and never touches the installed plugin's records.
Its gates are:

- the static tools — shellcheck, semgrep, gitleaks and qmllint, plus `omarchy
  plugin validate` where Omarchy is installed;
- the writer and reader under attack — hostile umask and permission repair,
  symlink/FIFO/oversized records, argv and arithmetic injection, lock
  concurrency and timeout, a 10 000-file listing, and the exact QML read, setup
  and mark scripts;
- the chime and the sender — the quiet-flag read's shape and HOME-based path,
  the 8 s watchdog and 16-item queue, and the `-p`/`-r` retry;
- catalogue parity — both `i18n/` catalogues carry the same keys and `%1`
  placeholders, and every key the QML asks for is in `en.json`;
- the three-way socket-validator table — the same accept/reject set run through
  bash's `socket_path_ok`, `pi/muster.ts`'s `socketPath` and `Model.js`'s
  `safeSocketPath`.

Where the machine can also render it, `omarchy agent look plugin` runs under a
Wayland session and fails on any QML error.

`python3 tests/click-targets.py` is the other suite, and it runs against the
desktop rather than a temporary state home: it creates one session in each of
the three shapes a session can be jumped to — a plain terminal (Hyprland focuses
the window), a tmux pane (the session is pointed at its window and pane) and a
herdr pane (the server focuses it, over the session's own socket) — drives the
`focus` IPC method, which is the code a card's left click and a notification's
click run, and checks that the jump actually landed. Each case is skipped when
its tool is missing (`hyprctl`, `tmux`, `herdr` + `pi`), and every fixture is
removed at the end: records through `muster-report --remove`, the tmux server by
killing it, the herdr session by stopping it. `--only tmux` runs one case and
`--keep` leaves the fixtures behind.

A `--` separator in the herdr focus call used to make every herdr jump a silent
no-op (herdr's parser rejects it, and the step ends in `|| true`); the live suite
is what caught it, and it is now what keeps it caught.

## Dependencies

No build step, no package manager, no network access. The languages are the
hosts' contracts, not a choice: an omarchy bar widget/service must be QML, a pi
extension must be TypeScript.

| Piece | Language | Depends on |
|-------|----------|-----------|
| `Service.qml`, `BarWidget.qml`, `Panel.qml`, `Record.qml`, `Chime.qml` | QML | omarchy shell (Quickshell, Qt 6), plus the host tools `muster-doctor` checks |
| `Model.js` | JavaScript (QML engine) | nothing |
| `pi/muster.ts` | TypeScript | pi's bundled Bun runtime; node builtins only, zero npm packages |
| `bin/muster-report` | Bash | `jq`, `flock`, `awk` and coreutils |
| alerts | — | `paplay` (or `pw-play`/`mpv`) and `omarchy-notification-send` |

`bin/muster-doctor` is the exhaustive list: it checks every tool these pieces
shell out to (`--json` for machines) and exits non-zero when a required one is
missing. An unlinked pi bridge is reported as optional, not missing: the bridge
is only needed if you use pi.

Rust would not help here. It cannot be a Quickshell plugin or a pi extension,
so a compiled component could only be a separate daemon with a socket — which
is the heavy thing this plugin exists to avoid — or a replacement for a
`jq`+`flock` script on a machine that already ships both.

## Deliberately out of scope

Detecting agents that publish nothing (window-title scraping, process
sniffing). It was built, it worked, and it was ~700 extra lines plus a rule
engine, because a widget outside the terminal cannot see the pane contents —
and terminals that host several windows in one process (ghostty
single-instance, kitty) make `pid → window` ambiguous, so a title match alone
proves very little. The honest fix for a new agent is a hook. If automated
detection is ever wanted, the cheap version is gated on omarchy's own
`org.omarchy.agent` class rather than on process sniffing, and it belongs in
its own small plugin, not here.

## Files

| Path | Purpose |
|------|---------|
| `manifest.json` | plugin manifest (`service` + `bar-widget`) |
| `Service.qml` | singleton: watch records, sort sessions, fire alerts |
| `Chime.qml` | completion chime: silence rules, fullscreen probe, watchdog and queue |
| `BarWidget.qml` | bar chip, settings push, IPC |
| `Panel.qml` | session panel and the two toggles |
| `Record.qml` | one watched session record |
| `Model.js` | record normalization, ordering, agent names and marks |
| `i18n/en.json`, `i18n/zh-CN.json` | the plugin's own strings, one flat catalogue per Omarchy language code |
| `pi/muster.ts` | pi → record bridge |
| `bin/muster-report` | record writer for other agents |
| `bin/muster-doctor` | dependency check |
| `tests/security.py` | adversarial security checks from the playbook |
| `tests/click-targets.py` | live jump test for the three targets: window, tmux pane, herdr pane |
| `preview.png` | the panel screenshot, and the marketplace listing card |
| `docs/submission-body.md` | the exact issue body for a marketplace listing |
| `docs/marketplace-submission.md` | how to file that issue |

## Troubleshooting

```bash
omarchy-shell shienze.muster status | jq '.details[]'   # what the widget sees
~/.config/omarchy/plugins/shienze.muster/bin/muster-doctor   # dependencies
journalctl --user --since "5 min ago" -o cat SYSLOG_IDENTIFIER=omarchy-shell | grep -i muster
omarchy-shell shienze.muster test                        # prove the alert path
```

- **Chip stays dim**: no record is being written. Run an agent, or write one by
  hand with `muster-report`.
- **A session lingers after a crash**: it disappears from the widget
  `staleAfterSec` after the last heartbeat, and its record is deleted a week
  later (the shell prunes old records when it starts).
- **No sound**: `command -v paplay`, and check the *Sound* toggle in the panel.
- **IPC function missing after an edit**: `omarchy restart shell`.

## License

MIT — see [LICENSE](LICENSE).
