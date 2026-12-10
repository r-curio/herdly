#!/usr/bin/env python3
"""Start two sessions, one after the other, through a terminal's own start call (#515 question 1).

  terminal_lab.py terminal claude|codex   Terminal.app: `open -g -a Terminal <start.command>`, no Automation
  terminal_lab.py script claude|codex     Terminal.app: `do script` running the same file, needs Automation
  terminal_lab.py core claude|codex       herdr-core: `hc run --bg --cwd`, in its own HC_SESSION and scratch folders
  terminal_lab.py herdr claude|codex      Herdr.app: `Herdr do tab.new`, in its own HERDR_APP_HOME on that core

The folder has an awkward name and is trusted only in the isolated agent root. Afterwards the lab ends exactly the
processes it started; a Terminal.app that was not running before is asked to quit.
"""
import json
import os
import shutil
import signal
import subprocess
import sys
import time
import uuid

from lab import AWKWARD, HERE, HOME, PROMPT, Lab, build, version

CLEAN = {"HOME": str(HOME), "USER": os.environ["USER"], "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"}


# Terminal.app by scripting: open one window on a start file, list windows by tty, close the windows on given ttys.
JXA = """function run(argv) {
    const app = Application('com.apple.Terminal');
    const rows = () => app.windows().map(w => ({id: w.id(), ttys: (w.tabs() || []).map(t => t.tty())}));
    // A closed window can stay listed for a while, with no tabs.
    if (argv[0] === 'start') {
        const before = app.running() ? rows().map(w => w.id) : [];
        const tty = app.doScript(argv[1]).tty();
        return JSON.stringify({tty: tty, new_windows: rows().filter(w => !before.includes(w.id))});
    }
    if (argv[0] === 'title') {
        const tabs = app.windows().flatMap(w => w.tabs() || []).filter(t => t.tty() === argv[1]);
        return JSON.stringify(tabs.map(t => t.customTitle()));
    }
    const ttys = JSON.parse(argv[1]);
    rows().filter(w => w.ttys.length === 1 && ttys.includes(w.ttys[0]))
        .forEach(w => app.windows.byId(w.id).close({saving: 'no'}));
    return JSON.stringify(rows());
}"""


def jxa(*args):
    done = subprocess.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", JXA, *args], env=CLEAN,
                          capture_output=True, text=True, timeout=60)
    return json.loads(done.stdout) if done.returncode == 0 else {"error": done.stderr.strip()[:300]}


def pid_of(path):
    out = subprocess.run(["/bin/ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout
    return next((int(line.split()[0]) for line in out.splitlines() if line.split(None, 1)[1].startswith(path)), None)


class TerminalApp:
    path = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"

    def __init__(self, lab):
        self.lab, self.before = lab, pid_of(self.path)

    def prepare(self, argv, number):
        folder = self.lab.root / f"start-{number}"
        folder.mkdir()
        shutil.copy(HERE / "start.command", folder / "start.command")
        (folder / "request.json").write_text(json.dumps(
            {"folder": str(self.lab.folder), "argv": argv, "environment": self.lab.agent_env}))
        self.folder = folder
        return str(folder / "start.command")

    def start(self, argv, number):
        file, was = self.prepare(argv, number), pid_of(self.path)
        done = subprocess.run(["/usr/bin/open", "-g", "-a", "Terminal", file],
                              env=CLEAN, capture_output=True, text=True)
        return {"terminal_was_running": was is not None, "exit": done.returncode, "error": done.stderr.strip()}

    def started(self):
        try:
            return json.loads((self.folder / "started.json").read_text())
        except (OSError, ValueError):
            return {}

    def title_matches(self, start, sessions):
        """Whether the started tab's title is the new session's own id, as Herdly binds Codex (ADR 0013)."""
        titles = jxa("title", start["tty"]) if start.get("tty") else []
        if len(titles) != 1 or len(sessions) != 1:
            return None
        title = titles[0].removeprefix("Herdly Claude ").removesuffix("...")
        return len(title) >= 29 and next(iter(sessions)).startswith(title)

    def close(self, starts):
        for start in starts:
            if start.get("pid"):
                end(start["pid"], self.lab)
        time.sleep(1)
        ttys = [start["tty"] for start in starts if start.get("tty")]
        print(json.dumps({"windows_left": jxa("close", json.dumps(ttys)) if ttys else None}))
        pid = pid_of(self.path)
        if self.before is None and pid:
            subprocess.run(["/usr/bin/swift", "-e", "import AppKit; print(NSRunningApplication(processIdentifier: "
                            f"{pid})?.terminate() ?? false)"], capture_output=True)
            time.sleep(2)
            print(json.dumps({"terminal_quit": pid_of(self.path) is None}))


class TerminalScript(TerminalApp):
    def start(self, argv, number):
        file, was = self.prepare(argv, number), pid_of(self.path)
        # The one piece of shell text: a path the lab itself named, with no character a shell reads.
        return {"terminal_was_running": was is not None, "script": jxa("start", f"exec '{file}'")}


class Core:
    """A herdr-core of the lab's own: HC_SESSION and scratch XDG folders, as `hc --skill` asks of tests."""
    hc = HOME / ".local/bin/hc"

    def __init__(self, lab):
        self.lab, self.terminal = lab, None
        self.env = {**CLEAN, "HC_SESSION": "lab", "HC_INSTALL_DIR": str(lab.root / "bin")}
        for name in ("STATE_HOME", "CONFIG_HOME", "DATA_HOME", "CACHE_HOME", "RUNTIME_DIR"):
            folder = lab.root / "x" / name[0:2]
            folder.mkdir(parents=True, exist_ok=True)
            self.env[f"XDG_{name}"] = str(folder)
        status = self.core("server", "start")
        print(json.dumps({"hc": status["version"], "terminals_in_lab_core": status["live"]}))

    def core(self, *args):
        done = subprocess.run([str(self.hc), *args], env=self.env, capture_output=True, text=True, timeout=30)
        try:
            return json.loads(done.stdout)
        except ValueError:
            return {"exit": done.returncode, "error": done.stderr.strip()[:300]}

    def argv(self, argv):
        return ["/usr/bin/env", *(f"{k}={v}" for k, v in self.lab.agent_env.items()), *argv]

    def start(self, argv, number):
        reply = self.core("run", "--bg", "--no-parent", "--cwd", str(self.lab.folder), "--", *self.argv(argv))
        self.terminal = reply.get("address")
        return {"reply_keys": sorted(reply), "returned_terminal": self.terminal, "error": reply.get("error")}

    def started(self):
        row = self.core("get", self.terminal) if self.terminal else {}
        pid = row.get("pid")
        tty = subprocess.run(["/bin/ps", "-o", "tty=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        return {"pid": pid, "tty": tty, "terminal": {"HC_TERMINAL_ID": self.terminal}, "title": row.get("title")}

    def title_matches(self, start, sessions):
        title = (start.get("title") or "").removesuffix("...")
        return len(sessions) == 1 and len(title) >= 29 and next(iter(sessions)).startswith(title)

    def close(self, starts):
        print(json.dumps({"core": self.core("server", "stop")}))


class HerdrApp(Core):
    """Herdr.app with its own home, on the lab's core. Its window opens in the background."""
    app = "/Applications/Herdr.app/Contents/MacOS/Herdr"

    def __init__(self, lab):
        super().__init__(lab)
        home = lab.root / "herdr"
        home.mkdir()
        self.env.update(HERDR_APP_HOME=str(home), HERDR_TELEMETRY="0", DO_NOT_TRACK="1",
                        HERDR_RELEASES_URL="http://127.0.0.1:9")
        self.before = self.pids()
        print(json.dumps({"window_closed": self.window("do", "tab.new", json.dumps({"folder": str(lab.folder)}))}))
        began = time.time()
        variables = [x for k, v in self.env.items() if k not in CLEAN for x in ("--env", f"{k}={v}")]
        subprocess.run(["/usr/bin/open", "-n", "-g", *variables, "-a", "/Applications/Herdr.app"], env=CLEAN, check=True)
        while "error" in self.window("status") and time.time() < began + 30:
            time.sleep(0.1)
        print(json.dumps({"window_ready_s": round(time.time() - began, 2), "spaces": len(self.window("ls").get("spaces", [])),
                          "version": subprocess.run([self.app, "--version"], env=self.env, capture_output=True, text=True).stdout.strip()}))

    def pids(self):
        out = subprocess.run(["/bin/ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout
        return {int(line.split()[0]) for line in out.splitlines() if line.split(None, 1)[1] == self.app}

    def window(self, *args):
        done = subprocess.run([self.app, *args], env=self.env, capture_output=True, text=True, timeout=30)
        try:
            return json.loads(done.stdout)
        except ValueError:
            return {"exit": done.returncode, "error": done.stderr.strip()[:300].replace(str(self.lab.root), "<lab>")}

    def start(self, argv, number):
        # With no space open the first session needs one; the second is a new tab in it.
        command = "tab.new" if self.window("ls").get("spaces") else "space.new"
        reply = self.window("do", command, json.dumps(
            {"name": f"lab {number}", "folder": str(self.lab.folder), "argv": self.argv(argv), "focus": False}))
        self.terminal = reply.get("terminal")
        return {"command": command, "reply_keys": sorted(reply), "returned_terminal": self.terminal, "error": reply.get("error")}

    def close(self, starts):
        for pid in self.pids() - self.before:
            os.kill(pid, signal.SIGTERM)
        time.sleep(1)
        super().close(starts)


def end(pid, lab):
    """SIGTERM for one agent, only while that pid still runs this lab's binary."""
    command = subprocess.run(["/bin/ps", "-o", "command=", "-p", str(pid)], capture_output=True, text=True).stdout
    if command.startswith(str(lab.binary)) or lab.binary.name in command.split(" ")[0]:
        os.kill(pid, signal.SIGTERM)


def registry_entry(lab, sessions):
    for path in (lab.config / "sessions").glob("*.json"):
        entry = json.loads(path.read_text())
        if entry.get("sessionId") in sessions:
            return entry
    return {}


def relation(pid, started):
    """Claude's own registry pid against the process the terminal started: the same, its child, or neither."""
    if not pid or not started:
        return None
    parent = subprocess.run(["/bin/ps", "-o", "ppid=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    command = subprocess.run(["/bin/ps", "-o", "comm=", "-p", str(started)], capture_output=True, text=True).stdout.strip()
    return "same" if pid == started else f"child of {command}" if parent == str(started) else "other"


def session_folder(lab, entry, sessions):
    """The folder the agent itself recorded: Claude's registry entry, or the first line of Codex's rollout."""
    if lab.agent == "claude":
        return entry.get("cwd")
    for session in sessions:
        for rollout in (lab.config / "sessions").rglob(f"*{session}*"):
            with rollout.open() as file:
                return json.loads(file.readline()).get("payload", {}).get("cwd")


def main():
    build()
    kind, agent = sys.argv[1:3]
    lab = Lab(agent, settings={"theme": "dark"}, folder=AWKWARD)
    host = {"terminal": TerminalApp, "script": TerminalScript, "core": Core, "herdr": HerdrApp}[kind](lab)
    starts, seen = [], set()
    try:
        print(json.dumps({agent: version(lab.binary), "setup": lab.configure().split("(")[0]}))
        for number in (1, 2):
            chosen = str(uuid.uuid4())
            argv = [str(lab.binary), *(["--session-id", chosen] if agent == "claude" else []), PROMPT]
            began = time.time()
            result = host.start(argv, number)
            lab.wait_record(lambda r: r["hook_event_name"] == "Stop" and r["session_id"] not in seen, 60)
            records = [r for r in lab.records() if r["session_id"] not in seen]
            events = {}
            for record in records:
                events.setdefault(record["hook_event_name"], round(record["captured_at"] - began, 2))
            sessions = {r["session_id"] for r in records}
            seen |= sessions
            start = host.started()
            starts.append(start)
            entry = registry_entry(lab, sessions)
            hook = records[0] if records else {}
            print(json.dumps({
                "start": number, **result, "launcher_s": round(start["at"] - began, 2) if "at" in start else None,
                "first_event_s": events, "new_sessions": len(sessions),
                "chosen_id_used": sessions == {chosen} if agent == "claude" else None,
                "prompt_exact": any(r.get("prompt") == PROMPT for r in records),
                "registry_pid": relation(entry.get("pid"), start.get("pid")),
                "folder_exact": session_folder(lab, entry, sessions) == str(lab.folder),
                "title_is_session": host.title_matches(start, sessions), "tty": start.get("tty"), "terminal": start.get("terminal"),
                "hook_terminal": {k: hook[k] for k in ("term_session_id", "hc_terminal_id") if k in hook}}), flush=True)
    finally:
        host.close(starts)
        lab.close()


if __name__ == "__main__":
    main()
