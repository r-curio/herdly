#!/usr/bin/env python3
"""Does a Claude Code session that is already running pick up settings written to its user root? (#515 question 3)

Each case starts Claude on a pty in an isolated CLAUDE_CONFIG_DIR with no hooks, lets it finish a turn, then
writes settings.json once and keeps using the same process. Prints one JSON line per case.
  reload_lab.py herdly   Herdly's own setup, with settings.json present or absent before, at several delays
  reload_lab.py full     the same, then a tool, an approval, /clear and /exit: every event that arrives
  reload_lab.py connect  Herdly's connection status before setup's first event and after it, in one process (#519)
  reload_lab.py stream   Claude Desktop's bundled Claude Code over stream-json pipes: its binary and mode, not the app
  reload_lab.py extras   env and statusLine added by the lab in the same single write as a hook
"""
import json
import os
import re
import subprocess
import sys
import time

from lab import CLAUDE, HOME, Lab, build, version


def running(settings):
    lab = Lab(settings=settings)
    session = lab.start("--permission-mode", "default")
    session.wait_quiet()
    turn(lab, session, "before setup")
    return lab, session


def turn(lab, session, prompt, quiet=2):
    count = len(lab.api_lines)
    session.submit(prompt)
    end = time.time() + 15
    while len(lab.api_lines) == count and time.time() < end:
        time.sleep(0.05)
    session.wait_quiet(quiet)
    return len(lab.api_lines) > count


def names(records, since=0):
    return [r["hook_event_name"] + (f"({r['session_start_source']})" if "session_start_source" in r else "")
            for r in records if r["captured_at"] >= since]


def herdly():
    for before in ({"theme": "dark"}, None):
        for delay in (0, 0.25, 0.5, 1, 2, 5):
            lab, session = running(before)
            try:
                lab.configure()
                written = (lab.config / "settings.json").stat().st_mtime
                time.sleep(delay)
                sent = time.time()
                turn(lab, session, "after setup")
                print(json.dumps({"settings_before": before is not None, "prompt_after_write_s": round(sent + 0.3 - written, 2),
                                  "events": names(lab.records())}), flush=True)
            finally:
                lab.close()


def full():
    for before in ({"theme": "dark"}, None):
        lab, session = running(before)
        try:
            lab.configure()
            time.sleep(3)
            idle = names(lab.records())
            turn(lab, session, "RUNTOOL")
            turn(lab, session, "ASKTOOL", quiet=9)
            asked = "Do you want" in session.text()
            session.submit("\x1b")
            session.wait_quiet()
            session.submit("/clear")
            session.wait_quiet()
            session.submit("/exit")
            time.sleep(3)
            records = lab.records()
            install = json.loads((lab.root / "helper/install.json").read_text())
            print(json.dumps({
                "settings_before": before is not None, "events_while_idle": idle, "events": names(records),
                "native_prompt_seen": asked,
                "installation_id_matches": all(r["installation_id"] == install["installationID"] for r in records),
                "source": sorted({r["source"] for r in records}),
                "captured_after_install": all(r["captured_at"] >= install["installedAt"] - 1 for r in records),
                "sessions": len({r["session_id"] for r in records}), "herdly_status": lab.configure("status")}), flush=True)
        finally:
            lab.close()


def connect():
    for before in ({"theme": "dark"}, None):
        lab, session = running(before)
        try:
            def status():
                return lab.configure("status").split("(")[0]
            after_setup = lab.configure().split("(")[0]
            time.sleep(3)
            idle, idle_events = status(), names(lab.records())
            turn(lab, session, "after setup")
            records = lab.records()
            print(json.dumps({
                "settings_before": before is not None, "after_setup": after_setup, "idle_3s": idle,
                "events_while_idle": idle_events, "after_next_prompt": status(), "events": names(records),
                "same_process": os.waitpid(session.pid, os.WNOHANG) == (0, 0),
                "processes_started": len(lab.sessions), "sessions": len({r["session_id"] for r in records})}), flush=True)
        finally:
            lab.close()


def extras():
    # The third case leaves the title setting out, as a control for the OSC title count.
    for before, title in (({"theme": "dark"}, True), (None, True), ({"theme": "dark"}, False)):
        lab, session = running(before)
        try:
            log, line = lab.root / "hook.log", lab.root / "statusline.log"
            titles = session.output.count(b"\x1b]0;")
            size = len(session.output)
            environment = {"LAB_ENV": "reloaded", **({"CLAUDE_CODE_DISABLE_TERMINAL_TITLE": "1"} if title else {})}
            (lab.config / "settings.json").write_text(json.dumps({
                "theme": "dark", "env": environment,
                "statusLine": {"type": "command", "command": f"date +%s >> '{line}'; echo LABSTATUS"},
                "hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command", "command":
                          f"echo \"hook-env=${{LAB_ENV:-unset}}\" >> '{log}'"}]}]}}))
            written = time.time()
            while not line.exists() and time.time() < written + 5:
                time.sleep(0.02)
            idle = round(time.time() - written, 2) if line.exists() else None
            turn(lab, session, "ENVTOOL", quiet=4)
            if not any("RESULT" in x for x in lab.api_lines):
                session.submit("")  # Claude asks before this echo; Yes, once, in this isolated session.
                session.wait_quiet(3)
            print(json.dumps({
                "settings_before": before is not None, "title_setting": title, "statusline_while_idle_s": idle,
                "statusline_ran": line.exists(), "statusline_shown": "LABSTATUS" in session.text(size),
                "hook_env": log.read_text().split() if log.exists() else None,
                "tool_env": [x.split()[-1] for x in lab.api_lines if "RESULT" in x],
                "titles_before": titles, "titles_after": re.findall(r"\x1b\]0;([^\x07\x1b]*)", session.output[size:].decode("utf-8", "replace"))}), flush=True)
        finally:
            lab.close()


def stream():
    folder = HOME / "Library/Application Support/Claude/claude-code"
    binary = max(folder.glob("*/*/claude.app/Contents/MacOS/claude"), key=lambda p: p.stat().st_mtime)
    for before in ({"theme": "dark"}, None):
        lab = Lab(settings=before)
        process = subprocess.Popen(
            [str(binary), "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
             "--setting-sources=user,project,local"], cwd=lab.folder, env={**lab.env, **lab.agent_env},
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        try:
            def ask(text):
                process.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": text}}) + "\n")
                process.stdin.flush()
                for line in process.stdout:
                    if json.loads(line).get("type") == "result":
                        return
            ask("before setup")
            lab.configure()
            time.sleep(3)
            ask("RUNTOOL")
            time.sleep(1)
            print(json.dumps({"bundled_claude": version(binary), "settings_before": before is not None,
                              "same_process": process.poll() is None, "events": names(lab.records())}), flush=True)
        finally:
            process.terminate()
            process.wait()
            lab.close()


if __name__ == "__main__":
    build()
    print(json.dumps({"claude": version(CLAUDE)}))
    {"herdly": herdly, "full": full, "connect": connect, "stream": stream, "extras": extras}[sys.argv[1]]()
