#!/usr/bin/env python3
"""What do Claude Code and Codex do when Herdly was deleted without disconnecting? (#422)

Herdly's own setup is installed in an isolated root, then its files are left as each way of deleting it would:
  helper   the app is gone but its support folder is not: the hooks still run HerdlyHook, with no app to answer
  missing  the support folder is gone too: every hook command, and Claude's status line, names a missing file
  none     no Herdly setup at all, as the control
One session on a pty then does a plain turn, a command that needs no approval and one that does. No approval is
answered: the native prompt is only looked for, then cancelled. Prints one JSON line per case.
  missing_helper_lab.py claude|codex [helper|missing|none ...]
"""
import json
import os
import re
import shutil
import sys
import time

from lab import CLAUDE, CODEX, Lab, build, version

NOTICE = re.compile(r"(?:\w+(?::\w+)?\s)?hook\s*failed|hook\s*exited\s*with\s*code\s*\d+|HerdlyHook: No such file or directory", re.I)
# The screen is redrawn in pieces, so its spaces can be missing.
ASKS = re.compile(r"Do\s*you\s*want\s*to\s*proceed|Would\s*you\s*like\s*to\s*run", re.I)


def requests(lab):
    return sum("POST" in line for line in lab.api_lines)


def turn(lab, session, prompt, wanted, quiet=3, timeout=60):
    """Sends a prompt and waits for its model requests. Returns how many arrived, when the last did, and the screen."""
    before, size, sent = requests(lab), len(session.output), time.time()
    session.submit(prompt)
    while requests(lab) - before < wanted and time.time() < sent + timeout:
        time.sleep(0.05)
    took = round(time.time() - sent, 1)
    session.wait_quiet(quiet)
    return {"requests": requests(lab) - before, "s": took}, session.text(size)


def run(agent, case):
    settings = {"theme": "dark", "statusLine": {"type": "command", "command": "echo LABSTATUS"}}
    lab = Lab(agent, settings=settings)
    try:
        if case != "none":
            status = lab.configure("install", "statusline")
        if case == "missing":
            shutil.rmtree(lab.root / "helper")
            shutil.rmtree(lab.events, ignore_errors=True)
        argv = ["--permission-mode", "default"] if agent == "claude" else ["--ask-for-approval", "on-request", "--sandbox", "read-only"]
        session = lab.start(*argv)
        session.wait_quiet(4, 60)
        startup = session.text()
        plain, plain_screen = turn(lab, session, "hello", 1)
        tool, tool_screen = turn(lab, session, "RUNTOOL", 2)
        size, sent = len(session.output), time.time()
        session.submit("ASKTOOL")
        while not ASKS.search(session.text(size)) and time.time() < sent + 60:
            time.sleep(0.05)
        asked = round(time.time() - sent, 1) if ASKS.search(session.text(size)) else None
        created = (lab.folder / "lab-asked").exists()
        ask_screen = session.text(size)
        os.write(session.fd, b"\x1b")
        session.wait_quiet(3)
        alive = os.waitpid(session.pid, os.WNOHANG) == (0, 0)
        everything = startup + plain_screen + tool_screen + ask_screen
        notices = sorted({"".join(match.split()).lower() for match in NOTICE.findall(everything)})
        print(json.dumps({
            "case": case, "setup": status.split("(")[0] if case != "none" else None, "plain_turn": plain, "tool_turn": tool,
            "native_prompt_s": asked, "ran_without_approval": created, "still_running": alive,
            "status_line_shown": "LABSTATUS" in everything if agent == "claude" else None,
            "records": len(lab.records()), "notices": notices}, ensure_ascii=False), flush=True)
        if os.environ.get("LAB_SCREEN"):
            print(everything.replace(str(lab.root), "<lab>"), file=sys.stderr)
    finally:
        lab.close()


if __name__ == "__main__":
    build()
    agent = sys.argv[1]
    print(json.dumps({agent: version(CLAUDE if agent == "claude" else CODEX), "load": round(os.getloadavg()[0], 1)}))
    for case in sys.argv[2:] or ("none", "helper", "missing"):
        run(agent, case)
