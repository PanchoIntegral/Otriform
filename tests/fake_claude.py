#!/usr/bin/env python3
"""Stands in for Claude Code. The text of the prompt chooses the behaviour."""
import json
import os
import signal
import sys
import time

args = sys.argv[1:]
if args == ["--version"]:
    print("2.1.7 (Claude Code)" if "old" in os.path.basename(sys.argv[0]) else "2.2.0 (Claude Code)")
    sys.exit()

home = os.environ["CLAUDE_CONFIG_DIR"]
account = os.path.join(home, "account")
assert os.stat(home).st_mode & 0o777 == 0o700
assert not [name for name in os.environ if "KEY" in name or "TOKEN" in name], "Secrets reached Claude Code"
assert os.path.realpath(os.getcwd()) == "/private/var/empty"


def log(text):
    with open(os.path.join(home, "log"), "a") as file:
        file.write(text + "\n")


def end(*_):
    log("terminated")
    os._exit(143)


signal.signal(signal.SIGTERM, end)


def send(**message):
    print(json.dumps(message), flush=True)


def piece(text):
    send(type="stream_event", event={"type": "content_block_delta", "delta": {"type": "input_json_delta", "partial_json": text}})


def start():
    send(type="stream_event", event={"type": "content_block_start", "content_block": {"type": "tool_use", "name": "StructuredOutput"}})


if args == ["auth", "status", "--json"]:
    signed = os.path.exists(account)
    print(json.dumps({"loggedIn": signed, **({"email": "a@example.com", "subscriptionType": "max"} if signed else {})}))
    sys.exit(0 if signed else 1)
if args == ["auth", "login", "--claudeai"]:
    log("login")
    while not os.path.exists(os.path.join(home, "allow")):
        time.sleep(0.02)
    open(account, "w").close()
    sys.exit()
if args == ["auth", "logout"]:
    os.path.exists(account) and os.remove(account)
    sys.exit()

assert args[0] == "-p" and args[args.index("--tools") + 1] == "" and args[args.index("--setting-sources") + 1] == ""
assert "--strict-mcp-config" in args and "--no-session-persistence" in args
assert json.loads(args[args.index("--json-schema") + 1])["required"] == ["message", "operations", "title"]
log("answer " + " ".join(args[args.index("--effort") + 1:][:1] + args[args.index("--model"):] if "--model" in args else []))
text = sys.stdin.read()
if "--input-format" in args:
    message = json.loads(text)
    assert message["type"] == "user" and text.count("\n") == 1
    label, image, words = message["message"]["content"]
    assert image["source"]["media_type"] == "image/jpeg" and image["source"]["data"].startswith("/9j/")
    log("image after " + label["text"])
    text = words["text"]
assert text and not any("CASE" in arg for arg in args)
for case, kind, status in [("CASE-auth", "authentication_failed", 401), ("CASE-limit", "rate_limit", 429),
                           ("CASE-busy", "server_error", 529), ("CASE-offline", "server_error", None)]:
    if case in text:
        send(type="assistant", error=kind, message={})
        send(type="result", is_error=True, api_error_status=status, result="x")
        sys.exit(1)
start()
if "CASE-die" in text:
    sys.exit(3)
if "CASE-hang" in text or "CASE-runaway" in text:
    piece('{"message":"Pensando","operations":[')
    for _ in range(300 if "runaway" in text else 0):
        piece(" \n")
    while True:
        time.sleep(1)
if "CASE-memory" in text:
    assert '"role":"assistant"' in text and "placa anterior" in text
piece('{"message":"Mal')
start()
answer = {"message": "Lista la caja ñ", "operations": [{"type": "create_box", "resultRef": "a", "widthMm": 1, "lengthMm": 2, "heightMm": 3}]}
whole = json.dumps(answer, ensure_ascii=False)
piece(whole[:18])
piece(whole[18:])
send(type="result", is_error=False, structured_output=answer)
