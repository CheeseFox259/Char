#!/usr/bin/env python3
"""Development fixture only: no native Agent, real approval or message."""
import datetime
import json
import os
import sys
import time

config = json.loads(os.environ.get("CHAR_PLUGIN_CONFIG", "{}"))
current = None
receipt = None
started = False
last_visited = None


def emit(value):
    print(json.dumps(value, ensure_ascii=False), flush=True)


def publish(kind):
    global current
    timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
    text = kind == "shortReply"
    current = {
        "workEnd": os.environ["CHAR_WORK_END"], "nativeID": "fixture-root",
        "requestID": "development-" + str(time.time_ns()), "revision": "1", "stoppedAt": timestamp,
        "kind": kind, "title": "Development fixture — no native Agent",
        "detail": "echo harmless\nThis does not run a command." if kind == "approval" else "A disposable question for native Char window verification.",
        "questions": [{"id": "answer", "prompt": "Choose a simulated decision" if kind == "approval" else "Choose test values",
                       "options": [] if text else [
                           {"id": "first", "title": "Allow once" if kind == "approval" else "Alpha", "detail": "Development value"},
                           {"id": "second", "title": "Deny" if kind == "approval" else "Beta", "detail": "Development value"}],
                       "multiple": kind == "questionnaire", "required": True, "allowsText": text, "defaults": []}],
    }
    if kind == "questionnaire" and config.get("supplement") == "true":
        current["questions"][0].update(multiple=False, allowsSupplement=True, defaults=["first"])
    elif kind == "questionnaire":
        current["questions"][0]["defaults"] = ["first"]
        current["questions"].append({"id": "context", "prompt": "Optional explanation", "options": [], "multiple": False,
                                     "required": False, "allowsText": True, "defaults": []})
    if config.get("oversized") == "true":
        current["detail"] = "A full request that belongs in the native Agent.\n" * 160
    emit({"version": 1, "event": {"workEnd": current["workEnd"], "nativeID": current["nativeID"], "timestamp": timestamp,
                                  "state": "stopped", "reason": "approval" if kind == "approval" else "question"}})
    emit({"version": 1, "feedback": current})


def matches(params):
    return current is not None and all(current[key] == params.get(key) for key in ["nativeID", "requestID", "revision"])


def result(params, status):
    return {"status": status, "requestID": params.get("requestID"), "revision": params.get("revision"), "submissionID": params.get("submissionID")}


def respond(request):
    global started, current, receipt, last_visited
    params = request.get("params") or {}
    method = request.get("method")
    if method == "hello":
        return {"protocolVersion": 1, "extensions": ["interaction-v1"], "feedbackKinds": ["approval", "questionnaire", "shortReply"]}
    if method == "inspect":
        return {"status": "ready", "detail": "Development fixture only; native client capability is not tested.", "lastVisited": last_visited}
    if method == "start":
        if not started:
            started = True
            receipt = None
            publish(config.get("kind", "approval"))
        return {}
    if method == "stop":
        started = False
        current = None
        receipt = None
        return {}
    if method == "visit":
        last_visited = params.get("nativeID")
        return {"outcome": "fallback"}  # The production host independently verifies the foreground app.
    if method == "feedback.check":
        return {"valid": matches(params) and receipt is None, "requestID": params.get("requestID"), "revision": params.get("revision")}
    if method == "feedback.submit":
        if not matches(params) or receipt is not None:
            return result(params, "expired")
        if config.get("verifySmokeAnswers") == "true":
            answer = (params.get("answers") or {}).get("answer") or {}
            correct = answer.get("text") == "Disposable native window test" if current["kind"] == "shortReply" else answer.get("selected") == (["first", "second"] if current["kind"] == "questionnaire" else ["first"])
            if config.get("supplement") == "true":
                correct = answer.get("selected") == ["second"] and answer.get("text") == "because calm"
            if not correct:
                return result(params, "rejected")
        receipt = result(params, config.get("result", "accepted"))
        return receipt
    if method == "feedback.result":
        return receipt if receipt is not None and receipt["submissionID"] == params.get("submissionID") else result(params, "unknown")
    raise ValueError("Unsupported development method")


while True:
    line = sys.stdin.buffer.readline(1024 * 1024 + 1)
    if not line:
        break
    request = None
    try:
        if len(line) > 1024 * 1024 or not line.endswith(b"\n"):
            raise ValueError("Invalid development frame")
        request = json.loads(line)
        emit({"version": 1, "id": request["id"], "result": respond(request)})
    except (ValueError, KeyError, TypeError):
        if isinstance(request, dict) and "id" in request:
            emit({"version": 1, "id": request["id"], "error": "Development adapter rejected request"})
