#!/usr/bin/env python3
"""Adversarial security checks for Muster.

Run from the repository root:

    python3 tests/security.py

The suite follows the agent-security-playbook workflow: static tools for
known shapes, then concrete attacks against the writer, the reader, the state
directory, the multiplexer fields, and the QML text surfaces. It uses only
temporary state homes and never touches the installed plugin's records.

Exit status is 0 only when every check passes.
"""

from __future__ import annotations

import fcntl
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BIN = ROOT / "bin"
REPORT = BIN / "muster-report"
DOCTOR = BIN / "muster-doctor"
SERVICE = ROOT / "Service.qml"
RECORD = ROOT / "Record.qml"
MODEL = ROOT / "Model.js"
WALK = ROOT / "Walk.js"
CHIME = ROOT / "Chime.qml"
BARWIDGET = ROOT / "BarWidget.qml"
PANEL = ROOT / "Panel.qml"

passed = 0
failed = 0


def check(name: str, condition: bool, detail=None) -> None:
    global passed, failed
    if condition:
        passed += 1
    else:
        failed += 1
        print(f"FAIL: {name}", "" if detail is None else json.dumps(detail, default=str))


def eq(name: str, actual, expected, detail=None) -> None:
    extra = {"actual": actual, "expected": expected}
    if detail is not None:
        extra["detail"] = detail
    check(name, actual == expected, extra)


def run(cmd, cwd=ROOT, env=None, timeout=30, input_data=None, **kwargs):
    return subprocess.run(
        cmd, cwd=cwd, env=env, timeout=timeout, input=input_data,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kwargs)


def run_tool(name: str, cmd, label: str, **kwargs):
    """Run a static tool, reporting one that cannot even start as a failure.

    A shim left behind by an uninstalled scanner answers `which` and then fails
    to spawn — a `~/.local/bin` symlink into a removed virtualenv raises
    FileNotFoundError on the bad interpreter. Letting that escape would abort
    the run before any of the checks that follow, so it is reported as the
    tool's own failure and the suite carries on.
    """
    try:
        return run(cmd, **kwargs)
    except OSError as error:
        check(label, False, {"error": f"{name} could not run: {error}"})
        return None


def run_qml_script(script: str, args, env=None, timeout=10):
    """Run a QML Process script the way Quickshell does: bash -c script name ..."""
    return run(["bash", "-c", script, "muster-security"] + [str(a) for a in args],
               env=env, timeout=timeout)


def js_function(text: str, name: str) -> str:
    """Cut `function NAME(...) { ... }` out of JS/QML by matching its braces."""
    start = text.find(f"function {name}(")
    if start < 0:
        raise AssertionError(f"function {name} not found")
    end = text.find("{", start)
    depth = 0
    while end < len(text):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start:end + 1]
        end += 1
    raise AssertionError(f"function {name} is not closed")


def node_vm_prelude(module: str) -> str:
    """Evaluate a QML JS library (minus its `.pragma`) in a node vm."""
    return (
        "const fs = require('fs');\n"
        "const vm = require('vm');\n"
        f"const src = fs.readFileSync('{module}', 'utf8').split('\\n')\n"
        "  .filter((line) => !/^\\s*\\.pragma\\b/.test(line)).join('\\n');\n"
        "const ctx = vm.createContext({});\n"
        "vm.runInContext(src, ctx);\n"
    )


def run_model_js(body: str, label: str):
    """Evaluate `body` against Model.js in a node vm; None if it cannot run."""
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as handle:
        handle.write(node_vm_prelude("Model.js") + body)
        name = handle.name
    try:
        result = run(["node", name], cwd=ROOT, timeout=30)
        if result.returncode != 0:
            check(label, False,
                  {"stderr": result.stderr.decode("utf-8", "replace")})
            return None
        try:
            return json.loads(result.stdout.decode("utf-8"))
        except ValueError as error:
            check(label, False,
                  {"error": str(error),
                   "stdout": result.stdout.decode("utf-8", "replace")})
            return None
    finally:
        os.unlink(name)


WALK_STRINGS = {}


def walk_string(name: str) -> str:
    """One Walk.js export, evaluated in the same node vm Model.js uses."""
    if name not in WALK_STRINGS:
        query = json.dumps(name)
        body = f"console.log(JSON.stringify(vm.runInContext({query}, ctx)));\n"
        with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as handle:
            handle.write(node_vm_prelude("Walk.js") + body)
            path = handle.name
        try:
            result = run(["node", path], cwd=ROOT, timeout=30)
            if result.returncode != 0:
                raise AssertionError(
                    f"Walk.js: {name} could not be evaluated: "
                    + result.stderr.decode("utf-8", "replace"))
            WALK_STRINGS[name] = json.loads(result.stdout.decode("utf-8"))
        finally:
            os.unlink(path)
    return WALK_STRINGS[name]


def qml_array(path: Path, name: str) -> str:
    """Extract a `readonly property string NAME: [ "line", ... ].join("\n")`.

    A bare `Walk.STEP` / `Walk.STEP_SILENT` element is the shared walk: it is
    loaded from Walk.js in the node vm and spliced in as the string the QML
    runtime would receive.
    """
    text = path.read_text(encoding="utf-8")
    marker = f"readonly property string {name}: ["
    start = text.find(marker)
    if start < 0:
        raise AssertionError(f"{path}: {name} not found")
    start = text.find("[", start) + 1
    end = text.find("].join", start)
    if end < 0:
        raise AssertionError(f"{path}: {name} has no join")
    lines = []
    for raw in text[start:end].splitlines():
        line = raw.strip()
        if not line or line.startswith("//"):
            continue
        line = line.rstrip(",")
        if line.startswith("Walk."):
            lines.append(walk_string(line[len("Walk."):]))
            continue
        if not (line.startswith('"') and line.endswith('"')):
            raise AssertionError(f"{path}: unexpected {name} line: {line!r}")
        lines.append(json.loads(line))
    return "\n".join(lines)


def state_home() -> Path:
    return Path(tempfile.mkdtemp(prefix="muster-security-"))


def state_sessions(home: Path) -> Path:
    return home / "omarchy" / "muster" / "sessions"


def symlinked_muster_home():
    """A state home whose `omarchy/muster` component is a symlink.

    Returns (home, target). A writer or reader that followed the component
    would land in `target`, which every caller then asserts stays empty.
    """
    home = state_home()
    (home / "omarchy").mkdir()
    target = home / "target"
    target.mkdir()
    os.symlink(target, home / "omarchy" / "muster")
    return home, target


def stat_mode(path: Path) -> int:
    return stat.S_IMODE(path.stat().st_mode)


def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def report_env(home: Path, extra=None):
    env = os.environ.copy()
    env["XDG_STATE_HOME"] = str(home)
    env["HOME"] = str(home)
    if extra:
        env.update(extra)
    return env


def report(home: Path, args, *, input_data=None, env_extra=None, timeout=15,
           fd_data=None, fd_option=None):
    """Run muster-report with a temp state home and --window none by default."""
    args = list(args)
    if "--window" not in args:
        args += ["--window", "none"]
    env = report_env(home, env_extra)
    kwargs = {}
    pass_fds = ()
    if fd_data is not None:
        read_fd, write_fd = os.pipe()
        try:
            os.write(write_fd, fd_data)
        finally:
            os.close(write_fd)
        args += [fd_option, str(read_fd)]
        pass_fds = (read_fd,)
    try:
        return run([str(REPORT)] + args, env=env, input_data=input_data,
                   timeout=timeout, pass_fds=pass_fds)
    finally:
        if fd_data is not None:
            os.close(read_fd)


def fresh_writer_state():
    home = state_home()
    result = report(home, ["--agent", "pi", "--session", "base", "--state", "working"])
    if result.returncode != 0:
        raise AssertionError(result.stderr.decode("utf-8", "replace"))
    return home


def test_static_tools():
    shellcheck = shutil.which("shellcheck")
    if shellcheck:
        shell_files = []
        for path in BIN.iterdir():
            if not path.is_file():
                continue
            with path.open("rb") as handle:
                first = handle.readline()
            if b"python" not in first and (b"bash" in first or b"/sh" in first):
                shell_files.append(str(path))
        result = run_tool("shellcheck", [shellcheck, "-x", "-S", "style"] + sorted(shell_files),
                          "static: shellcheck clean")
        if result is not None:
            check("static: shellcheck clean", result.returncode == 0,
                  {"stderr": result.stderr.decode("utf-8", "replace")[:2000]})
    else:
        print("SKIP: shellcheck not installed")

    semgrep = shutil.which("semgrep")
    if semgrep:
        result = run_tool("semgrep", [semgrep, "scan", "--config", "p/command-injection",
                                      "--config", "p/secrets", "--config", "p/javascript",
                                      "--config", "p/default", "--quiet", "."],
                          "static: semgrep shell/js clean", timeout=240)
        if result is not None:
            check("static: semgrep shell/js clean", result.returncode == 0,
                  {"stdout": result.stdout.decode("utf-8", "replace")[-4000:],
                   "stderr": result.stderr.decode("utf-8", "replace")[-2000:]})
    else:
        print("SKIP: semgrep not installed")

    gitleaks = shutil.which("gitleaks")
    if gitleaks:
        result = run_tool("gitleaks", [gitleaks, "dir", ".", "--no-banner", "--redact"],
                          "static: gitleaks clean", timeout=120)
        if result is not None:
            check("static: gitleaks clean", result.returncode == 0,
                  {"stdout": result.stdout.decode("utf-8", "replace")[-2000:]})
    else:
        print("SKIP: gitleaks not installed")

    # Qt 5's qmllint cannot parse the Qt 6 imports the shell's QML uses and exits
    # non-zero without a word, so the Qt 6 binary is preferred over whatever
    # PATH answers first (on a stock Omarchy, `/usr/bin/qmllint` is Qt 5).
    qmllint = next((p for p in ("/usr/lib/qt6/bin/qmllint", shutil.which("qmllint") or "")
                    if p and Path(p).exists()), "")
    if qmllint:
        with tempfile.TemporaryDirectory(prefix="muster-security-qml-") as td:
            os.symlink("/usr/share/omarchy/shell", os.path.join(td, "qs"))
            result = run_tool("qmllint", [qmllint, "-I", td, "-I", "/usr/lib/qt6/qml"]
                              + sorted(str(p) for p in ROOT.glob("*.qml")),
                              "static: qmllint has no errors", timeout=120)
            if result is not None:
                output = (result.stdout + result.stderr).decode("utf-8", "replace")
                check("static: qmllint has no errors",
                      result.returncode == 0 and "Error:" not in output,
                      {"output": output[-3000:]})
    else:
        print("SKIP: qmllint not installed")

    if shutil.which("omarchy"):
        result = run(["omarchy", "plugin", "validate", "."], timeout=60)
        check("static: plugin validate", result.returncode == 0,
              {"output": (result.stdout + result.stderr).decode("utf-8", "replace")})

    check("static: no eval in executable scripts",
          not any(re.search(r"\beval\b", p.read_text(errors="replace"))
                  for p in BIN.iterdir() if p.is_file()))

    # Every Text bound to record data must say PlainText explicitly.
    for path in sorted(ROOT.glob("*.qml")):
        text = path.read_text(errors="replace")
        for match in re.finditer(r"(?<![A-Za-z0-9_.])Text\s*\{", text):
            start = match.end() - 1
            depth = 0
            end = start
            while end < len(text):
                if text[end] == "{":
                    depth += 1
                elif text[end] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                end += 1
            block = text[start:end + 1]
            check(f"static: {path.name} Text block is PlainText",
                  "textFormat: Text.PlainText" in block,
                  {"snippet": block[:400]})

    playbook = Path(os.environ.get(
        "MUSTER_SECURITY_PLAYBOOK",
        str(Path.home() / "Projects" / "agent-security-playbook")))
    rule = playbook / "rules" / "semgrep-security.yaml"
    if semgrep and rule.is_file():
        result = run([semgrep, "scan", "--config", str(rule), "--quiet",
                      "--error", "."], timeout=180)
        check("static: playbook custom semgrep clean", result.returncode == 0,
              {"stdout": result.stdout.decode("utf-8", "replace")[-4000:],
               "stderr": result.stderr.decode("utf-8", "replace")[-2000:]})

    if REPORT.exists():
        report_text = REPORT.read_text(errors="replace")
        # The writer's hardening is proved from the outside by the behavioural
        # tests below: prompt-through-fd, argv logging, EXCL staging, the lock
        # timeout and the pid-injection payloads. This is the early warning in
        # front of them, naming the exact source forms those tests rely on, so
        # a refactor that drops one fails here first with the line to look at.
        required = {
            "umask 077": "umask 077",
            "O_EXCL staging": "conv=excl",
            "bounded lock": "flock -w 5 -x 9",
            "jq --rawfile": "--rawfile",
            "pid validation": '[[ $pid =~ ^[0-9]{1,10}$ ]]',
        }
        missing = [name for name, needle in required.items()
                   if needle not in report_text]
        # No `--arg` value may carry text: --rawfile is the only text path and
        # --argjson is numeric, so a bare --arg line is a leak into `ps`.
        leaks = [line for line in report_text.splitlines()
                 if not line.lstrip().startswith("#")
                 and re.search(r"--arg\s", line)
                 and "--argjson" not in line and "--rawfile" not in line]
        check("static: writer hardening source forms intact",
              not missing and not leaks,
              {"missing": missing, "arg leaks": leaks})

    if SERVICE.exists():
        service_text = SERVICE.read_text(errors="replace")
        # herdr's parser takes the target positionally and rejects a `--`
        # separator outright (exit 2, usage on stderr), so the pane id must be
        # passed bare — a `--` there made every herdr jump a silent no-op. The
        # live behaviour is covered by tests/click-targets.py.
        check("static: herdr focus passes the pane without --",
              'herdr agent focus "$2"' in service_text
              and "herdr agent focus -- " not in service_text)
        # A named herdr session listens on its own socket, which reaches the CLI
        # through HERDR_SOCKET_PATH.
        check("static: herdr focus points the CLI at the session's socket",
              'env HERDR_SOCKET_PATH="$5"' in service_text)
        check("static: tmux focus passes the pane after -t",
              'select-window -t "$3"' in service_text)
        check("static: focus data is positional, not interpolated",
              'steps.join("\\n")' in service_text and 'address:$1' in service_text)


def test_model_helpers():
    out = run_model_js(r"""
const M = vm.runInContext('({normalizeRecord, safeAgentLabel, safeHerdrPane, safeSocketPath, safeWindowAddress, safeTmuxPane})', ctx);
const base = {agent: 'pi', state: 'working'};
const id = (raw) => M.normalizeRecord({...base, ...raw}, '/r.json');
const out = {
  herdr_bad: id({herdrPane: '-rf'}).herdrPane,
  herdr_good: id({herdrPane: 'w1:p1'}).herdrPane,
  socket_dot: id({tmuxSocket: '/tmp/./sock'}).tmuxSocket,
  socket_dotdot: id({tmuxSocket: '/tmp/../etc/sock'}).tmuxSocket,
  socket_empty: id({tmuxSocket: '/tmp//sock'}).tmuxSocket,
  socket_good: id({tmuxSocket: '/tmp/tmux-1000/default'}).tmuxSocket,
  window_bad: id({windowAddress: '0x1; touch /tmp/x'}).windowAddress,
  pane_bad: id({tmuxPane: '%1; touch /tmp/x'}).tmuxPane,
  label_bad: M.safeAgentLabel({agent: '../evil', agentLabel: '<b>x</b>'}).id,
};
console.log(JSON.stringify(out));
""", "model: helper check ran")
    if out is None:
        return
    eq("model: leading-dash herdr pane dropped", out["herdr_bad"], "")
    eq("model: valid herdr pane kept", out["herdr_good"], "w1:p1")
    eq("model: . tmux socket segment dropped", out["socket_dot"], "")
    eq("model: .. tmux socket segment dropped", out["socket_dotdot"], "")
    eq("model: empty tmux socket segment dropped", out["socket_empty"], "")
    eq("model: valid tmux socket kept", out["socket_good"],
       "/tmp/tmux-1000/default")
    eq("model: injected window dropped", out["window_bad"], "")
    eq("model: injected tmux pane dropped", out["pane_bad"], "")
    eq("model: malicious agent id sanitized", out["label_bad"], "evil")


def test_model_kind():
    """The blocked kind is a keyword, and only a blocked record may carry one."""
    out = run_model_js(r"""
const M = vm.runInContext('({normalizeRecord, safeKind})', ctx);
const rec = (raw) => M.normalizeRecord({agent: 'pi', ...raw}, '/r.json');
const out = {
  permission: rec({state: 'blocked', kind: 'permission'}).kind,
  question: rec({state: 'blocked', kind: 'question'}).kind,
  auth: rec({state: 'blocked', kind: 'auth'}).kind,
  titlecase: rec({state: 'blocked', kind: 'Permission'}).kind,
  unknown: rec({state: 'blocked', kind: 'root'}).kind,
  empty: rec({state: 'blocked', kind: ''}).kind,
  working: rec({state: 'working', kind: 'permission'}).kind,
  idle: rec({state: 'idle', kind: 'question'}).kind,
  helper: M.safeKind('auth'),
};
console.log(JSON.stringify(out));
""", "model: kind check ran")
    if out is None:
        return
    eq("model: permission kind survives", out["permission"], "permission")
    eq("model: question kind survives", out["question"], "question")
    eq("model: auth kind survives", out["auth"], "auth")
    eq("model: kind is case-sensitive", out["titlecase"], "")
    eq("model: unknown kind dropped", out["unknown"], "")
    eq("model: absent kind stays empty", out["empty"], "")
    eq("model: a kind on a working record is cleared", out["working"], "")
    eq("model: a kind on an idle record is cleared", out["idle"], "")
    eq("model: safeKind accepts an exact member", out["helper"], "auth")


def test_writer_permissions_and_repair():
    home = state_home()
    sessions = state_sessions(home)
    sessions.mkdir(parents=True)
    os.chmod(sessions, 0o755)
    old = sessions / "pi~base.json"
    old.write_text("{}", encoding="utf-8")
    os.chmod(old, 0o644)
    result = report(home, ["--agent", "pi", "--session", "base", "--state", "working"])
    eq("writer: hostile pre-existing state still writes", result.returncode, 0)
    eq("writer: sessions directory repaired to 0700", stat_mode(sessions), 0o700)
    eq("writer: record created 0600", stat_mode(old), 0o600)
    check("writer: repaired record stays readable by owner",
          os.access(old, os.R_OK))
    shutil.rmtree(home, ignore_errors=True)


def test_writer_prompt_not_in_argv():
    home = state_home()
    probe = "probe-value-7f3a"
    wrap = home / "wrap"
    wrap.mkdir()
    log = home / "argv.log"
    tools = ["jq", "dd", "tr", "sed", "stat", "mv", "flock", "chmod",
             "cut", "date", "wc", "awk", "cat", "head", "od", "rm"]
    for tool in tools:
        real = shutil.which(tool)
        if not real:
            continue
        path = wrap / tool
        path.write_text(
            "#!/bin/bash\n"
            "printf '%s\\n' \"$0 $*\" >> \"$MUSTER_ARGV_LOG\"\n"
            f"exec {real} \"$@\"\n", encoding="utf-8")
        os.chmod(path, 0o755)
    result = report(home, ["--agent", "pi", "--session", "base", "--state", "working",
                           "--prompt-fd", "0"],
                    input_data=probe.encode(),
                    env_extra={"PATH": f"{wrap}:{os.environ['PATH']}",
                               "MUSTER_ARGV_LOG": str(log)})
    eq("writer: prompt-through-fd write succeeds", result.returncode, 0)
    record = load_json(state_sessions(home) / "pi~base.json")
    eq("writer: prompt reaches the record", record.get("lastPrompt"), probe)
    logged = log.read_text(errors="replace") if log.exists() else ""
    check("writer: prompt never appears in a child argv", probe not in logged,
          {"log": logged[-2000:]})
    check("writer: jq receives --rawfile, not --arg",
          "--rawfile" in logged and "--arg " not in logged,
          {"log": logged[-2000:]})
    shutil.rmtree(home, ignore_errors=True)


def test_writer_arithmetic_injection():
    home = state_home()
    pwned = home / "pwned"
    payloads = [
        f"i[$(touch {pwned})]",
        f"1; touch {pwned}",
        f"$(touch {pwned})",
    ]
    for payload in payloads:
        result = report(home, ["--agent", "pi", "--session", "base",
                               "--state", "working", "--pid", payload])
        check("writer: arithmetic payload rejected", result.returncode != 0,
              {"payload": payload, "stderr": result.stderr.decode("utf-8", "replace")})
    check("writer: arithmetic payload never executed", not pwned.exists())
    shutil.rmtree(home, ignore_errors=True)


def test_writer_symlinks_and_special_files():
    home = fresh_writer_state()
    sessions = state_sessions(home)
    victim = home / "victim"
    victim.write_text("important\n", encoding="utf-8")
    record_path = sessions / "pi~sym.json"
    os.symlink(victim, record_path)
    result = report(home, ["--agent", "pi", "--session", "sym", "--state", "working"])
    check("writer: symlinked record path is refused", result.returncode != 0,
          {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("writer: symlinked record victim unchanged", victim.read_text(), "important\n")
    check("writer: symlink record is not followed", record_path.is_symlink())

    # A hardlink at the destination is replaced, not written through.
    os.unlink(record_path)
    os.link(victim, record_path)
    result = report(home, ["--agent", "pi", "--session", "sym", "--state", "working"])
    eq("writer: hardlinked record path still writes", result.returncode, 0)
    eq("writer: hardlinked record victim unchanged", victim.read_text(), "important\n")

    # A FIFO at the destination must be refused, not opened or followed.
    fifo = sessions / "pi~fifo.json"
    if hasattr(os, "mkfifo"):
        os.mkfifo(fifo)
        result = report(home, ["--agent", "pi", "--session", "fifo",
                               "--state", "working"], timeout=5)
        check("writer: FIFO record refused without blocking",
              result.returncode != 0, {"stderr": result.stderr.decode("utf-8", "replace")})
        os.unlink(fifo)

    # A symlinked state component must be refused.
    other, target = symlinked_muster_home()
    result = report(other, ["--agent", "pi", "--session", "x", "--state", "working"],
                    timeout=5)
    check("writer: symlinked muster component refused",
          result.returncode != 0, {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("writer: symlinked component writes nowhere",
       list(target.iterdir()), [])
    shutil.rmtree(home, ignore_errors=True)
    shutil.rmtree(other, ignore_errors=True)


def test_writer_oversized_previous():
    home = fresh_writer_state()
    record_path = state_sessions(home) / "pi~base.json"
    record_path.write_bytes(b"{" + b" " * (70 * 1024) + b"}")
    result = report(home, ["--agent", "pi", "--session", "base", "--state", "working"],
                    timeout=10)
    eq("writer: oversized previous record does not wedge the writer",
       result.returncode, 0)
    check("writer: the published record is back under the reader cap",
          record_path.stat().st_size <= 65536)
    check("writer: the published record parses",
          isinstance(load_json(record_path), dict))
    shutil.rmtree(home, ignore_errors=True)


def test_writer_concurrency():
    home = fresh_writer_state()
    procs = [subprocess.Popen([str(REPORT), "--agent", "pi", "--session", "base",
                               "--state", "working", "--completed", "--window", "none"],
                              env=report_env(home),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
             for _ in range(10)]
    for proc in procs:
        proc.wait(timeout=20)
    check("writer: concurrent completions all exit 0",
          all(proc.returncode == 0 for proc in procs),
          [proc.returncode for proc in procs])
    record = load_json(state_sessions(home) / "pi~base.json")
    eq("writer: concurrent increments are not lost", record.get("completedRuns"), 10)
    shutil.rmtree(home, ignore_errors=True)


def test_writer_lock_timeout():
    home = fresh_writer_state()
    sessions = state_sessions(home)
    fd = os.open(sessions, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        started = time.monotonic()
        result = report(home, ["--agent", "pi", "--session", "base",
                               "--state", "working"], timeout=8)
        elapsed = time.monotonic() - started
        check("writer: held lock fails within the timeout",
              result.returncode != 0 and elapsed < 8,
              {"elapsed": elapsed, "stderr": result.stderr.decode("utf-8", "replace")})
    finally:
        fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)
        shutil.rmtree(home, ignore_errors=True)


def test_writer_caps_and_controls():
    home = state_home()
    huge = ("A" * 5000 + "\x1b[31m" + "\u202eB").encode("utf-8")
    result = report(home, ["--agent", "pi", "--session", "base", "--state", "blocked"],
                    fd_data=huge, fd_option="--prompt-fd")
    eq("writer: huge prompt still writes", result.returncode, 0)
    record = load_json(state_sessions(home) / "pi~base.json")
    prompt = record.get("lastPrompt", "")
    check("writer: prompt is capped", len(prompt) <= 240, {"len": len(prompt)})
    check("writer: control and bidi bytes are stripped",
          "\x1b" not in prompt and "\u202e" not in prompt, {"prompt": prompt[:80]})

    base_args = ["--agent", "pi", "--session", "x", "--state", "working"]
    for option, value in (("--agent", "a" * 65),
                          ("--session", "../../escape"),
                          ("--window", "0x1; touch /tmp/x"),
                          ("--tmux-pane", "-rf"),
                          ("--prompt", "text"),
                          ("--message", "text"),
                          ("--name", "text"),
                          ("--cwd", "/tmp")):
        args = base_args.copy()
        if option == "--agent":
            args[1] = value
        elif option == "--session":
            args[3] = value
        else:
            args += [option, value]
        result = report(home, args, timeout=5)
        check(f"writer: {option} malformed/text form rejected",
              result.returncode != 0, {"stderr": result.stderr.decode("utf-8", "replace")})
    shutil.rmtree(home, ignore_errors=True)


def test_writer_kind():
    """`--kind` is a fixed keyword, and it lives only on a blocked record."""
    home = state_home()
    record = state_sessions(home) / "pi~kind.json"
    base = ["--agent", "pi", "--session", "kind"]

    result = report(home, base + ["--state", "blocked", "--kind", "permission"])
    eq("writer: --kind permission with --state blocked exits 0",
       result.returncode, 0,
       {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("writer: blocked kind persists", load_json(record).get("kind"), "permission")

    result = report(home, base + ["--state", "working", "--kind", "permission"])
    eq("writer: a kind on a working report still writes", result.returncode, 0)
    eq("writer: a kind on a working report is cleared",
       load_json(record).get("kind"), "")

    before = record.read_bytes()
    result = report(home, base + ["--state", "blocked", "--kind", "approve"], timeout=5)
    check("writer: invalid --kind rejected", result.returncode != 0,
          {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("writer: rejected --kind leaves the record untouched",
       record.read_bytes(), before)

    result = report(home, base + ["--state", "blocked", "--kind", "permission"])
    eq("writer: a second blocked kind persists", load_json(record).get("kind"),
       "permission")
    result = report(home, base + ["--state", "blocked"])
    eq("writer: a blocked report without --kind clears it",
       load_json(record).get("kind"), "")
    shutil.rmtree(home, ignore_errors=True)


def test_writer_focus_fields():
    home = state_home()
    result = report(home, ["--agent", "pi", "--session", "base", "--state", "working",
                           "--tmux-pane", "%3",
                           "--tmux-socket", "/tmp/../etc/socket"])
    eq("writer: hostile focus fields do not fail the write", result.returncode, 0)
    record = load_json(state_sessions(home) / "pi~base.json")
    eq("writer: traversal tmux socket dropped", record.get("tmuxSocket"), "")
    eq("writer: valid tmux pane kept", record.get("tmuxPane"), "%3")

    result = report(home, ["--agent", "pi", "--session", "badpane", "--state", "working",
                           "--herdr-pane", "-rf"])
    check("writer: leading-dash herdr pane rejected", result.returncode != 0)

    result = report(home, ["--agent", "pi", "--session", "base2", "--state", "working",
                           "--tmux-socket", "/tmp/tmux-1000/default",
                           "--herdr-pane", "w1:p1"])
    eq("writer: valid focus fields accepted", result.returncode, 0)
    record = load_json(state_sessions(home) / "pi~base2.json")
    eq("writer: valid tmux socket kept", record.get("tmuxSocket"), "/tmp/tmux-1000/default")
    eq("writer: valid herdr pane kept", record.get("herdrPane"), "w1:p1")
    shutil.rmtree(home, ignore_errors=True)


def test_read_script():
    home = state_home()
    sessions = state_sessions(home)
    sessions.mkdir(parents=True)
    os.chmod(sessions, 0o700)
    script = qml_array(RECORD, "readScript")
    valid = sessions / "pi~ok.json"
    valid.write_text('{"agent":"pi","state":"working","lastPrompt":"ok"}', encoding="utf-8")
    os.chmod(valid, 0o600)
    result = run_qml_script(script, [valid, 65536, home])
    eq("reader: valid record is read", result.returncode, 0)
    outside = run_qml_script(script, ["/etc/passwd", 65536, home])
    eq("reader: a path outside the state home is refused", outside.stdout, b"")
    eq("reader: valid record content survives", result.stdout,
       valid.read_bytes())

    victim = home / "victim"
    victim.write_text("important\n", encoding="utf-8")
    link = sessions / "pi~link.json"
    os.symlink(victim, link)
    result = run_qml_script(script, [link, 65536, home])
    eq("reader: symlink record refused", result.stdout, b"")

    fifo = sessions / "pi~fifo.json"
    if hasattr(os, "mkfifo"):
        os.mkfifo(fifo)
        started = time.monotonic()
        result = run_qml_script(script, [fifo, 65536, home], timeout=3)
        elapsed = time.monotonic() - started
        eq("reader: FIFO record refused", result.stdout, b"")
        check("reader: FIFO does not block", elapsed < 3, {"elapsed": elapsed})
        os.unlink(fifo)

    big = sessions / "pi~big.json"
    big.write_bytes(b"{" + b" " * 70000 + b"}")
    result = run_qml_script(script, [big, 65536, home])
    eq("reader: oversized record refused", result.stdout, b"")

    # A symlinked component is refused even though the final name is regular.
    other, target = symlinked_muster_home()
    result = run_qml_script(script, [other / "omarchy" / "muster" / "sessions" / "x.json",
                                     65536, other])
    eq("reader: symlinked component refused", result.stdout, b"")
    shutil.rmtree(home, ignore_errors=True)
    shutil.rmtree(other, ignore_errors=True)


def test_mkdir_script():
    home = state_home()
    script = qml_array(SERVICE, "mkdirScript")
    result = run_qml_script(script, [home], timeout=30)
    eq("mkdir: normal setup succeeds", result.returncode, 0,
       {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("mkdir: sessions mode is 0700", stat_mode(state_sessions(home)), 0o700)
    eq("mkdir: marks mode is 0755",
       stat_mode(home / "omarchy" / "muster" / "marks"), 0o755)

    # Repair a directory left world-readable by an older version.
    os.chmod(state_sessions(home), 0o755)
    result = run_qml_script(script, [home], timeout=30)
    eq("mkdir: world-readable sessions repaired", result.returncode, 0)
    eq("mkdir: sessions repaired to 0700", stat_mode(state_sessions(home)), 0o700)

    other, target = symlinked_muster_home()
    result = run_qml_script(script, [other], timeout=30)
    check("mkdir: symlinked component refused", result.returncode != 0,
          {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("mkdir: symlinked component writes nowhere", list(target.iterdir()), [])
    shutil.rmtree(home, ignore_errors=True)
    shutil.rmtree(other, ignore_errors=True)


def test_list_script():
    home = state_home()
    sessions = state_sessions(home)
    sessions.mkdir(parents=True)
    os.chmod(sessions, 0o700)
    script = qml_array(SERVICE, "listScript")
    valid = sessions / "pi~ok.json"
    valid.write_text("{}", encoding="utf-8")
    os.chmod(valid, 0o600)
    if hasattr(os, "mkfifo"):
        os.mkfifo(sessions / "pi~fifo.json")
    os.symlink(valid, sessions / "pi~link.json")
    sessions.joinpath("bad\nname.json").write_text("{}", encoding="utf-8")
    result = run_qml_script(script, [home], timeout=6)
    eq("list: normal listing succeeds", result.returncode, 0)
    output = result.stdout.decode("utf-8", "replace")
    check("list: valid record listed", "pi~ok.json" in output, {"output": output[:1000]})
    check("list: symlink, FIFO and newline names are not listed",
          "pi~link.json" not in output and "pi~fifo.json" not in output
          and "bad" not in output, {"output": output[:1000]})

    # A flood is capped and still bounded by the caller's timeout.
    for index in range(10000):
        (sessions / f"pi~{index:05d}.json").write_text("{}", encoding="utf-8")
    started = time.monotonic()
    result = run_qml_script(script, [home], timeout=6)
    elapsed = time.monotonic() - started
    lines = [line for line in result.stdout.decode("utf-8", "replace").splitlines()
             if line and not line.startswith("#dir ")]
    check("list: a 10000-file flood stays under the timeout", elapsed < 6,
          {"elapsed": elapsed})
    check("list: the listing is capped at 256", len(lines) <= 256,
          {"lines": len(lines)})

    other, _ = symlinked_muster_home()
    result = run_qml_script(script, [other], timeout=6)
    check("list: symlinked component refused", result.returncode != 0)
    shutil.rmtree(home, ignore_errors=True)
    shutil.rmtree(other, ignore_errors=True)


def test_mark_script():
    home = state_home()
    script = qml_array(SERVICE, "markScript")
    (home / "omarchy" / "muster").mkdir(parents=True)
    marks = home / "omarchy" / "muster" / "marks"
    marks.mkdir()
    victim = home / "victim"
    victim.write_text("important\n", encoding="utf-8")
    os.symlink(victim, marks / "pi.svg")
    result = run_qml_script(script, [marks, "#ffffff", "#ff8800", "#ff0000", home],
                            timeout=30)
    eq("marks: normal write succeeds", result.returncode, 0,
       {"stderr": result.stderr.decode("utf-8", "replace")})
    eq("marks: symlinked mark victim unchanged", victim.read_text(), "important\n")
    check("marks: symlink replaced by a regular SVG",
          (marks / "pi.svg").is_file() and not (marks / "pi.svg").is_symlink())
    for agent in ("kimi", "agy", "ori", "pi", "amp", "dsh", "qwen",
                  "kiro-cli", "commandcode", "copilot"):
        check(f"marks: {agent} mark generated", (marks / f"{agent}.svg").is_file())
    eq("marks: marks directory stays 0755", stat_mode(marks), 0o755)
    shutil.rmtree(home, ignore_errors=True)


def test_agent_tables():
    """Model.js's AGENTS table and Service.qml's markScript must agree.

    Model.js names an agent, carries its label and picks its mark; markScript is
    what actually draws that mark, for the chip and for the toast's icon. Adding
    an agent to one table and forgetting the other leaves a session whose card
    says one thing and whose icon is missing or wrong, and no runtime path
    complains: the mark is simply absent from the generated SVGs. So the two
    tables are held to each other here, along with the alias table that folds an
    integration's spelling onto a canonical id.
    """
    model = run_model_js(r"""
const M = vm.runInContext('({AGENTS, ALIASES})', ctx);
console.log(JSON.stringify({
  agents: Object.keys(M.AGENTS).map((key) => ({
    id: key,
    label: M.AGENTS[key].label,
    icon: M.AGENTS[key].icon,
    font: M.AGENTS[key].font || '',
  })),
  aliases: M.ALIASES,
}));
""", "agents: table check ran")
    if model is None:
        return

    marks = []
    for line in qml_array(SERVICE, "markScript").splitlines():
        parts = line.split()
        if parts and parts[0] == "mark":
            if len(parts) != 5:
                check("marks: every mark line is id font codepoint size", False,
                      {"line": line})
                continue
            marks.append({"id": parts[1], "font": parts[2], "code": parts[3]})

    check("agents: the mark table is not empty", len(marks) > 0)
    # An entry with icon 0 is label-only: it names an agent the font has no glyph
    # for (local), so the chip and the toast draw its label and markScript has
    # nothing to write. Every other entry needs a mark line, and a mark line
    # names an agent that needs a mark — comparing the two filtered lists still
    # fails on a missing mark, an extra one, a codepoint or font mismatch, or a
    # reordering on either side.
    marked = [a for a in model["agents"] if a["icon"] > 0]
    eq("agents: both tables name the same agents, in the same order",
       [m["id"] for m in marks], [a["id"] for a in marked])
    eq("agents: both tables draw the same codepoints",
       [m["code"] for m in marks],
       [f"{a['icon']:X}" for a in marked])
    # "omarchy" is the shell's brand font; anything else renders in the bar's
    # Nerd Font through the monospace alias, which is what markScript writes.
    eq("agents: both tables pick the same font",
       [m["font"] for m in marks],
       ["omarchy" if a["font"] == "omarchy" else "monospace"
        for a in marked])

    ids = [a["id"] for a in model["agents"]]
    for agent in model["agents"]:
        check(f"agents: {agent['id']} has a label",
              isinstance(agent["label"], str) and agent["label"].strip() != "")

    aliases = model["aliases"]
    for alias, target in aliases.items():
        if target not in ids:
            check(f"aliases: {alias} folds onto a known agent", False,
                  {"target": target})
        if alias in ids:
            check(f"aliases: {alias} does not shadow a canonical id", False)
        if target in aliases:
            # A chained alias resolves once and then shows the intermediate id,
            # so the fold has to point straight at the canonical agent.
            check(f"aliases: {alias} folds in one step", False, {"target": target})


def test_shared_walk():
    """The state-directory walk is defined once, in Walk.js.

    markScript, mkdirScript and listScript all walk the same path with the same
    checks; a copy that drifts in one of them is a path check that silently
    stops covering that script. Service.qml may not hold a step() of its own and
    must splice the shared one: loud for the writers, quiet for the listing.
    """
    service = SERVICE.read_text(encoding="utf-8")
    walk = WALK.read_text(encoding="utf-8")
    check("walk: Walk.js is a library with both variants",
          ".pragma library" in walk and "var STEP =" in walk
          and "var STEP_SILENT =" in walk)
    eq("walk: Service.qml defines no step() of its own",
       service.count("step() {"), 0)

    def block(name):
        marker = f"readonly property string {name}: ["
        start = service.find(marker)
        end = service.find("].join", start)
        return service[start:end] if start >= 0 and end >= 0 else ""

    for name in ("markScript", "mkdirScript"):
        check(f"walk: {name} splices the loud Walk.STEP",
              "Walk.STEP," in block(name), {"script": name})
    check("walk: listScript splices the quiet Walk.STEP_SILENT",
          "Walk.STEP_SILENT," in block("listScript"))
    eq("walk: Walk.js defines the loud and quiet walks",
       walk.count('"step() {"'), 2)


def placeholders(value: str):
    """The %1, %2, ... slots a catalogue value carries, whatever their order."""
    return sorted(set(re.findall(r"%\d+", value)))


def test_i18n():
    """The shipped catalogues and the keys the QML actually looks up.

    A missing translation falls back to English at runtime, so a broken
    catalogue is silent: a key whose placeholders changed drops a number out of
    a card, an empty value erases a label, and a key the QML asks for that is in
    no catalogue renders the key itself. All three are cheap to catch here.
    """
    catalogues = {}
    for code in ("en", "zh-CN"):
        path = ROOT / "i18n" / f"{code}.json"
        check(f"i18n: i18n/{code}.json exists", path.is_file(), {"path": str(path)})
        if not path.is_file():
            return
        try:
            catalogues[code] = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            check(f"i18n: i18n/{code}.json parses", False, {"error": str(error)})
            return

    english = catalogues["en"]
    for code, catalogue in catalogues.items():
        check(f"i18n: {code} is a flat map of strings",
              isinstance(catalogue, dict)
              and all(isinstance(value, str) for value in catalogue.values()),
              {"types": sorted({type(value).__name__ for value in catalogue.values()})})
        check(f"i18n: {code} has no empty value",
              all(value.strip() != "" for value in catalogue.values()),
              {"empty": [key for key, value in catalogue.items()
                          if not isinstance(value, str) or value.strip() == ""]})

    eq("i18n: both catalogues carry the same keys",
       sorted(catalogues["zh-CN"]), sorted(english))

    # The subject reaches omarchy-notification-send's headline slot; a catalogue
    # line that starts with a dash would be parsed as an option instead of a
    # description (Service.qml also guards this at send time).
    for code, catalogue in catalogues.items():
        subject = catalogue.get("alert.subjectAgent")
        check(f"i18n: {code} alert.subjectAgent is not a dash-leading option",
              isinstance(subject, str) and subject != ""
              and not subject.startswith("-"), {"value": subject})

    for key in sorted(english):
        translated = catalogues["zh-CN"].get(key)
        if not isinstance(translated, str):
            continue
        eq(f"i18n: {key} keeps its placeholders",
           placeholders(translated), placeholders(english[key]))

    # `strings.t("kind." + kind, "")` builds its key at runtime, so no literal
    # check below can see these. Pin all six entries in both catalogues.
    for key in ("kind.permission", "kind.question", "kind.auth",
                "alert.needsPermission", "alert.hasQuestion", "alert.needsSignIn"):
        for code, catalogue in catalogues.items():
            check(f"i18n: {code} has {key}", key in catalogue,
                  {"keys": sorted(catalogue)})

    # A literal lookup only: a key built from a prefix ("state." + state) is
    # checked through its parts above, not guessed at here.
    literal = re.compile(r'strings\.t\(\s*"([^"]+)"\s*[,)]')
    used = {}
    for path in (ROOT / "BarWidget.qml", ROOT / "Panel.qml", ROOT / "Service.qml"):
        for key in literal.findall(path.read_text(encoding="utf-8")):
            used.setdefault(key, set()).add(path.name)
    check("i18n: the QML reads at least one catalogue key", len(used) > 0)
    for key in sorted(used):
        check(f"i18n: {key} is in en.json", key in english, {"used in": sorted(used[key])})


# The shared multiplexer-socket rule as one table: (case, accepted). The rule
# is syntactic, so a path whose final name happens to be a directory is still a
# valid string; the caller below points that case at a real directory. The
# three implementations cannot call one another, so this table is the only
# place that holds them to the same answer.
SOCKET_CASES = [
    ("/", False),
    ("//a/b", False),
    ("/tmp/../x", False),
    ("/tmp/./s", False),
    ("/tmp/a b", False),
    ("/tmp/$(id)", False),
    ("/tmp/sock", True),          # a directory at that path is still a shape
    ("/home/me/.config/herdr/sessions/work/herdr.sock", True),
    ("/" + "a" * 256, False),     # 257 bytes: one over the cap
]


def socket_table():
    """SOCKET_CASES with the `/tmp/sock` case backed by a real directory."""
    work = Path(tempfile.mkdtemp(prefix="muster-security-sock-"))
    (work / "sock").mkdir()
    cases = [((str(work / "sock") if value == "/tmp/sock" else value), accept)
             for value, accept in SOCKET_CASES]
    return cases, work


def test_socket_validator_table():
    """One table, three implementations, one answer each.

    Model.js runs inside the QML engine, bin/muster-report in bash and
    pi/muster.ts in Bun/Node, so none can call another and all three carry a
    copy of the rule. A one-sided change would let a writer publish a socket a
    reader drops (or the reverse), which shows up only as a click that goes to
    the wrong server. This table is the guard.
    """
    cases, work = socket_table()
    try:
        values = [value for value, _ in cases]
        expected = [value if accept else "" for value, accept in cases]

        # (a) Model.js's safeSocketPath, through the node harness.
        model = run_model_js(
            "const M = vm.runInContext('({safeSocketPath})', ctx);\n"
            f"const cases = {json.dumps(values)};\n"
            "console.log(JSON.stringify(cases.map((value) => M.safeSocketPath(value))));\n",
            "socket: Model.safeSocketPath harness ran")
        if model is not None:
            eq("socket: Model.safeSocketPath agrees with the table", model, expected)

        # (b) the bash writer, which publishes the value it accepted and an
        # empty string for one it dropped. Every case gets its own session so
        # one case cannot inherit the previous one's value.
        home = state_home()
        published = []
        try:
            for index, (value, _) in enumerate(cases):
                session = f"sock{index}"
                result = report(home, ["--agent", "pi", "--session", session,
                                       "--state", "working", "--herdr-socket", value])
                if result.returncode != 0:
                    check(f"socket: writer accepts case {index}", False,
                          {"value": value,
                           "stderr": result.stderr.decode("utf-8", "replace")})
                    published.append(None)
                    continue
                record = load_json(state_sessions(home) / f"pi~{session}.json")
                published.append(record.get("herdrSocket"))
        finally:
            shutil.rmtree(home, ignore_errors=True)
        eq("socket: muster-report publishes only the accepted shapes",
           published, expected)

        # (c) pi/muster.ts, cut out of the file as text and run in node -e. The
        # two functions only read process.env, so no imports are needed.
        ts = (ROOT / "pi" / "muster.ts").read_text(encoding="utf-8")
        functions = js_function(ts, "socketPath") + "\n" + js_function(ts, "herdrPane")
        pane_cases = ["w1:p1", "-rf", ".hidden", "a" * 65, ""]
        expected_panes = ["w1:p1", "", "", "", ""]
        script = functions + r"""
const cases = JSON.parse(process.argv[1]);
const panes = JSON.parse(process.argv[2]);
process.env.HERDR_ENV = "1";
const sockets = cases.map((value) => socketPath(value));
const paneResults = panes.map((value) => {
  process.env.HERDR_PANE_ID = value;
  return herdrPane();
});
console.log(JSON.stringify({ sockets, panes: paneResults }));
"""
        result = run(["node", "-e", script, json.dumps(values),
                      json.dumps(pane_cases)], cwd=ROOT, timeout=30)
        if result.returncode != 0:
            check("socket: muster.ts socketPath/herdrPane harness ran", False,
                  {"stderr": result.stderr.decode("utf-8", "replace")})
        else:
            ts_out = json.loads(result.stdout.decode("utf-8"))
            eq("socket: pi/muster.ts socketPath agrees with the table",
               ts_out["sockets"], expected)
            eq("socket: pi/muster.ts herdrPane requires a leading alphanumeric",
               ts_out["panes"], expected_panes)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def test_report_inherited_field_revalidation():
    """A hand-written predecessor cannot put a bad shape back in a record.

    The writer's `sock` jq rule re-validates every inherited socket, not just
    the ones passed on this run's command line: a predecessor is same-user
    text, and republishing it unchecked is the same hole as accepting it.
    """
    home = state_home()
    sessions = state_sessions(home)
    sessions.mkdir(parents=True)
    os.chmod(sessions, 0o700)
    record = sessions / "pi~base.json"
    record.write_text(json.dumps({
        "schemaVersion": 1,
        "agent": "pi",
        "sessionId": "base",
        "state": "working",
        "herdrSocket": "/tmp/../x",
        "tmuxSocket": "/tmp/a b",
        "updatedAt": 1,
        "seq": 1,
    }), encoding="utf-8")
    os.chmod(record, 0o600)
    result = report(home, ["--agent", "pi", "--session", "base",
                           "--state", "working"])
    eq("writer: a hostile predecessor does not fail the write", result.returncode, 0)
    published = load_json(record)
    eq("writer: inherited traversal herdr socket dropped",
       published.get("herdrSocket"), "")
    eq("writer: inherited malformed tmux socket dropped",
       published.get("tmuxSocket"), "")
    shutil.rmtree(home, ignore_errors=True)


def test_report_herdr_socket_shape():
    home = state_home()
    result = report(home, ["--agent", "pi", "--session", "shape",
                           "--state", "working",
                           "--herdr-socket", "/tmp/../etc/sock"])
    eq("writer: traversal herdr socket does not fail the write", result.returncode, 0)
    record = load_json(state_sessions(home) / "pi~shape.json")
    eq("writer: traversal herdr socket dropped", record.get("herdrSocket"), "")
    # The tmux twin is covered by test_writer_focus_fields.
    shutil.rmtree(home, ignore_errors=True)


def test_report_json():
    home = state_home()
    result = report(home, ["--agent", "pi", "--session", "jsoncase",
                           "--state", "blocked", "--json"])
    eq("report: --json exits 0", result.returncode, 0,
       {"stderr": result.stderr.decode("utf-8", "replace")})
    try:
        record = json.loads(result.stdout.decode("utf-8"))
    except ValueError as error:
        check("report: --json prints the record it wrote", False,
              {"error": str(error),
               "stdout": result.stdout.decode("utf-8", "replace")})
        shutil.rmtree(home, ignore_errors=True)
        return
    eq("report: --json prints the agent", record.get("agent"), "pi")
    eq("report: --json prints the session", record.get("sessionId"), "jsoncase")
    eq("report: --json prints the state", record.get("state"), "blocked")
    eq("report: --json matches the published file", record,
       load_json(state_sessions(home) / "pi~jsoncase.json"))
    shutil.rmtree(home, ignore_errors=True)


def test_chime_and_dnd():
    """Chime.qml reads the shell's quiet flag the way the record reader reads.

    The old FileView was mounted at startup and watched the path, so a FIFO or
    a symlink to /dev/zero planted there by any same-user process blocked the
    long-lived shell. The checks below pin the replacement: a bounded read at
    alert time, gated behind the three-probe batch, and a path built from HOME
    exactly as the shell engine builds it.
    """
    check("chime: Chime.qml exists", CHIME.is_file(), {"path": str(CHIME)})
    if not CHIME.is_file():
        return
    chime = CHIME.read_text(encoding="utf-8")
    service = SERVICE.read_text(encoding="utf-8")

    script = qml_array(CHIME, "quietScript")
    # Probe the code, not the explanatory comments above each check.
    code = "\n".join(line for line in script.splitlines()
                     if not line.lstrip().startswith("#"))
    for probe, label in (("-f", "regular-file test"),
                         ("! -L", "symlink refusal"),
                         ("-O", "owner check"),
                         ("stat -c %s", "size probe"),
                         ("4096", "size cap"),
                         ("nonblock", "nonblocking read")):
        check(f"chime: quiet read script keeps the {label}", probe in code,
              {"script": script})
    check("chime: quiet read script reads without following or blocking",
          "iflag=nofollow,nonblock" in code, {"script": script})

    # The sound waits for the whole batch — the DnD read plus the two
    # compositor queries — so a shortcut in request() or a fourth probe would
    # break the ordering this pins.
    check("chime: the batch is three probes", "root._chimeProbes = 3" in chime)
    request = js_function(chime, "request")
    check("chime: request() never plays the sound directly",
          "playSound" not in request, {"request": request})
    eq("chime: the sound has exactly the two settled call sites",
       chime.count("root.playSound()"), 2)
    eq("chime: both sound calls are gated by the settled decision",
       chime.count("if (root.chimeAllowed) root.playSound()"), 2)
    check("chime: a late probe cannot play a second sound",
          "if (root._chimeProbes <= 0) return" in chime)

    # The shell hardcodes HOME for the engine's state directory, so the path
    # must not follow XDG_STATE_HOME or the two files differ.
    quiet_lines = [line.strip() for line in service.splitlines()
                   if "quiet.json" in line and not line.lstrip().startswith("//")]
    check("chime: Service.qml builds the path from root.home",
          len(quiet_lines) == 1 and "root.home" in quiet_lines[0]
          and "XDG_STATE_HOME" not in quiet_lines[0], {"lines": quiet_lines})
    # Comments in Chime.qml explain why the flag is not watched; only real
    # code counts here.
    def code_only(text):
        return "\n".join(re.sub(r"//.*$", "", line) for line in text.splitlines())

    check("chime: neither file watches the flag with a FileView",
          "FileView" not in code_only(chime)
          and "FileView" not in code_only(service))

    parse = js_function(chime, "parseDnd")
    check("chime: parseDnd accepts only dnd === true",
          "parsed.dnd === true" in parse, {"parseDnd": parse})


def test_notification_send_invariants():
    """The send path's safety properties, read out of the QML.

    The live behaviour needs a notification engine, but the shapes that keep a
    hung sender from wedging the queue and keep a record field from reaching
    the argv are textual and cheap to pin here.
    """
    service = SERVICE.read_text(encoding="utf-8")
    send = js_function(service, "notificationCommand")

    check("send: an 8 s watchdog wraps the sender",
          re.search(r"Timer\s*\{\s*id: notifyWatchdog", service) is not None
          and "interval: 8000" in service
          and "notifyWatchdog.restart()" in service)
    check("send: the queue keeps at most its newest 16 items",
          "while (root._sendQueue.length > 16) root._sendQueue.shift()" in service)
    check("send: the in-flight send is one object, not scattered fields",
          "root._send = {" in service
          and "session: item.session," in service
          and "isTest: item.isTest," in service
          and "retried: item.retried === true," in service
          and "root._send.printedId" in service
          and "root._send.replaceId" in service)
    check("send: a failed replace forgets the id and retries once",
          "!root._send.retried" in service
          and "root._send.retried = false" in service
          and "delete root._notificationIds[root._send.key]" in service
          and "root._testNotificationId = 0" in service
          and "retried: true" in service
          and "session: root._send.session, isTest: root._send.isTest, retried: true"
              in service)

    p_at = send.find('"-p"')
    headline_at = send.find("args.concat([subject, body])")
    check("send: -p comes before the headline", -1 < p_at < headline_at,
          {"-p": p_at, "headline": headline_at})
    concats = [line.strip() for line in send.splitlines()
               if "args = args.concat" in line]
    check("send: --exec is the last argument group",
          bool(concats) and "--exec" in concats[-1], {"concats": concats})
    check("send: the subject gets the same dash guard as the body",
          'if (subject.charAt(0) === "-") subject = " " + subject' in send
          and 'if (body.charAt(0) === "-") body = " " + body' in send)

    focus_command = js_function(service, "focusCommand")
    check("send: the herdr socket is validated once, into `sock`",
          'var sock = Model.safeSocketPath(String(herdrSocket || ""))'
          in focus_command)
    start = focus_command.find("return [")
    end = focus_command.find("]", start)
    argv = focus_command[start:end + 1] if start >= 0 else ""
    check("send: the argv references the validated sock, not the raw field",
          "sock" in argv and "herdrSocket" not in argv, {"argv": argv})


def test_kind_surfaces():
    """The kind reaches the panel line and the notification body, textually.

    Both are built from the record at runtime, so the shapes are pinned here:
    the panel prefixes the kind through the catalogue, and the non-content
    notification body maps each kind to its own alert key.
    """
    panel = PANEL.read_text(encoding="utf-8")
    check("kind: the blocked panel line prefixes strings.t(\"kind.\" + kind)",
          re.search(r'strings\.t\(\s*"kind\."\s*\+\s*card\.session\.kind\s*,\s*""\s*\)',
                    panel) is not None)

    send = js_function(SERVICE.read_text(encoding="utf-8"), "notificationCommand")
    for key in ("alert.needsPermission", "alert.hasQuestion", "alert.needsSignIn"):
        check(f"kind: notificationCommand maps to {key}",
              f'strings.t("{key}")' in send, {"notificationCommand": send})


def test_tooltip_lines():
    """The chip's tooltip says each fact once, and nothing more.

    A session without a name carries its folder as its title, so a tooltip that
    prints both repeats the word ("Pi · shienze · working · shienze"). The line
    shape lives in Model so this can run the real function instead of grepping
    the QML for it.
    """
    widget = (ROOT / "BarWidget.qml").read_text(encoding="utf-8")
    check("tooltip: the widget asks Model for the lines",
          "Model.tooltipLines(sessions, function(session)" in widget)

    result = run_model_js("""
const M = vm.runInContext('({tooltipLines})', ctx);
const session = (extra) => Object.assign({
  agent: "pi", agentLabel: "Pi", title: "shienze", project: "shienze",
  cwd: "/home/shienze", state: "working", pid: 1111,
}, extra);
const word = (s) => s.state;
console.log(JSON.stringify({
  plain: M.tooltipLines([session({})], word, 8),
  named: M.tooltipLines([session({ title: "review the diff" })], word, 8),
  twins: M.tooltipLines([session({ pid: 1 }), session({ pid: 2 })], word, 8),
  mixed: M.tooltipLines([
    session({ agentLabel: "Pi" }),
    session({ agent: "claude", agentLabel: "Claude", title: "ledger", project: "ledger", state: "idle" }),
  ], word, 8),
  capped: M.tooltipLines([session({ pid: 1 }), session({ pid: 2 }), session({ pid: 3 })], word, 2),
  empty: M.tooltipLines([], word, 8),
}));
""", "tooltip: Model.tooltipLines runs")
    if result is None:
        return
    eq("tooltip: the folder is not repeated as the title",
       result["plain"], ["Pi · working · shienze"])
    eq("tooltip: a real session name is shown next to the folder",
       result["named"], ["Pi · review the diff · working · shienze"])
    eq("tooltip: two sessions in one folder read the same, with no pid",
       result["twins"], ["Pi · working · shienze", "Pi · working · shienze"])
    eq("tooltip: a different agent and folder stay distinct",
       result["mixed"], ["Pi · working · shienze", "Claude · idle · ledger"])
    eq("tooltip: the limit caps the lines and marks the rest",
       result["capped"], ["Pi · working · shienze", "Pi · working · shienze", "…"])
    eq("tooltip: no sessions is no lines", result["empty"], [])


def test_pi_kind_mapping():
    """The bridge maps pi's prompt kinds to the protocol's, and only those.

    Pi's own vocabulary ("confirm", "select", "input", "editor", "custom") is
    not the Program Status Protocol's ("permission", "question", "auth"), and
    the bridge is the one writer a unit test cannot run end to end here. Pin
    the mapping textually: a silent swap would put the wrong kind on every
    blocked pi card.
    """
    bridge = (ROOT / "pi" / "muster.ts").read_text(encoding="utf-8")
    start = bridge.find("function promptKind(")
    check("pi: the bridge maps its prompt kinds", start >= 0)
    if start < 0:
        return
    body = bridge[start:bridge.find("\n}", start)]
    check("pi: confirm means permission",
          'case "confirm":' in body and 'return "permission";' in body, body)
    for kind in ("select", "input", "editor"):
        check(f"pi: {kind} falls through to question", f'case "{kind}":' in body, body)
    check("pi: question is the fall-through mapping", 'return "question";' in body, body)
    check("pi: an unknown prompt kind stays empty",
          "default:" in body and 'return "";' in body, body)


def test_control_strip_parity():
    """The doctor and the writer must strip the same control ranges.

    Both print text another integration wrote, so both carry the same sed
    program. A range added to one and not the other leaves that writer
    emitting a sequence the other removes — a terminal executes it. There is
    no shared include to import, so the literal programs are compared.
    """
    def program(path: Path):
        return [line.strip() for line in path.read_text(errors="replace").splitlines()
                if line.strip().startswith("-e 's/")]

    doctor = program(DOCTOR)
    report_program = program(REPORT)
    check("control: both writers carry a strip program", bool(doctor),
          {"doctor": doctor})
    eq("control: doctor and report strip the same byte ranges",
       doctor, report_program, {"doctor": doctor, "report": report_program})


def test_focus_ipc():
    """The focus IPC method may only jump to a session it resolved itself.

    Its argument is caller-controlled, and the focus command is argv that goes
    straight to `bash -c`. So the method must resolve that string to a record
    and hand the record to the service; the caller's text is never part of the
    command. The live path is tests/click-targets.py's happy path; this pins
    the two shapes that make it safe.
    """
    text = BARWIDGET.read_text(encoding="utf-8")
    body = js_function(text, "focus")
    calls = re.findall(r"focusSession\(([^)]*)\)", body)
    eq("ipc: focus() passes only the resolved session record",
       calls, ["root.sessions[index]"])
    check("ipc: focus is rate-limited before it resolves anything",
          "property int focusMinIntervalMs: 1000" in text
          and "now - root._lastFocusAt < root.focusMinIntervalMs" in body
          and "Date.now()" in body,
          {"focus": body[:400]})


def test_omarchy_integration():
    """The shell's own renderer, when this machine can run it.

    `omarchy agent look plugin` renders the widget on a real compositor and
    reports its QML errors, which qmllint cannot see: it never resolves the
    shell's `qs.*` imports at runtime. `omarchy plugin validate` is already part
    of the static checks above. Both are skippable so the suite still runs on a
    machine without Omarchy or without a display.
    """
    if not shutil.which("omarchy"):
        print("SKIP: omarchy not installed; the plugin look check is not run")
        return

    if not os.environ.get("WAYLAND_DISPLAY"):
        print("SKIP: WAYLAND_DISPLAY unset; cannot render the plugin for a look check")
        return
    result = run(["omarchy", "agent", "look", "plugin", "."], timeout=180)
    check("omarchy: agent look at the plugin exits 0", result.returncode == 0,
          {"output": (result.stdout + result.stderr).decode("utf-8", "replace")[-3000:]})


def main():
    print(f"security: {ROOT}")
    test_static_tools()
    test_model_helpers()
    test_model_kind()
    test_agent_tables()
    test_shared_walk()
    test_i18n()
    test_control_strip_parity()
    test_pi_kind_mapping()
    test_tooltip_lines()
    test_chime_and_dnd()
    test_notification_send_invariants()
    test_kind_surfaces()
    test_focus_ipc()
    test_omarchy_integration()
    if REPORT.exists():
        test_writer_permissions_and_repair()
        test_writer_prompt_not_in_argv()
        test_writer_arithmetic_injection()
        test_writer_symlinks_and_special_files()
        test_writer_oversized_previous()
        test_writer_concurrency()
        test_writer_lock_timeout()
        test_writer_caps_and_controls()
        test_writer_kind()
        test_writer_focus_fields()
        test_socket_validator_table()
        test_report_inherited_field_revalidation()
        test_report_herdr_socket_shape()
        test_report_json()
    test_read_script()
    test_mkdir_script()
    test_list_script()
    test_mark_script()
    print(f"security tests: {passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
