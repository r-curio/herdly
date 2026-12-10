#!/usr/bin/python3 -I
# Starts the one agent described by request.json beside this file. The text here never changes: folder, prompt and
# program travel as JSON values into chdir and execve, so no shell ever parses them (#515).
import json
import os
import sys
import time

here = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(here, "request.json")) as file:
    request = json.load(file)
tty = os.ttyname(0)
with open(os.path.join(here, "started.json"), "w") as file:
    json.dump({"at": time.time(), "pid": os.getpid(), "tty": tty,
               "terminal": {k: os.environ.get(k) for k in ("TERM_PROGRAM", "TERM_SESSION_ID", "HC_TERMINAL_ID")}}, file)
environment = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC", "CODEX", "OPENAI"))}
os.chdir(request["folder"])
os.execve(request["argv"][0], request["argv"], {**environment, **request["environment"]})
