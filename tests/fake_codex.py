#!/usr/bin/env python3
"""Stands in for `codex app-server`. The text of the turn chooses the behaviour."""
import json
import os
import sys
import time

if sys.argv[1:] == ["--version"]:
    print("codex-cli 0.0.0-fake")
    sys.exit()

home = os.environ["CODEX_HOME"]
account = os.path.join(home, "account")
assert os.path.realpath(os.getcwd()) == os.path.realpath(home)
assert os.stat(home).st_mode & 0o777 == 0o700
assert not [name for name in os.environ if "KEY" in name or "TOKEN" in name], "Secrets reached Codex"
assert "shell_tool = false" in open("config.toml").read()
threads = 0
logins = 0


def log(text):
    with open("log", "a") as file:
        file.write(text + "\n")


def send(**message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


def finish(thread, status, error=None):
    send(method="turn/completed", params={"threadId": thread, "turn": {"id": "turn", "status": status, "error": error}})


def say(thread, item, pieces, **extra):
    for piece in pieces:
        send(method="item/agentMessage/delta", params={"threadId": thread, "turnId": "turn", "itemId": item, "delta": piece})
    send(method="item/completed", params={"threadId": thread, "turnId": "turn",
                                          "item": {"type": "agentMessage", "id": item, "text": "".join(pieces), **extra}})


def turn(params):
    thread, text = params["threadId"], params["input"][-1]["text"]
    for item in params["input"]:
        if item["type"] == "image":
            assert item["url"].startswith("data:image/jpeg;base64,/9j/")
            log("image after " + params["input"][0]["text"])
    assert params["outputSchema"]["required"] == ["message", "operations", "title"]
    log(f"turn {params.get('model')} {params['effort']}")
    errors = {
        "CASE-limit": "usageLimitExceeded",
        "CASE-auth": "unauthorized",
        "CASE-offline": {"responseStreamDisconnected": {"httpStatusCode": None}},
        "CASE-busy": {"httpConnectionFailed": {"httpStatusCode": 503}},
    }
    for case, info in errors.items():
        if case in text:
            return finish(thread, "failed", {"message": "x", "codexErrorInfo": info})
    if "CASE-die" in text:
        os._exit(3)
    if "CASE-hang" in text:
        return send(method="item/agentMessage/delta", params={"threadId": thread, "turnId": "turn", "itemId": "a",
                                                              "delta": '{"message":"Pensando'})
    if "CASE-runaway" in text:
        send(method="item/agentMessage/delta", params={"threadId": thread, "turnId": "turn", "itemId": "a",
                                                       "delta": '{"message":"Polea","operations":[{"type":"create_box","widthMm":1.'})
        for _ in range(100):
            send(method="item/agentMessage/delta", params={"threadId": thread, "turnId": "turn", "itemId": "a", "delta": "00000"})
        return
    if "CASE-ask" in text:
        send(id="ask", method="item/commandExecution/requestApproval", params={"threadId": thread})
        reply = json.loads(sys.stdin.readline())
        assert reply["id"] == "ask" and "error" in reply and "result" not in reply
        log("refused")
    if "CASE-memory" in text:
        assert '"role":"assistant"' in text and "placa anterior" in text
    say(thread, "note", ["Un aviso"], delivery="async")
    answer = '{"message":"Lista la caja ñ","operations":[{"type":"create_box","resultRef":"a","widthMm":1,"lengthMm":2,"heightMm":3}]}'
    # Half a line now and half later: the reader must join them.
    line = json.dumps({"method": "item/agentMessage/delta",
                       "params": {"threadId": thread, "turnId": "turn", "itemId": "a", "delta": answer[:18]}}) + "\n"
    sys.stdout.write(line[:30])
    sys.stdout.flush()
    time.sleep(0.05)
    sys.stdout.write(line[30:])
    sys.stdout.flush()
    time.sleep(0.05)
    say(thread, "a", [answer[18:]])
    send(method="item/completed", params={"threadId": thread, "item": {"type": "agentMessage", "id": "a", "text": answer}})
    finish(thread, "completed")


while line := sys.stdin.readline():
    message = json.loads(line)
    method, params = message.get("method"), message.get("params", {})
    if method == "initialized":
        continue
    result = {}
    after = None
    if method == "account/read":
        signed = os.path.exists(account)
        result = {"account": {"type": "chatgpt", "email": "a@example.com", "planType": "plus"} if signed else None}
    elif method == "account/login/start":
        logins += 1
        login = f"login-{logins}"
        if params == {"type": "chatgptDeviceCode"}:
            result = {**params, "loginId": login, "verificationUrl": "https://example.com/device", "userCode": "ABCD-12345"}
        else:
            assert params == {"type": "chatgpt"}
            result = {**params, "loginId": login, "authUrl": "https://example.com/login"}
        if os.path.exists("allow"):
            open(account, "w").close()
            after = lambda: send(method="account/login/completed", params={"loginId": login, "success": True})
    elif method == "account/login/cancel":
        log("cancelled " + params["loginId"])
    elif method == "model/list":
        efforts = [{"reasoningEffort": level, "description": ""} for level in ("low", "high", "ultra")]
        result = {"data": [{"id": "a", "model": "gpt-a", "displayName": "GPT A", "hidden": False, "supportedReasoningEfforts": efforts},
                           {"id": "b", "model": "gpt-b", "displayName": "GPT B", "hidden": True, "supportedReasoningEfforts": []}]}
    elif method == "account/logout":
        os.path.exists(account) and os.remove(account)
    elif method == "thread/start":
        assert params["environments"] == [] and params["ephemeral"] and params["sandbox"] == "read-only"
        assert params["approvalPolicy"] == "never" and len(params["baseInstructions"]) > 100
        threads += 1
        result = {"thread": {"id": f"thread-{threads}"}}
    elif method == "turn/start":
        result = {"turn": {"id": "turn"}}
        after = lambda: turn(params)
    elif method == "turn/interrupt":
        assert params["turnId"] == "turn"
        log("interrupted")
        after = lambda: finish(params["threadId"], "interrupted")
    send(id=message["id"], result=result)
    if after:
        after()
log("closed")
