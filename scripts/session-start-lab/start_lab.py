#!/usr/bin/env python3
"""How long does a new session's first Herdly hook event take, and what does folder trust do to it? (#515 question 1)

Runs `claude --session-id <uuid> <prompt>` or `codex <prompt>` on a pty, argv only, in an isolated root where
Herdly's setup is already installed. Each lab starts two sessions in turn in the same folder: the first in a
new root, the second in a used one. Prints one JSON line per start. A trust prompt is never answered.
  start_lab.py claude|codex trusted [labs]     the awkward folder name, trusted in the isolated root
  start_lab.py claude|codex untrusted [wait]   not trusted, as a plain folder and as a git repository
"""
import json
import os
import subprocess
import sys
import time
import uuid

from lab import AWKWARD, CLAUDE, CODEX, PROMPT, Lab, build, version


def run(agent, trusted, wait, git=False):
    lab = Lab(agent, settings={"theme": "dark"}, trusted=trusted, folder=AWKWARD)
    try:
        if git:
            subprocess.run(["/usr/bin/git", "init", "-q", str(lab.folder)], check=True)
        lab.configure()
        seen = set()
        for order in ("first", "second") if trusted else ("first",):
            chosen = str(uuid.uuid4())
            session = lab.start(*(["--session-id", chosen, PROMPT] if agent == "claude" else [PROMPT]))
            if trusted:
                lab.wait_record(lambda r: r["hook_event_name"] == "Stop" and r["session_id"] not in seen, wait)
            else:
                time.sleep(wait)
            records = [r for r in lab.records() if r["session_id"] not in seen]
            events = {}
            for record in records:
                events.setdefault(record["hook_event_name"], round(record["captured_at"] - session.started, 2))
            sessions = {r["session_id"] for r in records}
            seen |= sessions
            print(json.dumps({
                "agent": agent, "trusted": trusted, "git": git, "start": order, "first_event_s": events,
                "new_sessions": len(sessions), "chosen_id_used": sessions == {chosen} if agent == "claude" else None,
                "prompt_recorded": any(r.get("prompt") == PROMPT for r in records),
                "herdly_status": lab.configure("status").split("(")[0],
                "screen": "" if events else " ".join(session.text().split())[-330:]}, ensure_ascii=False), flush=True)
    finally:
        lab.close()


if __name__ == "__main__":
    build()
    agent, kind = sys.argv[1:3]
    print(json.dumps({agent: version(CLAUDE if agent == "claude" else CODEX), "load": os.getloadavg()[0]}))
    if kind == "trusted":
        for _ in range(int(sys.argv[3]) if len(sys.argv) > 3 else 5):
            run(agent, True, 60)
    else:
        for git in (False, True):
            run(agent, False, float(sys.argv[3]) if len(sys.argv) > 3 else 30, git)
