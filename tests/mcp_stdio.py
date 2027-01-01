"""Exercise the negotiated stdio protocol and the running app test session."""
import json
import os
import select
import subprocess
import sys

helper = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
def send(message):
    helper.stdin.write(json.dumps({"jsonrpc": "2.0", **message}).encode() + b"\n")
    helper.stdin.flush()

def call(method, params, request_id):
    send({"method": method, "params": params, "id": request_id})
    assert select.select([helper.stdout], [], [], 15)[0], f"Timed out: {method}"
    reply = json.loads(helper.stdout.readline())
    assert reply["id"] == request_id and "error" not in reply, reply
    return reply["result"]

try:
    handshake = call("initialize", {"protocolVersion": "2025-11-25",
                     "capabilities": {}, "clientInfo": {"name": "otriform-check", "version": "1"}}, 1)
    assert handshake["protocolVersion"] == "2025-11-25", handshake
    send({"method": "notifications/initialized"})
    listing = call("tools/list", {}, 2)
    assert {"echo", "get_document_summary", "propose_design"} <= {tool["name"] for tool in listing["tools"]}
    echo = call("tools/call", {"name": "echo", "arguments": {"message": "placa"}}, 3)
    assert echo["content"][0]["text"] == "placa", echo
    summary = call("tools/call", {"name": "get_document_summary", "arguments": {}}, 4)
    assert not summary.get("isError"), summary
    state = json.loads(summary["content"][0]["text"])
    assert state["units"] == "mm" and state["revision"] == 0, state
    design = next(t for t in listing["tools"] if t["name"] == "propose_design")
    variants = design["inputSchema"]["properties"]["operations"]["items"]["oneOf"]
    schema = {name: v for v in variants for name in v["properties"]["type"]["enum"]}
    edits = [
        dict(type="set_variables", variables="ancho=60 mm"),
        dict(type="create_box", name="Placa", resultRef="p", widthMm=1, lengthMm=40, heightMm=10),
        dict(type="set_formula", target="p", parameter="width", expression="ancho"),
        dict(type="create_configuration", name="Normal"),
        dict(type="create_configuration", name="Grande"),
        dict(type="set_variables", variables="ancho=90 mm"),
        dict(type="rename_configuration", name="Larga"),
        dict(type="set_suppressed", target="p", suppressed=True),
        dict(type="activate_configuration", name="Normal"),
        dict(type="delete_configuration", name="Larga", replacement=""),
    ]
    for op in edits:
        variant = schema[op["type"]]
        assert set(variant["required"]) <= op.keys() <= variant["properties"].keys(), op
    document = state["documentId"]
    request = dict(documentId=document, baseRevision=0, operations=edits, requestId=f"config-{os.getpid()}")
    proposal = call("tools/call", {"name": "propose_design", "arguments": request}, 5)
    assert not proposal.get("isError"), proposal
    plan = json.loads(proposal["content"][0]["text"])
    assert plan["status"] == "pending_approval" and abs(plan["measurements"][0]["volumeMm3"] - 24000) < 0.01, plan
    result = call("tools/call", {"name": "discard_plan", "arguments": dict(documentId=document, planId=plan["planId"])}, 6)
    assert json.loads(result["content"][0]["text"])["status"] == "discarded", result
    summary = call("tools/call", {"name": "get_document_summary", "arguments": {}}, 7)
    assert json.loads(summary["content"][0]["text"])["revision"] == 0, summary
    details = [dict(type="create_box", name="Placa", resultRef="p", widthMm=60, lengthMm=40, heightMm=10),
               dict(type="asymmetric_chamfer", target="p", edgeNumber=1, faceNumber=1, distanceMm=2, distance2Mm=4,
                    resultRef="c", name="Placa"),
               dict(type="create_box", name="Molde", resultRef="q", widthMm=60, lengthMm=40, heightMm=10),
               dict(type="draft_faces", target="q", neutralFaceNumber=5, faceNumbers=[1, 2, 3, 4], angleDegrees=3,
                    inward=True, resultRef="d", name="Molde"),
               dict(type="create_box", name="Base", resultRef="b", widthMm=60, lengthMm=40, heightMm=5),
               dict(type="create_path", name="Trazado", resultRef="t", plane="XY", pointsMm=[[-20, 0], [20, 0]], arcsDegrees=[0]),
               dict(type="rib", target="b", tool="t", faceNumber=6, thicknessMm=2, side="center", reversed=False, heightMm=10,
                    resultRef="r", name="Base"),
               dict(type="create_box", name="Brida", resultRef="f", widthMm=100, lengthMm=60, heightMm=10),
               dict(type="through_hole", target="f", xMm=20, yMm=30, diameterMm=6, axis="+Z", resultRef="h", name="Brida"),
               dict(type="linear_feature_pattern", target="h", count=4, axis="X", distanceMm=20, resultRef="l", name="Brida"),
               dict(type="create_sketch", name="Seccion", resultRef="se", plane="YZ", profile="circle", xMm=0, yMm=0, radiusMm=2),
               dict(type="create_path", name="Eje", resultRef="ej", plane="XY", pointsMm=[[0, 0], [50, 0]], arcsDegrees=[]),
               dict(type="profile_sweep", target="se", tool="ej", offsetMm=0, resultRef="sw", name="Conducto"),
               dict(type="create_sketch", name="Boca", resultRef="bo", plane="XY", profile="circle", xMm=0, yMm=0, radiusMm=5),
               dict(type="guided_loft", sectionIds=["bo", "bo"], offsetsMm=[0, 10], guideIds=[], resultRef="tr", name="Tolva")]
    for op in details:
        assert op.keys() == schema[op["type"]]["properties"].keys(), op
    assert set(schema["variable_fillet"]["required"]) == {"type", "target", "resultRef", "name", "edgeNumber", "startMm",
                                                          "radiusMm", "endRadiusMm"} - {"resultRef"}, schema["variable_fillet"]
    request.update(requestId=f"details-{os.getpid()}", operations=details)
    proposal = call("tools/call", {"name": "propose_design", "arguments": request}, 20)
    assert not proposal.get("isError"), proposal
    plan = json.loads(proposal["content"][0]["text"])
    volumes = sorted(item["volumeMm3"] for item in plan["measurements"])
    assert all(abs(a - b) < 0.01 for a, b in zip(volumes, [628.3185, 785.3982, 12800, 23479.5843, 23960, 58869.0266])), plan
    result = call("tools/call", {"name": "discard_plan", "arguments": dict(documentId=document, planId=plan["planId"])}, 21)
    assert json.loads(result["content"][0]["text"])["status"] == "discarded", result
    request.update(baseRevision=-1, requestId="stale", operations=[
        dict(type="press_face", target=document, faceNumber=6, distanceMm=1, name="Cara")])
    stale = call("tools/call", {"name": "propose_design", "arguments": request}, 8)
    assert stale.get("isError") and "STALE_REVISION" in stale["content"][0]["text"], stale
    print("MCP variables, formulas, suppression, configurations, preview, discard and stale face passed.")
    print("MCP stdio handshake, discovery, echo and authenticated Unix IPC passed.")
finally:
    helper.stdin.close()
    try:
        helper.wait(timeout=5)
    except subprocess.TimeoutExpired:
        helper.kill()
        helper.wait()

if os.environ.get("OTRIFORM_TEST_CODEX") == "1":
    subprocess.run([sys.executable, "tests/codex_mcp.py", sys.argv[1]], check=True, timeout=60)

# Repeat without variables: the helper must find the session saved by the app.
if "OTRIFORM_SOCKET" in os.environ:
    env = {k: v for k, v in os.environ.items() if k not in ("OTRIFORM_SOCKET", "OTRIFORM_TOKEN", "OTRIFORM_TEST_CODEX")}
    subprocess.run([sys.executable, __file__, sys.argv[1]], env=env, check=True, timeout=60)
