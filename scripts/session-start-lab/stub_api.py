#!/usr/bin/env python3
"""A stand-in model API on 127.0.0.1, so lab sessions run real turns with no account.

Anthropic Messages at /v1/messages and OpenAI Responses at /v1/responses. Every reply is "ok", except that a
prompt containing a word in COMMANDS first asks for that shell command. Prints its port, then one
line per request: its time and path, and the lab's own `lab-env=` value when a tool result carries one.
"""
import http.server
import json
import re
import time

# Prompt word -> the one Bash command the stub asks for.
COMMANDS = {"RUNTOOL": "echo lab", "ENVTOOL": "echo lab-env=$LAB_ENV", "ASKTOOL": "touch lab-asked"}


def anthropic_events(body):
    last = body["messages"][-1]["content"] if body.get("messages") else ""
    blocks = [{"type": "text", "text": last}] if isinstance(last, str) else last
    text = " ".join(b.get("text", "") for b in blocks if b.get("type") == "text")
    results = [json.dumps(b.get("content")) for b in blocks if b.get("type") == "tool_result"]
    for result in results:
        for word in re.findall(r"lab-env=\w+", result):
            print(f"{time.time():.3f} RESULT {word}", flush=True)
    names = [t.get("name") for t in body.get("tools") or []]
    command = next((value for key, value in COMMANDS.items() if key in text), None)
    tool = command and not results and "Bash" in names
    if tool:
        block = {"type": "tool_use", "id": "toolu_lab%d" % time.time_ns(), "name": "Bash", "input": {}}
        delta = {"type": "input_json_delta",
                 "partial_json": json.dumps({"command": command, "description": "Lab command"})}
    else:
        block = {"type": "text", "text": ""}
        delta = {"type": "text_delta", "text": "ok"}
    message = {"id": "msg_lab%d" % time.time_ns(), "type": "message", "role": "assistant", "content": [],
               "model": body.get("model", "lab"), "stop_reason": None, "stop_sequence": None,
               "usage": {"input_tokens": 1, "output_tokens": 1}}
    yield "message_start", {"message": message}
    yield "content_block_start", {"index": 0, "content_block": block}
    yield "content_block_delta", {"index": 0, "delta": delta}
    yield "content_block_stop", {"index": 0}
    yield "message_delta", {"delta": {"stop_reason": "tool_use" if tool else "end_turn", "stop_sequence": None},
                            "usage": {"output_tokens": 1}}
    yield "message_stop", {}


def responses_events(body):
    rid = "resp_lab%d" % time.time_ns()
    item = {"type": "message", "role": "assistant", "id": "msg_lab", "status": "completed",
            "content": [{"type": "output_text", "text": "ok", "annotations": []}]}
    # Only the last item: a tool's result, or the prompt just sent.
    last = (body.get("input") or [{}])[-1] if isinstance(body.get("input"), list) else {}
    text = json.dumps(last.get("content")) if last.get("role") == "user" else ""
    command = next((value for key, value in COMMANDS.items() if key in text), None)
    names = [t.get("name") for t in body.get("tools") or []]
    shell = next((n for n in ("exec_command", "shell_command") if n in names), None)
    if command and shell:
        arguments = {"cmd" if shell == "exec_command" else "command": command}
        if "ASKTOOL" in text:  # Codex asks only when the model requests to leave the sandbox.
            arguments.update(sandbox_permissions="require_escalated", justification="Lab approval")
        item = {"type": "function_call", "id": "fc_lab", "call_id": "call_lab%d" % time.time_ns(), "name": shell,
                "arguments": json.dumps(arguments)}
    elif command:
        print(f"{time.time():.3f} NOSHELL {names}", flush=True)
    yield "response.created", {"response": {"id": rid}}
    yield "response.output_item.done", {"output_index": 0, "item": item}
    yield "response.completed", {"response": {"id": rid, "output": [item], "usage": {
        "input_tokens": 1, "input_tokens_details": None, "output_tokens": 1,
        "output_tokens_details": None, "total_tokens": 2}}}


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, code, data, kind="application/json"):
        self.send_response(code)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        print(f"{time.time():.3f} GET {self.path.split('?')[0]}", flush=True)
        self.reply(404, b'{"error":{"type":"not_found_error","message":"lab"}}')

    do_HEAD = do_GET

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("content-length") or 0))
        path = self.path.split("?")[0]
        print(f"{time.time():.3f} POST {path}", flush=True)
        if path.endswith("/messages"):
            body = json.loads(raw)
            events = list(anthropic_events(body))
            if not body.get("stream"):
                message = dict(events[0][1]["message"], content=[{"type": "text", "text": "ok"}], stop_reason="end_turn")
                return self.reply(200, json.dumps(message).encode())
        elif path.endswith("/responses"):
            events = list(responses_events(json.loads(raw)))
        else:
            return self.reply(404, b'{"error":{"type":"not_found_error","message":"lab"}}')
        out = "".join(f"event: {name}\ndata: {json.dumps({'type': name, **data})}\n\n" for name, data in events)
        self.reply(200, out.encode(), "text/event-stream")


if __name__ == "__main__":
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    print(server.server_address[1], flush=True)
    server.serve_forever()
