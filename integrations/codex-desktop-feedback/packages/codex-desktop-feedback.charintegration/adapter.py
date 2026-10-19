#!/usr/bin/env python3
"""Char protocol entry point. Observes existing Desktop-owned local sessions."""
from contextlib import closing
import datetime
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import re
import sys
import threading
import time
import uuid

from transport import DesktopConnection, VALUE_LIMIT
import async_questions
import permissions
import file_approvals
import command_approvals

CONFIG = json.loads(os.environ.get("CHAR_PLUGIN_CONFIG", "{}"))
WORK_END = os.environ.get("CHAR_WORK_END", "codexDesktop")
HOME_ROOT = Path.home() / ".codex"
if not (Path(__file__).resolve().parent/'char_adapter_runtime.py').is_file():
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]/'native'))
from char_adapter_runtime import ProtocolOutput, serve
emit = ProtocolOutput()


def stamp():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def patch(state, change):
    """Apply native Immer changes only to retained metadata and requests."""
    for operation in change:
        path = operation.get("path", [])
        if not path or path[0] not in {"requests", "cwd", "title", "updatedAt", "threadRuntimeStatus", "parentThreadId"}: continue
        target = state
        for part in path[:-1]: target = target[part]
        key = path[-1]; action = operation["op"]
        if isinstance(target, list):
            if action == "add": target.insert(key, operation["value"])
            elif action == "remove": target.pop(key)
            else: target[key] = operation["value"]
        elif action == "remove": target.pop(key, None)
        else: target[key] = operation["value"]


class Adapter:
    def __init__(self):
        self.connection = None; self.active = False; self.stopping = threading.Event()
        self.condition = threading.Condition(threading.RLock()); self.connect_lock = threading.Lock()
        self.states = {}; self.following = set(); self.records = {}; self.snapshots = {}; self.check_locks = {}
        self.submissions = {}; self.attempted = set()
        self.observed = {}; self.probed = {}; self.stop_times = {}; self.stop_contexts = {}

    def lost(self, connection):
        with self.condition:
            if self.connection is not connection: return
            for state in self.states.values(): state["fresh"] = False
            self.condition.notify_all()

    def connect(self, deadline):
        with self.connect_lock:
            if self.connection and self.connection.connected: return
            connection = DesktopConnection(CONFIG.get("socketPath", str(HOME_ROOT / "ipc/ipc.sock")), lambda frame: self.native_frame(frame, connection), lambda: self.lost(connection))
            connection.connect(deadline); self.connection = connection

    def native_frame(self, frame, connection):
        if self.connection is not connection: return
        if frame.get("method") != "thread-stream-state-changed": return
        params = frame.get("params", {}); thread = params.get("conversationId")
        if params.get("hostId") != "local" or frame.get("version") != 11 or thread not in self.following: return
        change = params.get("change", {}); owner = frame.get("sourceClientId")
        with self.condition:
            try:
                if change.get("type") == "snapshot":
                    state = change["conversationState"]
                    if state.get("id") != thread or not isinstance(state.get("requests"), list): raise ValueError()
                    state.update(owner=owner, revision=change["revision"], fresh=True)
                    self.states[thread] = state; self.snapshots[thread] = self.snapshots.get(thread, 0)+1
                else:
                    state = self.states[thread]
                    if not state["fresh"] or state["owner"] != owner or state["revision"] != change["baseRevision"]:
                        state["fresh"] = False; self.connection.follow(thread); return
                    patch(state, change["patches"])
                    self.patch_receipts(state, change["patches"])
                    self.patch_history(state, change["patches"])
                    state["revision"] = change["revision"]
                self.trim_history(thread, state)
                self.enforce_cache_budget(state)
                requests = self.pending_requests(state)
                encoded = [canonical(request) for request in requests]
                for submission in self.submissions.values():
                    if submission["identity"]["nativeID"] == thread and (state.get("projectionOverflow") or any(
                            request.get("id") != submission["nativeRequestID"] or
                            hashlib.sha256(data).hexdigest() != submission["nativeRevision"]
                            for request, data in zip(requests, encoded))):
                        submission["otherPending"] = True
                if self.active: self.publish(thread, state, requests, encoded)
                self.trim_receipts(thread, state)
                self.trim_history(thread, state)
            except (ValueError, KeyError, TypeError, IndexError):
                if thread in self.states: self.states[thread]["fresh"] = False
            self.condition.notify_all()

    @staticmethod
    def enforce_cache_budget(state):
        if len(json.dumps(state, ensure_ascii=False, separators=(",", ":")).encode()) <= VALUE_LIMIT: return
        methods = {request.get("method") for request in state.get("requests", [])}
        reason = "approval" if methods.intersection({"item/commandExecution/requestApproval", "item/fileChange/requestApproval", "item/permissions/requestApproval"}) else "question"
        # Drop the whole actionable projection, never truncate a questionnaire.
        # A bounded fresh snapshot can recover it; idle clears this occurrence.
        for key in list(state):
            if key not in {"id", "owner", "revision", "fresh", "threadRuntimeStatus", "parentThreadId"}: state.pop(key)
        state.update(requests=[], projectionOverflow=True, overflowReason=reason)

    @staticmethod
    def pending_requests(state):
        if state.get("projectionOverflow"): return []
        return state.get("requests", []) + async_questions.pending(state)

    @staticmethod
    def patch_history(state, operations):
        if state.get("projectionOverflow"): return
        for operation in operations:
            path = operation.get("path", [])
            if not path or path[0] != "turnHistory": continue
            if "value" not in operation and operation.get("op") != "remove": continue
            # Ignored text/tool patches must not create placeholder history.
            if len(path) > 6 and path[6] not in {"questions", "input", "content", "id", "type", "status", "clientUserMessageId", "requestId", "turnId", "completed", "response", "changes"}: continue
            target = state
            for key in path[:-1]:
                if isinstance(target, dict): target = target.setdefault(key, {})
                elif isinstance(target, list): target = target[key]
                else: raise ValueError("Invalid history patch")
            key = path[-1]; action = operation["op"]
            if isinstance(target, list):
                if action == "add": target.insert(key, operation["value"])
                elif action == "remove": target.pop(key)
                else: target[key] = operation["value"]
            else:
                if action == "remove": target.pop(key, None)
                # Sparse item indices retain their native position when a
                # preceding item is inserted or deleted.
                if isinstance(key, int) and action in {"add", "remove"}:
                    for index in sorted([index for index in target if isinstance(index, int) and (index > key or index == key and action == "add")], reverse=action == "add"):
                        target[index+(1 if action == "add" else -1)] = target.pop(index)
                if action != "remove": target[key] = operation["value"]

    @staticmethod
    def sparse_receipts(value):
        if isinstance(value, list):
            return {index: Adapter.sparse_receipts(item) for index, item in enumerate(value)
                    if isinstance(item, dict) and (item.get("type") in {"userInputResponse", "permissionRequest"} or item.get("items"))}
        if isinstance(value, dict):
            return {key: Adapter.sparse_receipts(item) if key == "items" else item for key, item in value.items()}
        return value

    @staticmethod
    def patch_receipts(state, operations):
        for operation in operations:
            path = operation.get("path", [])
            if not path or path[0] != "turns" or operation.get("op") not in {"add", "replace", "remove"}: continue
            if "value" not in operation and operation["op"] != "remove": continue
            if not {"answers", "response"}.intersection(path) and isinstance(path[-1], str) and path[-1] not in {"type", "requestId", "turnId", "completed", "items", "turns"}: continue
            target = state
            for key in path[:-1]:
                if not isinstance(target, dict): break
                target = target.setdefault(key, {})
            else:
                if not isinstance(target, dict): continue
                key = path[-1]
                if operation["op"] == "remove": target.pop(key, None)
                else: target[key] = Adapter.sparse_receipts(operation["value"])

    @staticmethod
    def receipt_matches(state, native, expected):
        def visit(value):
            if isinstance(value, dict):
                if value.get("type") == "userInputResponse" and value.get("requestId") == native["id"] and value.get("turnId") == native["params"]["turnId"]:
                    return value.get("completed") is True and value.get("answers") == expected
                return any(visit(child) for child in value.values())
            return isinstance(value, list) and any(visit(child) for child in value)
        return visit(state.get("turns", {}))

    def trim_receipts(self, thread, state):
        # Keep pending placeholders and in-flight/unknown receipts only. History
        # text is never projected; completed answers are not a session archive.
        needed = {request.get("id") for request in state.get("requests", [])}
        needed.update(value["nativeRequestID"] for value in self.submissions.values()
                      if value["identity"]["nativeID"] == thread and value["result"]["status"] == "unknown")
        turns = state.get("turns", {})
        for turn_index, turn in list(turns.items()):
            items = turn.get("items", {})
            for item_index, item in list(items.items()):
                if item.get("requestId") not in needed: items.pop(item_index)
            if not items: turns.pop(turn_index)

    def trim_history(self, thread, state):
        entities = ((state.get("turnHistory") or {}).get("history") or {}).get("entitiesByKey", {})
        needed = {value["nativeTurnID"] for value in self.submissions.values()
                  if value["identity"]["nativeID"] == thread and value["result"]["status"] == "unknown"}
        for key, turn in list(entities.items()):
            if turn.get("status") != "inProgress" and turn.get("turnId") not in needed: entities.pop(key)
            else:
                for item in turn.get("items", {}).values():
                    if item.get("type") == "permissionRequest" and item.get("completed") is True and not any(
                            value["identity"]["nativeID"] == thread and value["nativeTurnID"] == item.get("turnId") and
                            value["nativeRequestID"] == item.get("requestId") and value["result"]["status"] == "unknown"
                            for value in self.submissions.values()):
                        # Retain the completed identity to reject a stale form,
                        # but discard grants when no receipt is being verified.
                        item.pop("response", None)

    @staticmethod
    def question_form(params):
        questions = []
        for question in params.get("questions", []):
            if question.get("isSecret"): return None
            options = question.get("options") or []
            questions.append({"id": question["id"], "prompt": question["question"],
                              "options": [{"id": str(index), "title": option["label"], "detail": option["description"]}
                                          for index, option in enumerate(options)], "multiple": False, "required": True,
                              "allowsText": bool(question.get("isOther") or not options), "defaults": []})
        if not questions or len(questions) > 32 or any(len(q["options"]) > 64 for q in questions): return None
        return {"kind": "shortReply" if len(questions) == 1 and not questions[0]["options"] else "questionnaire",
                "title": " / ".join(q["header"] for q in params["questions"] if q["header"].strip()) or "Codex 提问",
                "detail": "", "questions": questions}

    def publish(self, thread, state, requests=None, encoded=None):
        if state.get("parentThreadId"):
            for identity, record in list(self.records.items()):
                if record["feedback"]["nativeID"] == thread: self.records.pop(identity)
            return
        current = set()
        if requests is None: requests = self.pending_requests(state)
        if encoded is None: encoded = [canonical(request) for request in requests]
        pending_reason = state.get("overflowReason") if state.get("projectionOverflow") and state.get("threadRuntimeStatus", {}).get("type") == "active" else None
        if requests:
            methods = {request.get("method") for request in requests}
            if methods.intersection({"item/commandExecution/requestApproval", "item/fileChange/requestApproval", "item/permissions/requestApproval"}): pending_reason = "approval"
            elif methods.intersection({"item/tool/requestUserInput", "item/tool/requestOptionPicker", "mcpServer/elicitation/request", async_questions.METHOD}): pending_reason = "question"
        status = state.get("threadRuntimeStatus") or {}
        activity = "stopped:"+pending_reason if pending_reason else "running" if status.get("type") == "active" else "idle"
        previous = self.observed.get(thread)
        pending = [data for request, data in zip(requests, encoded) if
                   (pending_reason == "approval" and request.get("method") in {"item/commandExecution/requestApproval", "item/fileChange/requestApproval", "item/permissions/requestApproval"}) or
                   (pending_reason == "question" and request.get("method") in {"item/tool/requestUserInput", "item/tool/requestOptionPicker", "mcpServer/elicitation/request", async_questions.METHOD})]
        context = "projection-overflow" if state.get("projectionOverflow") and pending_reason else hashlib.sha256(b"[" + b",".join(pending) + b"]").hexdigest() if pending_reason else activity
        if activity != previous or context != self.stop_contexts.get(thread):
            self.observed[thread] = activity
            self.stop_contexts[thread] = context
            # The host keeps one occurrence throughout a continuous stop, even
            # when the native reason/request changes. Do not invent a resume.
            if pending_reason and not (previous or "").startswith("stopped:"): self.stop_times[thread] = stamp()
            if pending_reason or activity == "running":
                emit({"version": 1, "event": {"workEnd": WORK_END, "nativeID": thread, "timestamp": self.stop_times[thread] if pending_reason else stamp(),
                      "state": "stopped" if pending_reason else "running", **({"reason": pending_reason} if pending_reason else {}),
                      "target": {"sessionName": state.get("title", ""), "projectPath": state.get("cwd", "")}}})
            elif (previous == "running" or (previous or "").startswith("stopped:")) and status.get("type") == "idle":
                emit({"version": 1, "event": {"workEnd": WORK_END, "nativeID": thread, "timestamp": stamp(),
                      "state": "stopped", "reason": "turnEnded",
                      "target": {"sessionName": state.get("title", ""), "projectPath": state.get("cwd", "")}}})
            elif status.get("type") == "notLoaded" and previous is not None:
                emit({"version": 1, "event": {"workEnd": WORK_END, "nativeID": thread, "timestamp": stamp(), "state": "closed"}})
        for native, native_bytes in zip(requests[:64], encoded[:64]):
            # Multiple independent pending requests cannot share one actionable
            # stop/receipt. Keep the whole session in the native client instead.
            if len(requests) != 1: break
            is_permission = native.get("method") == permissions.METHOD
            is_command = native.get("method") == command_approvals.METHOD
            is_file = native.get("method") == file_approvals.METHOD
            if native.get("method") not in {"item/tool/requestUserInput", async_questions.METHOD, permissions.METHOD, command_approvals.METHOD, file_approvals.METHOD}: continue
            params = native.get("params", {})
            if params.get("threadId") != thread or not params.get("turnId") or not params.get("itemId"): continue
            if is_permission and (native.get("completed") is True or type(native.get("id")) not in {str, int} or permissions.receipt_matches(state, native)): continue
            # Approval callback IDs may be reused by a different chat/turn.
            identity = "desktop:"+state["owner"]+":"+(hashlib.sha256(json.dumps([thread, params["turnId"], params["itemId"], native.get("id")]).encode()).hexdigest() if is_permission or is_command or is_file else str(native.get("id")))
            form = file_approvals.form(native, state) if is_file else command_approvals.form(native) if is_command else permissions.form(native) if is_permission else self.question_form(params)
            if form is None: continue
            revision = hashlib.sha256(b'{"form":' + canonical(form) + b',"native":' + native_bytes + b'}').hexdigest()
            old = self.records.get(identity)
            if old and old["feedback"]["revision"] == revision:
                current.add(identity); continue
            feedback = {"workEnd": WORK_END, "nativeID": thread, "requestID": identity, "revision": revision,
                        "stoppedAt": self.stop_times[thread], **form}
            if len(json.dumps(feedback).encode()) > 262144 or len(self.records) >= 64 and identity not in self.records: continue
            current.add(identity)
            self.records[identity] = {"native": native, "nativeRevision": hashlib.sha256(native_bytes).hexdigest(), "owner": state["owner"], "feedback": feedback}
            emit({"version": 1, "feedback": feedback})
        for identity, record in list(self.records.items()):
            if record["feedback"]["nativeID"] == thread and identity not in current: self.records.pop(identity)
        if status.get("type") in {"idle", "notLoaded"}:
            state.pop("projectionOverflow", None); state.pop("overflowReason", None)

    def discover(self):
        explicit = CONFIG.get("conversationIDs")
        if explicit: return dict.fromkeys([value.strip() for value in explicit.split(",") if value.strip()][:64], 0)
        root = Path(CONFIG.get("codexRoot", str(HOME_ROOT)))
        database = max(root.glob("state_*.sqlite"), key=lambda path: path.stat().st_mtime, default=None)
        if database is None: return {}
        with closing(sqlite3.connect(database.as_uri()+"?mode=ro", uri=True, timeout=.2)) as connection:
            return dict(connection.execute("SELECT id, updated_at FROM threads WHERE archived=0 AND originator='Codex Desktop' AND source='vscode' ORDER BY updated_at DESC LIMIT 64"))

    def discover_loop(self, stopping):
        while not stopping.is_set():
            try:
                if not self.connection or not self.connection.connected:
                    self.connect(time.monotonic()+2)
                    with self.condition:
                        self.following.clear(); self.states.clear(); self.snapshots.clear(); self.records.clear(); self.probed.clear()
                versions = self.discover(); candidates = set(versions)
                with self.condition:
                    if stopping.is_set() or stopping is not self.stopping: return
                    retired = {thread for thread in self.following if thread not in candidates or
                               (not CONFIG.get("conversationIDs") and self.states.get(thread, {}).get("threadRuntimeStatus", {}).get("type") == "notLoaded"
                                and not self.states.get(thread, {}).get("requests"))}
                    for thread in retired:
                        self.connection.follow(thread, False); self.states.pop(thread, None); self.snapshots.pop(thread, None)
                        self.check_locks.pop(thread, None); self.following.discard(thread)
                        for identity, record in list(self.records.items()):
                            if record["feedback"]["nativeID"] == thread: self.records.pop(identity)
                    for mapping in [self.probed, self.observed, self.stop_times, self.stop_contexts]:
                        for thread in set(mapping)-candidates: mapping.pop(thread, None)
                    new = candidates-self.following
                for thread in new:
                    if stopping.is_set(): return
                    now = time.monotonic()
                    probed, version = self.probed.get(thread, (-10, None))
                    if version == versions[thread] and now-probed < 10: continue
                    self.probed[thread] = (now, versions[thread])
                    if not CONFIG.get("conversationIDs"):
                        try:
                            response = self.connection.request("thread-owner-discovery", {"hostId": "local", "conversationId": thread}, now+.3)
                            if response.get("resultType") != "success": continue
                        except (OSError, ValueError, TimeoutError): continue
                    with self.condition:
                        if stopping.is_set() or stopping is not self.stopping: return
                        self.following.add(thread)
                    self.connection.follow(thread)
            except (OSError, ValueError, TimeoutError, sqlite3.Error): pass
            stopping.wait(5)

    def fresh(self, thread, deadline):
        with self.condition: lock = self.check_locks.setdefault(thread, threading.Lock())
        if not lock.acquire(timeout=max(0, deadline-time.monotonic())): raise TimeoutError()
        try:
            with self.condition:
                if thread not in self.following or not self.connection.connected: raise OSError("Desktop unavailable")
                sequence = self.snapshots.get(thread, 0); self.connection.follow(thread)
                while self.snapshots.get(thread, 0) <= sequence:
                    remaining = deadline-time.monotonic()
                    if remaining <= 0: raise TimeoutError()
                    if not self.connection.connected: raise OSError("Desktop unavailable")
                    self.condition.wait(remaining)
                if not self.states[thread].get("fresh") or not self.connection.connected: raise OSError("Desktop unavailable")
                return self.states[thread]
        finally: lock.release()

    def handle(self, method, params, deadline):
        if method == "hello": return {"protocolVersion": 1, "extensions": ["interaction-v1"], "feedbackKinds": ["questionnaire", "shortReply", "approval"]}
        if method == "inspect":
            try: self.connect(deadline)
            except (OSError, ValueError, TimeoutError): return {"status": "unavailable", "detail": "Codex Desktop local coordination channel unavailable."}
            return {"status": "ready", "detail": "Native Desktop questions, local request approvals and chat links."}
        if method == "start":
            self.connect(deadline)
            if not self.active:
                self.active = True; self.stopping = threading.Event()
                threading.Thread(target=self.discover_loop, args=(self.stopping,), daemon=True).start()
            return {}
        if method == "stop": self.stop(deadline); return {}
        if method == "visit":
            thread = params.get("nativeID", "")
            if not isinstance(thread, str) or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", thread):
                return {"outcome": "unavailable"}
            self.fresh(thread, deadline)
            with self.condition:
                if not self.states.get(thread, {}).get("fresh") or self.states[thread].get("parentThreadId"): return {"outcome": "unavailable"}
            try:
                subprocess.run(["/usr/bin/open", "-b", "com.openai.codex", "codex://threads/"+thread],
                    check=True, timeout=max(.001, deadline-time.monotonic()), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except (OSError, subprocess.SubprocessError): return {"outcome": "unavailable"}
            # The route names the exact chat; IPC does not prove keyboard focus.
            return {"outcome": "fallback", "nativeID": thread}
        if method == "feedback.check":
            self.fresh(params["nativeID"], deadline)
            with self.condition:
                record = self.records.get(params["requestID"])
                state = self.states.get(params["nativeID"], {})
                if not state.get("fresh") or not self.connection.connected: raise OSError("Desktop unavailable")
                valid = record is not None and record["feedback"]["nativeID"] == params["nativeID"] and record["feedback"]["revision"] == params["revision"]
            if valid and record["native"]["method"] in {command_approvals.METHOD, file_approvals.METHOD}:
                valid = self.command_watermark(record, deadline) is not None
                if valid: self.fresh(params["nativeID"], deadline)
                with self.condition:
                    valid = valid and self.records.get(params["requestID"]) is record and self.states.get(params["nativeID"], {}).get("fresh", False)
            return {"valid": valid, "requestID": params["requestID"], "revision": params["revision"]}
        if method == "feedback.submit": return self.submit(params, deadline)
        if method == "feedback.result":
            with self.condition:
                submission = self.submissions.get(params.get("submissionID"))
                return submission["result"] if submission and all(submission["identity"].get(key) == params.get(key) for key in ["nativeID", "requestID", "revision"]) else self.result(params, "unknown")
        raise ValueError("Unsupported method")

    @staticmethod
    def result(params, status):
        return {"status": status, "requestID": params.get("requestID"), "revision": params.get("revision"), "submissionID": params.get("submissionID")}

    def command_watermark(self, record, deadline):
        # Supported native command request IDs are integers. A unique string
        # probe cannot approve one; it maps this exact owner's live logger.
        marker = "char-approval-anchor-"+str(uuid.uuid4())
        response = self.connection.request(file_approvals.SUBMIT_METHOD if record["native"]["method"] == file_approvals.METHOD else command_approvals.SUBMIT_METHOD, {
            "conversationId": record["feedback"]["nativeID"], "requestId": marker,
            "decision": "cancel"}, deadline, target=record["owner"])
        if response.get("resultType") != "success" or response.get("handledByClientId") != record["owner"] or response.get("result", {}).get("ok") is not True: return None
        while time.monotonic() < deadline:
            watermark = command_approvals.prepare(record["native"], CONFIG, deadline, marker)
            if watermark is not None: return watermark
            self.stopping.wait(max(0, min(.05, deadline-time.monotonic())))
        return None

    @staticmethod
    def answers(record, supplied):
        if not isinstance(supplied, dict): raise ValueError("Invalid answer")
        questions = record["feedback"]["questions"]
        if set(supplied) != {q["id"] for q in questions}: raise ValueError("Unknown question")
        result = {}
        for question in questions:
            answer = supplied[question["id"]]; selected = answer.get("selected", []); text = answer.get("text") or ""
            if not isinstance(selected, list) or len(selected) > 1 or not isinstance(text, str) or len(text.encode()) > 32768:
                raise ValueError("Invalid answer")
            if text.strip() and not question["allowsText"]: raise ValueError("Custom answers not allowed")
            if selected and text.strip(): raise ValueError("Choose one option or a custom answer")
            options = {option["id"]: option["title"] for option in question["options"]}
            if any(key not in options for key in selected): raise ValueError("Unknown option")
            values = [options[key] for key in selected] + ([text] if text.strip() else [])
            if not values: raise ValueError("Missing answer")
            result[question["id"]] = values
        return result

    def submit(self, params, deadline):
        identity = {key: params.get(key) for key in ["nativeID", "requestID", "revision"]}
        payload = hashlib.sha256(json.dumps(params, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        with self.condition:
            old = self.submissions.get(params.get("submissionID"))
            if old: return old["result"] if old["payload"] == payload else self.result(params, "rejected")
        self.fresh(params["nativeID"], deadline)
        with self.condition:
            record = self.records.get(params["requestID"])
            if not record or any(record["feedback"][key] != value for key, value in identity.items()): return self.result(params, "expired")
            state = self.states[params["nativeID"]]
            expected = self.answers(record, params.get("answers"))
            if record["native"]["method"] == permissions.METHOD: expected = permissions.response(record, params["answers"])
        watermark = None
        if record["native"]["method"] in {command_approvals.METHOD, file_approvals.METHOD}:
            expected = file_approvals.decision(record, params["answers"]) if record["native"]["method"] == file_approvals.METHOD else command_approvals.decision(record, params["answers"])
            watermark = self.command_watermark(record, deadline)
            if watermark is None: return self.result(params, "expired")
            self.fresh(params["nativeID"], deadline)
        with self.condition:
            if self.records.get(params["requestID"]) is not record: return self.result(params, "expired")
            attempt = tuple(identity.values())
            if attempt in self.attempted: return self.result(params, "unknown")
            if not isinstance(params.get("submissionID"), str) or not params["submissionID"]: raise ValueError("Missing submission")
            if len(self.submissions) >= 64:
                completed = next((key for key, value in self.submissions.items() if value["result"]["status"] != "unknown"), None)
                if completed is None: return self.result(params, "unknown")
                removed = self.submissions.pop(completed); self.attempted.discard(tuple(removed["identity"].values()))
            self.attempted.add(attempt)
            submission = {"identity": identity, "payload": payload, "nativeRevision": record["nativeRevision"], "nativeRequestID": record["native"]["id"], "nativeTurnID": record["native"]["params"]["turnId"], "otherPending": False, "result": self.result(params, "unknown")}
            self.submissions[params["submissionID"]] = submission
        try:
            is_async = record["native"]["method"] == async_questions.METHOD
            is_permission = record["native"]["method"] == permissions.METHOD
            is_command = record["native"]["method"] in {command_approvals.METHOD, file_approvals.METHOD}
            approval_submit = file_approvals.SUBMIT_METHOD if record["native"]["method"] == file_approvals.METHOD else command_approvals.SUBMIT_METHOD
            if is_command:
                response = self.connection.request(approval_submit, {
                    "conversationId": params["nativeID"], "requestId": record["native"]["id"],
                    "decision": expected}, deadline, target=record["owner"])
                confirmed = response.get("result", {}).get("ok") is True
            elif is_permission:
                response = self.connection.request(permissions.SUBMIT_METHOD, {
                    "conversationId": params["nativeID"], "requestId": record["native"]["id"],
                    "response": expected}, deadline, target=record["owner"])
                confirmed = response.get("result", {}).get("ok") is True
            elif is_async:
                native_params = async_questions.submission(record, expected, params["submissionID"], state)
                response = self.connection.request("thread-follower-steer-turn", native_params, deadline, target=record["owner"])
                confirmed = response.get("result", {}).get("result", {}).get("turnId") == record["native"]["params"]["turnId"]
            else:
                response = self.connection.request("thread-follower-submit-user-input", {
                    "conversationId": params["nativeID"], "requestId": record["native"]["id"],
                    "response": {"answers": {key: {"answers": values} for key, values in expected.items()}}}, deadline, target=record["owner"])
                confirmed = response.get("result", {}).get("ok") is True
            if response.get("resultType") != "success" or response.get("handledByClientId") != record["owner"] or not confirmed:
                return submission["result"]
            if is_command:
                # Owner logs a missing request synchronously before replying.
                # A unique nonexistent ID is a log fence, never an approval:
                # numeric native command IDs cannot equal this UUID string.
                # Seeing it proves prior owner dispatch/no-op logs have arrived.
                watermark["fence"] = "char-approval-receipt-"+str(uuid.uuid4())
                fence = self.connection.request(approval_submit, {
                    "conversationId": params["nativeID"], "requestId": watermark["fence"],
                    "decision": expected}, deadline, target=record["owner"])
                if fence.get("resultType") != "success" or fence.get("handledByClientId") != record["owner"] or fence.get("result", {}).get("ok") is not True:
                    return submission["result"]
            if is_permission or is_command: self.fresh(params["nativeID"], deadline)
            while time.monotonic() < deadline:
                command_receipt = command_approvals.received(watermark, record["native"], expected, deadline) if is_command else False
                with self.condition:
                    state = self.states.get(params["nativeID"], {})
                    if not state.get("fresh") or state.get("owner") != record["owner"]: break
                    if submission["otherPending"]: break
                    absent = all(native.get("id") != record["native"]["id"] for native in self.pending_requests(state))
                    receipt = command_receipt if is_command else permissions.receipt_matches(state, record["native"], expected) if is_permission else async_questions.receipt_matches(state, record["native"], expected, params["submissionID"]) if is_async else self.receipt_matches(state, record["native"], expected)
                    if absent and receipt:
                        submission["result"] = self.result(params, "accepted")
                        self.trim_receipts(params["nativeID"], state); self.trim_history(params["nativeID"], state); break
                    self.condition.wait(max(0, min(.05 if is_command else 3, deadline-time.monotonic())))
        except (OSError, ValueError, TimeoutError): pass
        return submission["result"]

    def stop(self, deadline=None):
        deadline = deadline or time.monotonic()+2.7
        self.active = False; self.stopping.set()
        with self.condition:
            for thread in self.following:
                try: self.connection.follow(thread, False, deadline)
                except (OSError, ValueError, TimeoutError): pass
            self.following.clear(); self.records.clear(); self.states.clear(); self.snapshots.clear(); self.check_locks.clear()
            self.submissions.clear(); self.attempted.clear()
            self.observed.clear(); self.probed.clear(); self.stop_times.clear(); self.stop_contexts.clear()
            self.condition.notify_all()

    def close(self):
        self.stop()
        if self.connection: self.connection.close()


def main():
    adapter = Adapter()
    serve(lambda request, deadline: adapter.handle(request['method'], request.get('params') or {}, deadline),
          adapter.close, emit, error='Codex Desktop request unavailable')


if __name__ == '__main__': main()
