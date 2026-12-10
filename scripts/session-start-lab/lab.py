"""Shared parts of the session-start lab (#515): disposable folders, isolated agent roots, a pty driver.

Every run lives in one new ~/tmp/herdly-probe-* folder, removed at the end. Agents get an isolated
CLAUDE_CONFIG_DIR or CODEX_HOME, a clean environment and the local stub API with a dummy token, so no
account, credential or real setting is read or changed. (Codex still fetches its public plugin list.) Folder trust is seeded only in that isolated root.
"""
import json
import os
import pathlib
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import tempfile
import termios
import fcntl
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parent.parent
HOME = pathlib.Path.home()
CLAUDE = HOME / ".local/bin/claude"
CODEX = pathlib.Path("/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
HELPER = REPO / ".build/debug/HerdlyHook"
CONFIGURE = REPO / ".build/session-start-configure"
AWKWARD = "it's a \"test\"; $HOME `id` & (x) \\ é"
PROMPT = "Reply with the single word ready. Do not use any tools."


def build():
    sources = sorted(str(p) for p in (REPO / "Sources/HerdlyCore").glob("*.swift"))
    newest = max(os.stat(path).st_mtime for path in [HERE / "configure.swift", *sources])
    if not CONFIGURE.exists() or CONFIGURE.stat().st_mtime < newest:
        subprocess.run(["swiftc", "-swift-version", "6", "-parse-as-library", "-module-name", "Configure",
                        "-o", str(CONFIGURE), str(HERE / "configure.swift"), *sources], check=True)
    if not HELPER.exists():
        raise SystemExit("build the helper first: swift build --product HerdlyHook")


def version(binary):
    # Even `codex --version` writes into its home, so it gets a throwaway one.
    with tempfile.TemporaryDirectory() as home:
        return subprocess.run([str(binary), "--version"], capture_output=True, text=True,
                              env={"HOME": str(HOME), "CODEX_HOME": home, "CLAUDE_CONFIG_DIR": home}).stdout.strip()


class Lab:
    def __init__(self, agent="claude", settings=None, trusted=True, folder="project"):
        (HOME / "tmp").mkdir(exist_ok=True)
        self.root = pathlib.Path(tempfile.mkdtemp(prefix="herdly-probe-", dir=HOME / "tmp")).resolve()
        self.agent = agent
        self.config = self.root / "config"
        self.events = self.root / "events"
        self.folder = self.root / folder
        for path in (self.config, self.folder):
            path.mkdir()
        self.api = subprocess.Popen(["/usr/bin/python3", str(HERE / "stub_api.py")], stdout=subprocess.PIPE, text=True)
        self.port = int(self.api.stdout.readline())
        self.api_lines = []
        threading.Thread(target=lambda: [self.api_lines.append(line.strip()) for line in self.api.stdout],
                         daemon=True).start()
        self.env = {"HOME": str(HOME), "USER": os.environ["USER"], "LOGNAME": os.environ["USER"], "LANG": "en_US.UTF-8",
                    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "SHELL": "/bin/zsh", "TERM": "xterm-256color"}
        if agent == "claude":
            self.binary = CLAUDE
            state = {"hasCompletedOnboarding": True, "theme": "dark", "projects": {}}
            if trusted:
                state["projects"][str(self.folder)] = {"hasTrustDialogAccepted": True}
            (self.config / ".claude.json").write_text(json.dumps(state))
            if settings is not None:
                (self.config / "settings.json").write_text(json.dumps(settings, indent=2))
            self.agent_env = {"CLAUDE_CONFIG_DIR": str(self.config), "ANTHROPIC_AUTH_TOKEN": "lab-dummy",
                              "ANTHROPIC_BASE_URL": f"http://127.0.0.1:{self.port}", "DISABLE_AUTOUPDATER": "1",
                              "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"}
        else:
            self.binary = CODEX
            config = (f'model = "lab"\nmodel_provider = "lab"\ncheck_for_update_on_startup = false\n\n'
                      f'[model_providers.lab]\nname = "lab"\nbase_url = "http://127.0.0.1:{self.port}/v1"\n'
                      f'wire_api = "responses"\nrequires_openai_auth = false\n\n[analytics]\nenabled = false\n')
            if trusted:
                config += f'\n[projects.{json.dumps(str(self.folder), ensure_ascii=False)}]\ntrust_level = "trusted"\n'
            (self.config / "config.toml").write_text(config)
            self.agent_env = {"CODEX_HOME": str(self.config)}
        self.sessions = []

    def configure(self, action="install", *extra):
        """Herdly's own setup (ClaudeSetupInstaller or CodexSetupInstaller) on this lab's root."""
        done = subprocess.run([str(CONFIGURE), self.agent, action, str(self.root), str(HELPER), "lab", *extra],
                              capture_output=True, text=True)
        return (done.stdout or done.stderr).strip()[:300]

    def records(self):
        out = []
        for path in self.events.glob("*.json") if self.events.exists() else []:
            try:
                out.append(json.loads(path.read_text()))
            except (ValueError, OSError):
                pass
        return sorted(out, key=lambda r: r.get("captured_at", 0))

    def wait_record(self, test, timeout):
        end = time.time() + timeout
        while time.time() < end:
            for record in self.records():
                if test(record):
                    return record
            time.sleep(0.05)
        return None

    def start(self, *argv):
        session = Session([str(self.binary), *argv], self.folder, {**self.env, **self.agent_env})
        self.sessions.append(session)
        return session

    def stop_daemon(self):
        """Codex leaves an app-server daemon running per CODEX_HOME: end the one whose binary is in this lab."""
        prefix = str(self.config / "packages") + "/"
        listing = subprocess.run(["/bin/ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout
        for line in listing.splitlines():
            pid, _, command = line.strip().partition(" ")
            if command.strip().startswith(prefix):
                os.kill(int(pid), signal.SIGTERM)

    def close(self, keep=False):
        for session in self.sessions:
            session.close()
        self.stop_daemon()
        self.api.terminate()
        if not keep:
            time.sleep(0.5)
            shutil.rmtree(self.root, ignore_errors=True)


class Session:
    """One agent on its own pseudo-terminal: a real interactive session with no terminal app."""

    def __init__(self, argv, cwd, env):
        self.started = time.time()
        self.output = b""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(cwd)
            os.execve(argv[0], argv, env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 160, 0, 0))
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        while True:
            try:
                select.select([self.fd], [], [])
                data = os.read(self.fd, 65536)
            except (OSError, ValueError):
                return
            if not data:
                return
            self.output += data

    def text(self, start=0):
        raw = self.output[start:].decode("utf-8", "replace")
        raw = re.sub(r"\x1b\][^\x07\x1b]*(\x07|\x1b\\)", "", raw)
        raw = re.sub(r"\x1b\[(\d*)C", " ", raw)
        return re.sub(r"\x1b(\[[0-?]*[ -/]*[@-~]|[()][A-Z0-9]|[=>78])", "", raw)

    def submit(self, text):
        os.write(self.fd, text.encode())
        time.sleep(0.3)
        os.write(self.fd, b"\r")

    def wait_quiet(self, quiet=1.5, timeout=30):
        end = time.time() + timeout
        size, since = -1, time.time()
        while time.time() < end:
            if len(self.output) != size:
                size, since = len(self.output), time.time()
            elif size > 0 and time.time() - since > quiet:
                return True
            time.sleep(0.1)
        return False

    def close(self):
        try:
            os.kill(self.pid, signal.SIGTERM)
            for _ in range(30):
                if os.waitpid(self.pid, os.WNOHANG)[0]:
                    break
                time.sleep(0.1)
            else:
                os.kill(self.pid, signal.SIGKILL)
                os.waitpid(self.pid, 0)
        except (ProcessLookupError, ChildProcessError):
            pass
        try:
            os.close(self.fd)
        except OSError:
            pass
