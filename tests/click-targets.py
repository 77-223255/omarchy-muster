#!/usr/bin/env python3
"""Click targets: the three futures a session's jump can have.

A Muster session is jumped to one of three ways, and each is a different
mechanism in `Service.qml`'s focus command:

* a plain terminal — Hyprland focuses the window the agent runs in;
* tmux — the pane's session is pointed at its window and pane, then an attached
  client is switched to it;
* herdr — the daemon-hosted pane is focused by `herdr agent focus`.

The panel card's left click, the notification's click and the `focus` IPC method
all run that one command, so this suite drives it through the IPC method — the
same code, without a synthetic mouse event — and checks, on a live desktop, that
the jump actually lands where it says.

Run it with `python3 tests/click-targets.py [--only plain|tmux|herdr] [--keep]`.
A case whose tool is missing (no compositor, no tmux, no herdr, no pi) is
skipped with the reason, so the suite is safe to run anywhere; `--keep` leaves
the fixtures behind for debugging instead of tearing them down.

Everything the suite creates is named after this process, so a run cannot
collide with a real session, and every fixture is removed at the end: the
records through `muster-report --remove`, the tmux server by killing it, the
herdr session by stopping it.
"""

from __future__ import annotations

import json
import os
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPORT = ROOT / "bin" / "muster-report"
STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
SESSIONS = STATE / "omarchy" / "muster" / "sessions"

PASSED: list[str] = []
FAILED: list[tuple[str, str]] = []
SKIPPED: list[tuple[str, str]] = []


def run(argv, timeout=30, env=None):
    return subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          timeout=timeout, env=env, text=True)


def run_json(argv, timeout=30, env=None):
    result = run(argv, timeout=timeout, env=env)
    if result.returncode != 0:
        return None, result
    try:
        return json.loads(result.stdout), result
    except ValueError:
        return None, result


def poll(predicate, timeout=8.0, interval=0.15):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(interval)
    return None


def check(name, condition, detail=""):
    if condition:
        PASSED.append(name)
        print(f"  ok    {name}")
        return True
    FAILED.append((name, str(detail)))
    print(f"  FAIL  {name}  {detail}")
    return False


def skip(case, reason):
    SKIPPED.append((case, reason))
    print(f"  SKIP  {case}: {reason}")


def ipc(*args, timeout=20):
    return run(["omarchy-shell", "shienze.muster", *args], timeout=timeout)


_focus_calls = []


def focus_now(target):
    """Call the focus IPC method, waiting out its own throttle.

    The plugin throttles an IPC jump to one per second: the method is reachable
    by any same-user process and each jump spawns a shell, so it is limited the
    way a test alert is. The panel's own card click is not throttled. Waiting
    here keeps that limit out of what this suite is actually testing.
    """
    if _focus_calls:
        wait = 1.05 - (time.monotonic() - _focus_calls[-1])
        if wait > 0:
            time.sleep(wait)
    _focus_calls.append(time.monotonic())
    return ipc("focus", target)


def status():
    result = ipc("status")
    if result.returncode != 0:
        return None
    try:
        return json.loads(result.stdout)
    except ValueError:
        return None


def find_session(match, timeout=10.0):
    """The panel index of the session `match(detail)` picks, once it appears."""

    def look():
        payload = status()
        if not payload:
            return None
        for index, detail in enumerate(payload.get("details") or []):
            if match(detail):
                return index, detail
        return None

    return poll(look, timeout=timeout)


def write_record(agent, session, state="working", kind="", message="", extra=(), env=None):
    """Write one record, optionally blocked with a kind and a message.

    A kind only means something on a blocked record: it says whether the card
    waits on an approval, an answer or a sign-in, and it travels from the
    writer through the record into the panel and the alert. Each case below
    writes its own kind so the live suite proves that path in every
    environment, not just the model that the unit checks cover.
    """
    stdin = f"printf '%s' {shlex.quote(message)} | " if message else "printf x | "
    options = ["--state", state]
    if kind:
        options += ["--kind", kind]
    if message:
        options += ["--message-fd", "0"]
    command = " ".join([stdin + shlex.quote(str(REPORT)),
                        "--agent", shlex.quote(agent),
                        "--session", shlex.quote(session)]
                       + [shlex.quote(str(part)) for part in options]
                       + [shlex.quote(str(part)) for part in extra]
                       + [">/dev/null", "2>&1"])
    return run(["bash", "-lc", command], env=env)


def remove_record(agent, session):
    run([str(REPORT), "--agent", agent, "--session", session, "--remove"], timeout=20)


TERMINALS = (
    ("ghostty", lambda title, script: ["ghostty", f"--title={title}", "-e", "bash", "-lc", script]),
    ("foot", lambda title, script: ["foot", "-T", title, "bash", "-lc", script]),
    ("alacritty", lambda title, script: ["alacritty", "-t", title, "-e", "bash", "-lc", script]),
    ("kitty", lambda title, script: ["kitty", "--title", title, "bash", "-lc", script]),
)


def terminal():
    for package, build in TERMINALS:
        if shutil.which(package):
            return build
    return None


def hypr_json(*args):
    result = run(["hyprctl", "-j", *args], timeout=10)
    if result.returncode != 0:
        return None
    try:
        return json.loads(result.stdout)
    except ValueError:
        return None


def active_window():
    window = hypr_json("activewindow") or {}
    return str(window.get("address") or "")


def focus_window(address):
    if not address:
        return False
    result = run(["hyprctl", "dispatch",
                  f'hl.dsp.focus({{ window = "address:{address}" }})'], timeout=10)
    return result.returncode == 0


# --------------------------------------------------------------- plain terminal

def case_plain(keep):
    print("\nplain terminal: hyprctl focuses the agent's window")
    if not shutil.which("hyprctl") or not os.environ.get("WAYLAND_DISPLAY"):
        return skip("plain", "no Hyprland session (hyprctl + WAYLAND_DISPLAY)")
    build = terminal()
    if not build:
        return skip("plain", "no supported terminal (ghostty, foot, alacritty, kitty)")
    if not shutil.which("omarchy-shell"):
        return skip("plain", "omarchy-shell is not on PATH")

    agent, session = "claude", f"clickplain.{os.getpid()}"
    title = f"muster-click-plain-{os.getpid()}"
    others = [str(c.get("address")) for c in (hypr_json("clients") or [])
              if str(c.get("address") or "")]
    script = (f"printf '%s' 'Approve the migration script?' | {shlex.quote(str(REPORT))} "
              f"--agent {shlex.quote(agent)} --session {shlex.quote(session)} "
              f"--state blocked --kind permission --message-fd 0 >/dev/null 2>&1; sleep 600")
    launcher = build(title, script)
    process = subprocess.Popen(launcher, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        window = poll(lambda: next((str(c.get("address")) for c in (hypr_json("clients") or [])
                                    if title in str(c.get("title") or "")), None), timeout=10)
        if not check("plain: the terminal window opened", window is not None):
            return
        found = find_session(lambda d: d.get("agent") == agent
                             and d.get("window") == window)
        if not check("plain: the service lists the session with its window",
                     found is not None, {"window": window, "status": status()}):
            return
        check("plain: the record carries the window and no pane",
              found[1].get("pane") == "" and found[1].get("tmux") == "",
              found[1])
        check("plain: the blocked kind survives the writer and the reader",
              found[1].get("kind") == "permission", found[1])
        # Any other open window will do; the point is that the jump has to move
        # the focus rather than find it already there.
        other = next((a for a in others if a != window), "")
        if not check("plain: another window can be focused first",
                     bool(other) and focus_window(other)
                     and bool(poll(lambda: active_window() == other, 3)),
                     {"windows": others, "active": active_window()}):
            return
        focus_now(window)
        check("plain: focus lands on the session's window",
              bool(poll(lambda: active_window() == window, 3)),
              {"expected": window, "actual": active_window()})
    finally:
        run(["hyprctl", "dispatch", f"closewindow address:{window or ''}"], timeout=10)
        if process.poll() is None:
            process.terminate()
        if not keep:
            remove_record(agent, session)


# ------------------------------------------------------------------------ tmux

def tmux_cmd(socket, *args, timeout=10):
    return run(["tmux", "-L", socket, *args], timeout=timeout)


def case_tmux(keep):
    print("\ntmux: the session is pointed at the pane and the client follows")
    if not shutil.which("tmux"):
        return skip("tmux", "tmux is not installed")
    if not shutil.which("omarchy-shell"):
        return skip("tmux", "omarchy-shell is not on PATH")

    agent, session = "codex", f"clicktmux.{os.getpid()}"
    socket = f"muster-click-{os.getpid()}"
    tmux_cmd(socket, "new-session", "-d", "-s", "click", "-n", "one", "sleep 600")
    socket_path = tmux_cmd(socket, "display-message", "-p", "#{socket_path}").stdout.strip()
    tmux_cmd(socket, "new-window", "-d", "-t", "click", "-n", "two",
             f"printf '%s' 'Report which currency rounding you want' | {shlex.quote(str(REPORT))} "
             f"--agent {shlex.quote(agent)} --session {shlex.quote(session)} "
             f"--state blocked --kind question --message-fd 0 >/dev/null 2>&1; sleep 600")
    try:
        panes = poll(lambda: (tmux_cmd(socket, "list-panes", "-a", "-F",
                                       "#{pane_id}\t#{window_name}\t#{window_index}").stdout or "").strip()
                     and (tmux_cmd(socket, "list-panes", "-a", "-F",
                                   "#{pane_id}\t#{window_name}\t#{window_index}").stdout or ""), timeout=10)
        target_pane = None
        for line in (panes or "").splitlines():
            fields = line.split("\t")
            if len(fields) == 3 and fields[1] == "two":
                target_pane = fields[0]
        if not check("tmux: the second window opened", target_pane is not None, panes):
            return
        found = find_session(lambda d: d.get("agent") == agent
                             and d.get("tmux") == target_pane
                             and d.get("tmuxSocket") == socket_path)
        if not check("tmux: the service lists the session with its pane",
                     found is not None, {"pane": target_pane, "status": status()}):
            return
        detail = found[1]
        check("tmux: the record carries the pane and no herdr pane",
              detail.get("pane") == "", detail)
        check("tmux: the blocked kind survives the writer and the reader",
              detail.get("kind") == "question", detail)
        tmux_cmd(socket, "select-window", "-t", "click:one")
        on_first = tmux_cmd(socket, "display-message", "-p", "-t", "click",
                            "#{window_name}").stdout.strip()
        if not check("tmux: the session starts on the other window",
                     on_first == "one", on_first):
            return
        focus_now(str(target_pane))
        landed = poll(lambda: tmux_cmd(
            socket, "display-message", "-p", "-t", "click", "#{window_name}").stdout.strip() == "two", 3)
        check("tmux: focus moves the session to the pane's window", bool(landed),
              tmux_cmd(socket, "display-message", "-p", "-t", "click", "#{window_name}").stdout)
    finally:
        if not keep:
            tmux_cmd(socket, "kill-server")
            remove_record(agent, session)


# ----------------------------------------------------------------------- herdr

def herdr_cmd(session, *args, timeout=60):
    return run(["herdr", "--session", session, *args], timeout=timeout)


def herdr_json(session, *args, timeout=60):
    payload, result = run_json(["herdr", "--session", session, *args], timeout=timeout)
    return (payload or {}).get("result"), result


def case_herdr(keep):
    print("\nherdr: the daemon-hosted pane is focused by the server")
    if not shutil.which("herdr"):
        return skip("herdr", "herdr is not installed")
    if not shutil.which("pi"):
        return skip("herdr", "pi is not installed (needed for a pane herdr can focus)")
    if not shutil.which("omarchy-shell"):
        return skip("herdr", "omarchy-shell is not on PATH")

    agent, session = "claude", f"clickherdr.{os.getpid()}"
    named = f"muster-click-{os.getpid()}"
    server = subprocess.Popen(["herdr", "--session", named, "server"],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              start_new_session=True)
    try:
        if not check("herdr: the session server starts",
                     bool(poll(lambda: herdr_cmd(named, "pane", "list").returncode == 0, 15))):
            return
        created, _ = herdr_json(named, "workspace", "create", "--label", "muster-click", "--cwd", "/tmp")
        root_pane = ((created or {}).get("root_pane") or {}).get("pane_id")
        if not check("herdr: the workspace has a pane", bool(root_pane), created):
            return
        herdr_cmd(named, "pane", "split", str(root_pane), "--direction", "down", "--cwd", "/tmp")
        panes = poll(lambda: ((herdr_json(named, "pane", "list")[0] or {}).get("panes") or []) or None, 10) or []
        target = next((str(p.get("pane_id")) for p in panes if p.get("pane_id") != root_pane), None)
        if not check("herdr: the split made a second pane", bool(target), panes):
            return
        # `herdr agent focus` addresses an agent, so the target pane has to host
        # one; an idle pi is enough and needs no prompt.
        started, result = herdr_json(named, "agent", "start", "tester", "--kind", "pi",
                                     "--pane", str(target), timeout=120)
        if not check("herdr: pi runs in the target pane", started is not None,
                     result.stdout + result.stderr):
            return
        # A named herdr session listens on its own socket; the record carries it
        # so the click command can point the herdr binary at the right server.
        socket = (Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
                  / "herdr" / "sessions" / named / "herdr.sock")
        if not check("herdr: the session listens on its own socket", socket.exists(), socket):
            return
        write_record(agent, session, state="blocked", kind="auth",
                     message="Sign in to the translation service",
                     extra=("--herdr-pane", str(target), "--herdr-socket", str(socket)))
        # The pane hosts a real pi agent for the focus check, and pi's own
        # bridge writes a record for that same pane and socket: match on the
        # agent too, or this can assert against pi's record instead of the
        # fixture this case just wrote.
        found = find_session(lambda d: d.get("agent") == agent
                             and d.get("pane") == str(target)
                             and d.get("herdrSocket") == str(socket))
        if not check("herdr: the service lists the session with its pane",
                     found is not None, {"pane": target, "status": status()}):
            return
        detail = found[1]
        check("herdr: the record carries the pane and its server socket",
              detail.get("pane") == str(target) and detail.get("herdrSocket") == str(socket),
              detail)
        check("herdr: the blocked kind survives the writer and the reader",
              detail.get("kind") == "auth", detail)
        first = next((p for p in (herdr_json(named, "pane", "list")[0] or {}).get("panes") or []
                      if p.get("focused")), {})
        check("herdr: another pane holds the focus first",
              str(first.get("pane_id")) == str(root_pane), first.get("pane_id"))
        focus_now(str(target))
        landed = poll(lambda: any(p.get("pane_id") == str(target) and p.get("focused")
                                  for p in (herdr_json(named, "pane", "list")[0] or {}).get("panes") or []), 4)
        check("herdr: focus lands on the session's pane", bool(landed),
              (herdr_json(named, "pane", "list")[0] or {}).get("panes"))
    finally:
        if not keep:
            herdr_cmd(named, "server", "stop", timeout=20)
            if server.poll() is None:
                server.terminate()
            herdr_cmd(named, "session", "delete", named, timeout=20)
            remove_record(agent, session)


CASES = {"plain": case_plain, "tmux": case_tmux, "herdr": case_herdr}


def main():
    arguments = sys.argv[1:]
    only = None
    keep = "--keep" in arguments
    if "--only" in arguments:
        index = arguments.index("--only")
        only = arguments[index + 1] if index + 1 < len(arguments) else ""
    cases = [only] if only else list(CASES)
    unknown = [case for case in cases if case not in CASES]
    if unknown:
        print(f"unknown case(s): {', '.join(unknown)}")
        return 2

    print(f"click targets: {ROOT}")
    if not shutil.which("omarchy"):
        print("SKIP: omarchy is not installed; the service IPC is what these tests drive")
        return 0

    for case in cases:
        CASES[case](keep)

    print("\nsummary")
    print(f"  {len(PASSED)} passed, {len(FAILED)} failed, {len(SKIPPED)} skipped")
    for case, reason in SKIPPED:
        print(f"  skipped {case}: {reason}")
    for name, detail in FAILED:
        print(f"  failed {name}: {detail}")
    return 1 if FAILED else 0


if __name__ == "__main__":
    sys.exit(main())
