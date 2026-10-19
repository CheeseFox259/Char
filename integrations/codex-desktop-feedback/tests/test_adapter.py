import json
import copy
from contextlib import closing
import os
from pathlib import Path
import queue
import socket
import sqlite3
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
THREAD = "11111111-1111-7111-8111-111111111111"
OWNER = "22222222-2222-4222-8222-222222222222"
CLIENT = "33333333-3333-4333-8333-333333333333"
REQUEST = {"id": 47, "method": "item/tool/requestUserInput", "params": {
    "threadId": THREAD, "turnId": "turn-7", "itemId": "question-9", "isBlocking": True,
    "questions": [{"id": "color", "header": "Color", "question": "Choose a color", "isOther": False,
                   "isSecret": False, "options": [{"label": "Blue", "description": "Cool"},
                                                  {"label": "Red", "description": "Warm"}]}]}}
PERMISSION = {"id": 48, "method": "item/permissions/requestApproval", "params": {
    "threadId": THREAD, "turnId": "turn-7", "itemId": "permissions-9", "cwd": "/disposable/project",
    "startedAtMs": 1791868185000, "reason": "Char harmless native approval",
    "permissions": {"fileSystem": {"read": ["/tmp/char-native-approval-acceptance"]}}}}
COMMAND = {"id": 728, "method": "item/commandExecution/requestApproval", "params": {
    "threadId": THREAD, "turnId": "turn-7", "itemId": "exec-test", "kind": "command",
    "environmentId": "local", "cwd": "/disposable/project", "startedAtMs": 1791890312925,
    "reason": "Char harmless command approval", "command": "/bin/echo char-approval-native-check",
    "availableDecisions": ["accept", {"acceptWithExecpolicyAmendment": {"execpolicy_amendment": ["/bin/echo"]}}, "cancel"]}}


class Broker:
    """Native wire seam; no tests import adapter internals."""
    def __init__(self, path):
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.bind(str(path)); self.socket.listen(1)
        self.frames = queue.Queue(); self.requests = [copy.deepcopy(REQUEST)]; self.revision = 1
        self.connection = None; self.lock = threading.Lock()
        self.submit_count = 0; self.ack_only = False; self.async_receipt_status = "accepted"; self.async_receipt_client = None; self.next_async_question = False
        self.runtime_status = {"type": "active"}; self.history = None; self.permission_receipt = None
        self.permission_response_override = None; self.permission_receipt_turn = "turn-7"
        self.permission_history = False
        self.command_log = path.parent / "2026/10/13/codex-desktop-test-t0-i1-000017-0.log"
        self.command_log.parent.mkdir(parents=True)
        self.command_log.write_text("")
        self.command_receipt = True; self.command_receipt_override = None; self.command_renderer = "1"
        self.command_noop = False; self.command_fence = True; self.command_anchor = True
        self.command_fence_renderer = "1"; self.command_late_receipt = False; self.command_rotate = False
        self.pending_snapshot_before_receipt = False
        self.parent = None; self.wrong_method = False; self.snapshot_delay = 0; self.next_request = None
        self.thread = threading.Thread(target=self.run, daemon=True); self.thread.start()

    def send(self, value):
        body = json.dumps(value).encode()
        with self.lock:
            self.connection.sendall(struct.pack("<I", len(body)) + body)

    def snapshot(self):
        self.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                   "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                       "type": "snapshot", "revision": self.revision, "conversationState": {
                           "id": THREAD, "cwd": "/disposable/project", "title": "Native contract",
                           "parentThreadId": self.parent, "turnHistory": self.history,
                           "updatedAt": "2026-10-12T11:00:00Z", "requests": self.requests, "threadRuntimeStatus": self.runtime_status,
                           "turns": [{"items": [{"type": "agentMessage", "text": "history" * 300000}, {
                               "type": "userInputResponse", "requestId": 47, "turnId": "turn-7", "completed": False, "answers": {}},
                               *([self.permission_receipt] if self.permission_receipt else [])]}]}}}})

    def run(self):
        try:
            self.connection, _ = self.socket.accept()
            stream = self.connection.makefile("rb")
            while True:
                header = stream.read(4)
                if len(header) != 4: break
                size = struct.unpack("<I", header)[0]
                value = json.loads(stream.read(size)); self.frames.put(value)
                if value.get("type") == "request":
                    method = value["method"]
                    result = {"clientId": CLIENT} if method == "initialize" else {"supportsUntrustedAppInput": True}
                    if method == "thread-follower-steer-turn":
                        self.submit_count += 1; self.last_answer = value["params"]
                        # Installed Desktop Fm reads text_elements.length before
                        # forwarding to the execution server; missing is rejected.
                        if any(item.get("type") == "text" and not isinstance(item.get("text_elements"), list)
                               for item in value["params"]["input"]):
                            self.send({"type": "response", "requestId": value["requestId"], "resultType": "error",
                                       "error": "Cannot read properties of undefined (reading 'length')"})
                            continue
                        result = {"result": {"turnId": "turn-7"}}
                        if self.pending_snapshot_before_receipt: self.snapshot()
                        if not self.ack_only:
                            receipt = {"type": "steeringUserMessage", "id": "native-user-message", "status": self.async_receipt_status,
                                       "clientUserMessageId": self.async_receipt_client or value["params"]["clientUserMessageId"], "input": value["params"]["input"]}
                            self.history["history"]["entitiesByKey"]["turn:turn-7"]["items"].append(receipt)
                            self.revision += 1
                            self.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                                       "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                                           "type": "patches", "baseRevision": self.revision-1, "revision": self.revision, "patches": [
                                               {"op": "add", "path": ["turnHistory", "history", "entitiesByKey", "turn:turn-7", "items", 1], "value": receipt}]}}})
                        if self.next_async_question:
                            question = {"type": "agentMessage", "id": "call-next", "questions": [{"title": "Next question", "options": ["A", "B"]}]}
                            self.history["history"]["entitiesByKey"]["turn:turn-7"]["items"].append(question)
                            self.revision += 1
                            self.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                                "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                                    "type": "patches", "baseRevision": self.revision-1, "revision": self.revision, "patches": [{"op": "add",
                                        "path": ["turnHistory", "history", "entitiesByKey", "turn:turn-7", "items", 2], "value": question}]}}})
                    if method == "thread-follower-submit-user-input":
                        self.submit_count += 1; self.last_answer = value["params"]
                        result = {"ok": True}
                        if not self.ack_only:
                            self.requests = [self.next_request] if self.next_request else []; self.revision += 1
                            answers = {key: value["answers"] for key, value in value["params"]["response"]["answers"].items()}
                            self.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                                       "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                                           "type": "patches", "baseRevision": self.revision-1, "revision": self.revision, "patches": [
                                               {"op": "replace", "path": ["turns", 0, "items", 1, "answers"], "value": answers},
                                               {"op": "replace", "path": ["turns", 0, "items", 1, "completed"], "value": True},
                                               {"op": "replace", "path": ["requests"], "value": self.requests}]}}})
                    if method == "thread-follower-permissions-request-approval-response":
                        self.submit_count += 1; self.last_answer = value["params"]; result = {"ok": True}
                        if not self.ack_only:
                            self.permission_receipt = {"type": "permissionRequest", "id": "permission-request-48",
                                "requestId": value["params"]["requestId"], "turnId": self.permission_receipt_turn, "completed": True,
                                "response": self.permission_response_override or value["params"]["response"]}
                            receipt_path = ["turns", 0, "items", 2]
                            if self.permission_history:
                                self.history["history"]["entitiesByKey"]["turn:turn-7"]["items"].append(self.permission_receipt)
                                receipt_path = ["turnHistory", "history", "entitiesByKey", "turn:turn-7", "items", 0]
                            self.requests = [self.next_request] if self.next_request else []; self.revision += 1
                            self.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                                "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                                    "type": "patches", "baseRevision": self.revision-1, "revision": self.revision, "patches": [
                                        {"op": "add", "path": receipt_path, "value": self.permission_receipt},
                                        {"op": "replace", "path": ["requests"], "value": self.requests}]}}})
                    if method in {"thread-follower-command-approval-decision", "thread-follower-file-approval-decision"}:
                        result = {"ok": True}
                        fence = isinstance(value["params"]["requestId"], str) and value["params"]["requestId"].startswith(("char-approval-receipt-", "char-approval-anchor-"))
                        if fence:
                            if self.command_anchor if value["params"]["requestId"].startswith("char-approval-anchor-") else self.command_fence:
                                with self.command_log.open("a") as log:
                                    renderer = "1" if value["params"]["requestId"].startswith("char-approval-anchor-") else self.command_fence_renderer
                                    log.write('2026-10-13T11:19:03.148Z error [electron-message-handler] Request not found rendererWebContentsId='+renderer+' rendererWindowId=1 requestId='+value["params"]["requestId"]+'\n')
                                    if self.command_late_receipt:
                                        log.write('2026-10-13T11:19:03.149Z info [electron-message-handler] Sending server response id=728 method=item/commandExecution/requestApproval rendererWebContentsId=1 rendererWindowId=1 response='+json.dumps({"decision": value["params"]["decision"]})+'\n')
                        else:
                            self.submit_count += 1; self.last_answer = value["params"]
                        if not fence and not self.ack_only:
                            if self.command_receipt and not self.command_late_receipt:
                                with self.command_log.open("a") as log:
                                    log.write('2026-10-13T11:19:03.147Z info [electron-message-handler] Sending server response id=728 method='+self.requests[0]['method']+' rendererWebContentsId='+self.command_renderer+' rendererWindowId=1 response='+json.dumps({"decision": self.command_receipt_override or value["params"]["decision"]})+'\n')
                                    if self.command_noop:
                                        log.write('2026-10-13T11:19:03.147Z error [electron-message-handler] Request not found rendererWebContentsId=1 rendererWindowId=1 requestId=728\n')
                            if self.command_rotate:
                                self.command_log.rename(self.command_log.with_suffix(".old")); self.command_log.write_text("")
                            self.requests = []; self.revision += 1
                            self.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                                "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                                    "type": "patches", "baseRevision": self.revision-1, "revision": self.revision, "patches": [
                                        {"op": "replace", "path": ["requests"], "value": []}]}}})
                    self.send({"type": "response", "requestId": value["requestId"], "method": "unexpected" if self.wrong_method else method,
                               "resultType": "success", "handledByClientId": OWNER, "result": result})
                elif value.get("method") == "thread-stream-following-changed" and value["params"]["following"]:
                    time.sleep(self.snapshot_delay)
                    self.snapshot()
        except (OSError, ValueError):
            pass

    def close(self):
        if self.connection:
            try: self.connection.shutdown(socket.SHUT_RDWR)
            except OSError: pass
            self.connection.close()
        self.socket.close(); self.thread.join(timeout=2)


class AdapterTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); self.path = Path(self.temp.name) / "ipc.sock"
        self.broker = Broker(self.path)
        with closing(sqlite3.connect(str(Path(self.temp.name) / "state_1.sqlite"))) as database, database:
            database.execute("CREATE TABLE threads(id TEXT, updated_at INTEGER, archived INTEGER, originator TEXT, source TEXT)")
            database.execute("INSERT INTO threads VALUES(?,1,0,'Codex Desktop','vscode')", (THREAD,))
        config = {"socketPath": str(self.path), "codexRoot": self.temp.name,
                  "desktopLogRoot": self.temp.name,
                  "permissionVerification": "true", "conversationIDs": THREAD}
        if self._testMethodName == "test_production_permission_profile_is_available_without_verification_switch": config.pop("permissionVerification")
        env = dict(os.environ, CHAR_PLUGIN_ID="builtin.agent.codexDesktop", CHAR_WORK_END="codexDesktop",
                   CHAR_PLUGIN_CONFIG=json.dumps(config))
        if self._testMethodName == "test_slow_log_check_does_not_block_native_end_event":
            # Fault injection at the external filesystem seam, never adapter
            # methods: production process sees a slow native log open syscall.
            runtime = Path(self.temp.name) / "runtime"; runtime.mkdir()
            (runtime / "sitecustomize.py").write_text('import os,time\nfrom pathlib import Path\noriginal=os.open\ndef slow_open(path,*a,**k):\n if str(path).endswith(".log"):\n  Path(os.environ["CHAR_TEST_MARKER"]).write_text("opening")\n  time.sleep(.6)\n return original(path,*a,**k)\nos.open=slow_open\n')
            env.update(PYTHONPATH=str(runtime), CHAR_TEST_MARKER=str(Path(self.temp.name)/"slow-log.marker"))
        entry = Path(os.environ.get("CHAR_TEST_PACKAGE", str(ROOT / "adapter"))) / "adapter.py"
        self.process = subprocess.Popen([sys.executable, "-u", str(entry)],
                                        env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.output = queue.Queue(); self.seen = []
        def read():
            for line in self.process.stdout:
                try:
                    value = json.loads(line); self.seen.append(value); self.output.put(value)
                except ValueError: self.output.put({"invalid": line})
        self.reader = threading.Thread(target=read, daemon=True); self.reader.start(); self.serial = 0

    def tearDown(self):
        if self.process.poll() is None:
            self.process.stdin.close()
            try: self.process.wait(timeout=3)
            except subprocess.TimeoutExpired: self.process.kill(); self.process.wait()
        self.broker.close(); self.reader.join(timeout=2); self.temp.cleanup()
        self.process.stdout.close(); self.process.stderr.close()

    def receive(self, predicate):
        import time
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            try: value = self.output.get(timeout=max(.01, deadline-time.monotonic()))
            except queue.Empty: break
            if predicate(value): return value
        error = self.process.stderr.read() if self.process.poll() is not None else "no matching frame"
        self.fail(error)

    def request(self, method, params=None):
        self.serial += 1; identity = str(self.serial)
        self.process.stdin.write(json.dumps({"version": 1, "id": identity, "method": method, "params": params or {}})+"\n")
        self.process.stdin.flush()
        return self.receive(lambda frame: frame.get("id") == identity)

    def test_paginated_async_card_stops_active_session_and_exposes_feedback(self):
        # Desktop 26.1007 native shape, not a server requestUserInput.
        self.broker.requests = []
        self.broker.history = {"kind": "canonical", "history": {"entitiesByKey": {
            "turn:turn-7": {"turnId": "turn-7", "status": "inProgress", "items": [
                {"type": "agentMessage", "id": "call-async", "text": "unrelated text",
                 "questions": [{"title": "Choose a color", "options": ["Blue", "Red"]}]}]}}}}
        self.request("hello"); self.request("inspect"); self.request("start")
        event = self.receive(lambda frame: "event" in frame)["event"]
        self.assertEqual((event["state"], event.get("reason")), ("stopped", "question"))
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertEqual(feedback["questions"][0]["prompt"], "Choose a color")

    def open_async_question(self):
        self.broker.requests = []
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {
            "turnId": "turn-7", "status": "inProgress", "items": [{"type": "agentMessage", "id": "call-async",
                "questions": [{"title": "Choose a color", "options": ["Blue", "Red"]}]}]}}}}
        return self.open_question()

    def test_async_reply_uses_native_steer_and_matching_accepted_message(self):
        params = self.open_async_question()
        question_id = '["request_user_input_async","call-async",0]'
        params.update(submissionID="async-submission", answers={question_id: {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        native = self.broker.last_answer
        self.assertEqual(native["conversationId"], THREAD)
        self.assertEqual(native["clientUserMessageId"], "async-submission")
        self.assertEqual(native["input"][0].get("text_elements"), [], "native Desktop text input requires text_elements even when empty")
        self.assertEqual(native["input"], [{"type": "text", "text_elements": [], "text":
            '<send_user_message_question_reply>\n[{"questionItemId":"[\\"request_user_input_async\\",\\"call-async\\",0]","question":"Choose a color","answer":"Blue"}]\n</send_user_message_question_reply>'}])
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.submit_count, 1)

    def test_multi_question_async_card_uses_meaningful_title(self):
        self.broker.requests = []
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {
            "turnId": "turn-7", "status": "inProgress", "items": [{"type": "agentMessage", "id": "call-multi",
                "questions": [{"title": "Color?", "options": ["Blue", "Red"]},
                              {"title": "Shape?", "options": ["Circle", "Square"]}]}]}}}}
        self.request("hello"); self.request("inspect"); self.request("start")
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertEqual(feedback["title"], "Codex 提问", "empty native headers produced a slash-only title")
        self.assertEqual([q["prompt"] for q in feedback["questions"]], ["Color?", "Shape?"])

    def test_async_owner_ack_without_accepted_message_is_unknown(self):
        params = self.open_async_question(); self.broker.ack_only = True
        params.update(submissionID="async-unknown", answers={'["request_user_input_async","call-async",0]': {"text": "Green"}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        params["submissionID"] = "new-nonce"
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        self.assertEqual(self.broker.submit_count, 1)

    def test_async_external_answer_invalidates_form_without_resending(self):
        params = self.open_async_question()
        self.broker.history["history"]["entitiesByKey"]["turn:turn-7"]["items"].append({
            "type": "userMessage", "id": "external-answer", "content": [{"type": "text", "text":
                '<send_user_message_question_reply>\n[{"questionItemId":"[\\"request_user_input_async\\",\\"call-async\\",0]","question":"Choose a color","answer":"Red"}]\n</send_user_message_question_reply>'}]})
        self.assertFalse(self.request("feedback.check", params)["result"]["valid"])
        params.update(submissionID="late", answers={'["request_user_input_async","call-async",0]': {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_async_card_arriving_in_patch_stops_running_session(self):
        self.broker.requests = []
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {
            "turnId": "turn-7", "status": "inProgress", "items": []}}}}
        self.request("hello"); self.request("inspect"); self.request("start")
        self.receive(lambda frame: frame.get("event", {}).get("state") == "running")
        self.broker.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
            "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                "type": "patches", "baseRevision": 1, "revision": 2, "patches": [{"op": "add",
                    "path": ["turnHistory", "history", "entitiesByKey", "turn:turn-7", "items", 0],
                    "value": {"type": "agentMessage", "id": "call-live", "text": "x" * 2000000,
                        "questions": [{"title": "One sentence", "options": []}]}}]}}})
        self.receive(lambda frame: frame.get("event", {}).get("reason") == "question")
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertEqual(feedback["kind"], "shortReply")
        self.assertNotIn("xxxx", json.dumps(feedback))

    def test_async_pending_optimistic_message_cannot_confirm_receipt(self):
        params = self.open_async_question(); self.broker.async_receipt_status = "pending"
        params.update(submissionID="pending-receipt", answers={'["request_user_input_async","call-async",0]': {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_async_same_answer_from_another_submission_cannot_confirm_receipt(self):
        params = self.open_async_question(); self.broker.async_receipt_client = "another-client-message"
        params.update(submissionID="own-receipt", answers={'["request_user_input_async","call-async",0]': {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_async_next_question_in_same_turn_cannot_be_cleared_by_first_receipt(self):
        params = self.open_async_question(); self.broker.next_async_question = True
        params.update(submissionID="first-question", answers={'["request_user_input_async","call-async",0]': {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        self.assertEqual(self.broker.submit_count, 1)

    def test_small_history_patches_crossing_cache_budget_fall_back_to_reminder(self):
        self.open_async_question()
        # Accepted replies to unrelated IDs leave the visible question unchanged.
        # Each frame is small; their accumulated native turn crosses 512 KiB.
        for index in range(20):
            text = '<send_user_message_question_reply>\n'+json.dumps([{
                "questionItemId": "unrelated-"+str(index), "question": "Other", "answer": "a"*30000
            }])+'\n</send_user_message_question_reply>'
            self.broker.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
                "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                    "type": "patches", "baseRevision": index+1, "revision": index+2, "patches": [{"op": "add",
                        "path": ["turnHistory", "history", "entitiesByKey", "turn:turn-7", "items", index+1],
                        "value": {"type": "steeringUserMessage", "id": "reply-"+str(index), "status": "accepted",
                                  "input": [{"type": "text", "text": text}]}}]}}})
        event = self.receive(lambda frame: "event" in frame)["event"]
        self.assertEqual((event["state"], event.get("reason")), ("stopped", "question"))

    def test_package_uses_original_codex_entry(self):
        manifest = json.loads((ROOT / "packages/codex-desktop-feedback.charintegration/manifest.json").read_text())
        self.assertEqual(manifest["id"], "builtin.agent.codexDesktop")
        self.assertEqual(manifest["workEnd"], "codexDesktop")
        self.assertNotIn("icon", manifest)

    def test_observed_running_turn_end_remains_a_native_jump_reminder(self):
        self.broker.requests = []
        self.request("hello"); self.request("inspect"); self.request("start")
        self.receive(lambda frame: frame.get("event", {}).get("state") == "running")
        self.broker.runtime_status = {"type": "idle"}; self.broker.revision += 1; self.broker.snapshot()
        event = self.receive(lambda frame: frame.get("event", {}).get("reason") == "turnEnded")["event"]
        self.assertEqual(event["workEnd"], "codexDesktop")
        self.assertEqual(event["nativeID"], THREAD)
        self.assertEqual(event["state"], "stopped")

    def test_question_resolved_directly_to_idle_becomes_end_reminder(self):
        self.open_question(); self.broker.requests = []; self.broker.runtime_status = {"type": "idle"}
        self.broker.revision += 1; self.broker.snapshot()
        self.receive(lambda frame: frame.get("event", {}).get("reason") == "turnEnded")

    def test_approval_resolved_directly_to_idle_becomes_end_reminder(self):
        self.broker.requests = [{"id": 48, "method": "item/commandExecution/requestApproval", "params": {"threadId": THREAD}}]
        self.request("hello"); self.request("inspect"); self.request("start")
        self.receive(lambda frame: frame.get("event", {}).get("reason") == "approval")
        self.broker.requests = []; self.broker.runtime_status = {"type": "idle"}
        self.broker.revision += 1; self.broker.snapshot()
        self.receive(lambda frame: frame.get("event", {}).get("reason") == "turnEnded")

    def test_loaded_idle_session_stays_subscribed_for_short_turns(self):
        self.broker.requests = []; self.broker.runtime_status = {"type": "idle"}
        self.request("hello"); self.request("inspect"); self.request("start")
        time.sleep(5.4)
        frames = []
        while not self.broker.frames.empty(): frames.append(self.broker.frames.get_nowait())
        self.assertTrue(any(frame.get("params", {}).get("following") is True for frame in frames))
        self.assertFalse(any(frame.get("params", {}).get("following") is False for frame in frames))
        self.broker.runtime_status = {"type": "active"}; self.broker.revision += 1; self.broker.snapshot()
        self.receive(lambda frame: frame.get("event", {}).get("state") == "running")
        self.broker.runtime_status = {"type": "idle"}; self.broker.revision += 1; self.broker.snapshot()
        self.receive(lambda frame: frame.get("event", {}).get("reason") == "turnEnded")

    def test_existing_native_question_is_exposed_without_history(self):
        self.assertEqual(self.request("hello")["result"]["extensions"], ["interaction-v1"])
        self.assertEqual(self.request("inspect")["result"]["status"], "ready")
        self.assertEqual(self.request("start")["result"], {})
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertEqual(feedback["nativeID"], THREAD)
        self.assertEqual(feedback["questions"][0]["prompt"], "Choose a color")
        self.assertEqual(feedback["questions"][0]["options"][0]["title"], "Blue")
        self.assertNotIn("history", json.dumps(feedback))
        self.assertLess(len(json.dumps(feedback)), 3000)
        check = {key: feedback[key] for key in ["nativeID", "requestID", "revision"]}
        self.assertTrue(self.request("feedback.check", check)["result"]["valid"])

    def open_question(self):
        self.request("hello"); self.request("inspect"); self.request("start")
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        return {key: feedback[key] for key in ["nativeID", "requestID", "revision"]}

    def open_permission(self, profile=None):
        self.broker.requests = [copy.deepcopy(PERMISSION)]
        if profile is not None: self.broker.requests[0]["params"]["permissions"] = profile
        self.assertIn("approval", self.request("hello")["result"]["feedbackKinds"])
        self.request("inspect"); self.request("start")
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertEqual(feedback["kind"], "approval")
        self.assertIn("工作目录：/disposable/project", feedback["questions"][0]["prompt"])
        if profile is None: self.assertIn('/tmp/char-native-approval-acceptance', feedback["questions"][0]["prompt"])
        self.assertEqual(feedback["questions"][0]["defaults"], [])
        return {key: feedback[key] for key in ["nativeID", "requestID", "revision"]}

    def open_command(self, notification=True):
        self.broker.requests = [copy.deepcopy(COMMAND)]
        self.broker.command_log.write_text('2026-10-13T11:18:32.987Z info [electron-message-handler] [desktop-notifications] received approval conversationId='+THREAD+' kind=commandExecution rendererWebContentsId=1 rendererWindowId=1 requestId=728\n' if notification else '')
        self.request("hello"); self.request("start")
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertEqual(feedback["kind"], "approval")
        self.assertEqual([o["id"] for o in feedback["questions"][0]["options"]], ["accept", "cancel"])
        self.assertIn('/bin/echo char-approval-native-check', feedback["questions"][0]["prompt"])
        return {key: feedback[key] for key in ["nativeID", "requestID", "revision"]}

    def test_command_approval_uses_original_once_decision_and_native_receipt(self):
        params = self.open_command()
        params.update(submissionID="command-once", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer, {"conversationId": THREAD, "requestId": 728, "decision": "accept"})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.submit_count, 1)

    def test_command_rpc_ok_and_removed_request_without_receipt_is_unknown(self):
        params = self.open_command(); self.broker.command_receipt = False
        params.update(submissionID="command-no-receipt", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        params["submissionID"] = "new-retry"
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 1)

    def test_command_cancel_passes_native_cancel_unchanged(self):
        params = self.open_command()
        params.update(submissionID="command-cancel", answers={"decision": {"selected": ["cancel"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["decision"], "cancel")

    def test_command_wrong_renderer_receipt_is_not_accepted(self):
        params = self.open_command(); self.broker.command_renderer = "2"
        params.update(submissionID="command-renderer", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_command_other_decision_receipt_is_not_accepted(self):
        params = self.open_command(); self.broker.command_receipt_override = "cancel"
        params.update(submissionID="command-choice", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_command_lost_anchor_expires_before_native_dispatch(self):
        params = self.open_command(); self.broker.command_log.write_text(""); self.broker.command_anchor = False
        self.assertFalse(self.request("feedback.check", params)["result"]["valid"])
        params.update(submissionID="command-lost-anchor", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_command_without_desktop_notification_still_accepts_native_decision(self):
        params = self.open_command(notification=False)
        self.assertTrue(self.request("feedback.check", params)["result"]["valid"])
        params.update(submissionID="command-foreground", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")

    def test_command_external_same_decision_then_follower_noop_is_unknown(self):
        params = self.open_command(); self.broker.command_noop = True
        params.update(submissionID="command-external-same", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_command_missing_fence_cannot_confirm_decision(self):
        params = self.open_command(); self.broker.command_fence = False
        params.update(submissionID="command-no-fence", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_command_fence_from_other_renderer_cannot_confirm_decision(self):
        params = self.open_command(); self.broker.command_fence_renderer = "2"
        params.update(submissionID="command-other-fence", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_command_decision_after_fence_is_not_this_dispatch(self):
        params = self.open_command(); self.broker.command_late_receipt = True
        params.update(submissionID="command-late", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_command_log_rotation_cannot_confirm_old_watermark(self):
        params = self.open_command(); self.broker.command_rotate = True
        params.update(submissionID="command-rotated", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_slow_log_check_does_not_block_native_end_event(self):
        params = self.open_command()
        self.process.stdin.write(json.dumps({"version":1,"id":"slow-check","method":"feedback.check","params":params})+'\n'); self.process.stdin.flush()
        marker = Path(self.temp.name)/"slow-log.marker"
        deadline = time.monotonic()+2
        while not marker.exists() and time.monotonic()<deadline: time.sleep(.01)
        self.assertTrue(marker.exists(), "slow filesystem fault was not reached")
        self.broker.requests = []; self.broker.runtime_status = {"type":"idle"}; self.broker.revision += 1; self.broker.snapshot()
        event = self.receive(lambda f:f.get("event",{}).get("reason")=="turnEnded")
        reply = self.receive(lambda f:f.get("id")=="slow-check")
        self.assertFalse(reply["result"]["valid"])
        self.assertLess(self.seen.index(event), self.seen.index(reply))

    def test_command_expanded_scope_invalidates_before_native_dispatch(self):
        params = self.open_command()
        self.broker.requests[0]["params"]["additionalPermissions"] = {"network": {"enabled": True}}
        params.update(submissionID="command-expanded", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_same_pending_question_snapshot_does_not_invalidate_submission(self):
        params = self.open_async_question()
        self.broker.pending_snapshot_before_receipt = True
        params.update(submissionID="same-pending", answers={'["request_user_input_async","call-async",0]': {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")

    def test_file_approval_shows_exact_patch_and_dispatches_original_request(self):
        self.broker.requests = [{"id": 728, "method": "item/fileChange/requestApproval", "params": {
            "threadId": THREAD, "turnId": "turn-7", "itemId": "file-9", "startedAtMs": 1791890343000, "reason": "Write a greeting"}}]
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {"turnId": "turn-7", "status": "inProgress", "items": [
            {"id": "file-9", "type": "fileChange", "status": "inProgress", "changes": [
                {"path": "/tmp/char-file-check.txt", "kind": {"type": "add"}, "diff": "+hello char"}]}]}}}}
        self.request("hello"); self.request("inspect"); self.request("start")
        feedback = self.receive(lambda frame: "feedback" in frame)["feedback"]
        self.assertIn("+hello char", feedback["questions"][0]["prompt"])
        params = {key: feedback[key] for key in ["nativeID", "requestID", "revision"]}
        params.update(submissionID="file-accept", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["requestId"], 728)
        self.assertEqual(self.broker.last_answer["decision"], "accept")

    def test_large_file_diff_remains_an_approval_reminder_without_disconnect(self):
        self.broker.requests = [{"id": 729, "method": "item/fileChange/requestApproval", "params": {"threadId": THREAD, "turnId": "turn-7", "itemId": "file-large", "startedAtMs": 1791890343000}}]
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {"turnId": "turn-7", "status": "inProgress", "items": [{"id": "file-large", "type": "fileChange", "status": "inProgress", "changes": [{"path": "/tmp/large.txt", "kind": {"type": "add"}, "diff": "large patch"*100000}]}]}}}}
        self.request("hello"); self.request("inspect"); self.request("start")
        event = self.receive(lambda f: "event" in f)["event"]
        self.assertEqual(event["reason"], "approval")
        self.assertFalse(any("feedback" in f for f in self.seen))
        self.assertEqual(self.request("inspect")["result"]["status"], "ready")

    def open_file_approval(self):
        self.broker.requests = [{"id": 730, "method": "item/fileChange/requestApproval", "params": {
            "threadId": THREAD, "turnId": "turn-7", "itemId": "file-stale", "startedAtMs": 1791890343000}}]
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {"turnId": "turn-7", "status": "inProgress", "items": [
            {"id": "file-stale", "type": "fileChange", "status": "inProgress", "changes": [
                {"path": "/tmp/file-stale.txt", "kind": {"type": "add"}, "diff": "+original"}]}]}}}}
        self.request("hello"); self.request("inspect"); self.request("start")
        feedback = self.receive(lambda f: "feedback" in f)["feedback"]
        return {key: feedback[key] for key in ["nativeID", "requestID", "revision"]}

    def test_changed_file_diff_rejects_old_approval_before_dispatch(self):
        params = self.open_file_approval()
        self.broker.history["history"]["entitiesByKey"]["turn:turn-7"]["items"][0]["changes"][0]["diff"] = "+different"
        params.update(submissionID="stale-file", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_expanded_file_grant_rejects_old_approval_before_dispatch(self):
        params = self.open_file_approval()
        self.broker.requests[0]["params"]["grantRoot"] = "/tmp"
        params.update(submissionID="expanded-file", answers={"decision": {"selected": ["accept"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_production_permission_profile_is_available_without_verification_switch(self):
        self.broker.requests = [copy.deepcopy(PERMISSION)]
        self.request("hello"); self.request("inspect"); self.request("start")
        self.assertEqual(self.receive(lambda f: "feedback" in f)["feedback"]["kind"], "approval")

    def test_permission_approval_preserves_grant_and_turn_scope_once(self):
        params = self.open_permission()
        params.update(submissionID="permission-turn", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["response"], {"permissions": PERMISSION["params"]["permissions"], "scope": "turn"})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.submit_count, 1)

    def test_permission_ack_without_receipt_stays_unknown_and_cannot_resend(self):
        params = self.open_permission(); self.broker.ack_only = True
        params.update(submissionID="permission-unknown", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        params["submissionID"] = "permission-retry"
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        self.assertEqual(self.broker.submit_count, 1)

    def test_permission_receipt_for_different_scope_is_not_accepted(self):
        params = self.open_permission()
        self.broker.permission_response_override = {"permissions": PERMISSION["params"]["permissions"], "scope": "session"}
        params.update(submissionID="permission-other", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_permission_session_grant_not_offered_without_native_mode_proof(self):
        params = self.open_permission()
        params.update(submissionID="permission-session", answers={"decision": {"selected": ["session"]}})
        self.assertIn("error", self.request("feedback.submit", params))
        self.assertEqual(self.broker.submit_count, 0)

    def test_permission_denial_grants_nothing(self):
        params = self.open_permission()
        params.update(submissionID="permission-denied", answers={"decision": {"selected": ["deny"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["response"], {"permissions": {}, "scope": "turn"})

    def test_network_permission_preserves_strict_command_review(self):
        params = self.open_permission({"network": {"enabled": True}, "fileSystem": {"read": ["/tmp/test"]}})
        params.update(submissionID="network", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertIs(self.broker.last_answer["response"]["strictAutoReview"], True)

    def test_permission_new_history_receipt_is_projected_without_tool_output(self):
        self.broker.permission_history = True
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {"turnId": "turn-7", "status": "inProgress", "items": []}}}}
        params = self.open_permission()
        params.update(submissionID="permission-history", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")

    def test_permission_receipt_cannot_confirm_other_turn_or_grant(self):
        params = self.open_permission(); self.broker.permission_receipt_turn = "turn-other"
        params.update(submissionID="permission-wrong-turn", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_expanded_permission_scope_invalidates_visible_form(self):
        params = self.open_permission()
        self.broker.requests[0]["params"]["permissions"]["fileSystem"]["write"] = ["/tmp/another"]
        self.broker.revision += 1; self.broker.snapshot()
        params.update(submissionID="permission-stale", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_permission_unknown_scope_falls_back_to_native(self):
        self.broker.requests = [copy.deepcopy(PERMISSION)]
        self.broker.requests[0]["params"]["permissions"]["newFutureScope"] = {"all": True}
        self.request("hello"); self.request("inspect"); self.request("start")
        self.receive(lambda frame: frame.get("event", {}).get("reason") == "approval")
        # check is a barrier: fresh snapshot has been processed, no form offered.
        self.request("feedback.check", {"nativeID": THREAD, "requestID": "unknown", "revision": "unknown"})
        self.assertFalse(any("feedback" in frame for frame in self.seen))

    def test_permission_next_question_cannot_be_cleared_by_approval_receipt(self):
        params = self.open_permission(); self.broker.next_request = copy.deepcopy(REQUEST)
        params.update(submissionID="permission-next", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_permission_external_resolution_invalidates_before_submission(self):
        params = self.open_permission()
        self.broker.permission_receipt = {"type": "permissionRequest", "requestId": 48, "turnId": "turn-7",
            "completed": True, "response": {"permissions": {}, "scope": "turn"}}
        # The completion receipt can arrive before removal of requests.
        self.broker.revision += 1; self.broker.snapshot()
        params.update(submissionID="permission-external", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_permission_entries_display_full_scopes_without_normalizing(self):
        profile = {"fileSystem": {"entries": [
            {"access": "read", "path": {"type": "glob_pattern", "pattern": "/tmp/char/**/*.txt"}},
            {"access": "write", "path": {"type": "path", "path": "/tmp/char/原文 🌈"}}], "globScanMaxDepth": 4}}
        params = self.open_permission(profile)
        form = next(frame["feedback"] for frame in self.seen if "feedback" in frame)
        self.assertIn('/tmp/char/**/*.txt', form["questions"][0]["prompt"])
        self.assertIn('/tmp/char/原文 🌈', form["questions"][0]["prompt"])
        self.assertIn('通配符扫描最大深度：4', form["questions"][0]["prompt"])
        params.update(submissionID="permission-entries", answers={"decision": {"selected": ["turn"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["response"]["permissions"], profile)

    def test_unrelated_tool_response_does_not_hide_permission_form(self):
        self.broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {"turnId": "turn-7", "status": "inProgress", "items": [
            {"type": "dynamicToolCall", "id": "tool-noise", "response": "unrelated tool output" * 100000}]}}}}
        self.open_permission()

    def test_unrelated_tool_response_patch_does_not_drop_active_feedback(self):
        params = self.open_permission(); self.broker.revision += 1
        self.broker.send({"type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
            "sourceClientId": OWNER, "params": {"conversationId": THREAD, "hostId": "local", "change": {
                "type": "patches", "baseRevision": self.broker.revision-1, "revision": self.broker.revision,
                "patches": [{"op": "add", "path": ["turnHistory", "history", "entitiesByKey", "turn:turn-7", "items", 0, "response"],
                             "value": "unrelated tool output"*100000}]}}})
        self.assertTrue(self.request("feedback.check", params)["result"]["valid"])

    def test_production_package_negotiates_verified_command_approvals(self):
        env = dict(os.environ, CHAR_PLUGIN_CONFIG="{}")
        entry = Path(os.environ.get("CHAR_TEST_PACKAGE", str(ROOT / "adapter"))) / "adapter.py"
        process = subprocess.run([sys.executable, "-u", str(entry)], env=env, input=json.dumps({
            "version": 1, "id": "hello", "method": "hello", "params": {}})+"\n", capture_output=True, text=True, timeout=3)
        self.assertEqual(process.returncode, 0)
        self.assertIn("approval", json.loads(process.stdout)["result"]["feedbackKinds"])

    def test_answer_requires_matching_native_receipt_and_is_applied_once(self):
        params = self.open_question()
        params.update(submissionID="submission-1", answers={"color": {"selected": ["0"]}})
        first = self.request("feedback.submit", params)["result"]
        self.assertEqual(first["status"], "accepted")
        self.assertEqual(first["submissionID"], "submission-1")
        self.assertEqual(self.broker.last_answer["requestId"], 47)
        self.assertEqual(self.broker.last_answer["response"], {"answers": {"color": {"answers": ["Blue"]}}})
        self.assertEqual(self.request("feedback.submit", params)["result"], first)
        self.assertEqual(self.request("feedback.result", params)["result"], first)
        self.assertEqual(self.broker.submit_count, 1)

    def test_broker_ack_alone_is_unknown_and_cannot_resend(self):
        params = self.open_question(); self.broker.ack_only = True
        params.update(submissionID="submission-unknown", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        params["submissionID"] = "another-submission"
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        self.assertEqual(self.broker.submit_count, 1)

    def test_external_resolution_is_not_reapplied(self):
        params = self.open_question(); self.broker.requests = []
        params.update(submissionID="submission-expired", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_changed_request_cannot_use_previous_visible_form(self):
        params = self.open_question()
        self.broker.requests[0]["params"]["questions"][0]["isSecret"] = True
        self.assertFalse(self.request("feedback.check", params)["result"]["valid"])
        params.update(submissionID="submission-changed", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_native_short_reply_is_forwarded_verbatim(self):
        self.broker.requests[0]["params"]["questions"] = [
            {"id": "color", "header": "Note", "question": "One sentence", "isOther": False, "isSecret": False, "options": None}]
        params = self.open_question()
        params.update(submissionID="short-reply", answers={"color": {"text": "保持原文 🌈"}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["response"]["answers"]["color"]["answers"], ["保持原文 🌈"])

    def test_custom_single_choice_cannot_send_option_plus_text(self):
        self.broker.requests[0]["params"]["questions"][0]["isOther"] = True
        params = self.open_question()
        params.update(submissionID="two-answers", answers={"color": {"selected": ["0"], "text": "Other"}})
        self.assertIn("error", self.request("feedback.submit", params))
        self.assertEqual(self.broker.submit_count, 0)
        params.update(submissionID="one-answer", answers={"color": {"text": "Other"}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "accepted")
        self.assertEqual(self.broker.last_answer["response"]["answers"]["color"]["answers"], ["Other"])

    def test_concurrent_approval_prevents_inline_question_submission(self):
        params = self.open_question()
        self.broker.requests.append({"id": 48, "method": "item/commandExecution/requestApproval", "params": {"threadId": THREAD}})
        self.assertFalse(self.request("feedback.check", params)["result"]["valid"])
        params.update(submissionID="approval-present", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_next_pending_request_cannot_be_cleared_by_previous_receipt(self):
        params = self.open_question(); self.broker.next_request = copy.deepcopy(REQUEST)
        self.broker.next_request["id"] = 49
        params.update(submissionID="next-request", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")
        self.assertEqual(self.broker.submit_count, 1)
        self.assertEqual(self.broker.requests[0]["id"], 49)

    def test_queued_checks_share_receipt_deadline(self):
        params = self.open_question(); self.broker.snapshot_delay = .8
        started = time.monotonic()
        for index in range(8):
            self.process.stdin.write(json.dumps({"version": 1, "id": "queued-"+str(index), "method": "feedback.check", "params": params})+"\n")
        self.process.stdin.flush()
        received = []
        while len(received) < 8:
            frame = self.receive(lambda value: str(value.get("id", "")).startswith("queued-"))
            received.append(frame)
        self.assertLess(time.monotonic()-started, 3.2)
        self.assertTrue(any("error" in frame for frame in received))

    def test_child_session_does_not_keep_root_feedback(self):
        params = self.open_question(); self.broker.parent = "parent-thread"
        self.assertFalse(self.request("feedback.check", params)["result"]["valid"])
        params.update(submissionID="child", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "expired")
        self.assertEqual(self.broker.submit_count, 0)

    def test_mismatched_rpc_reply_does_not_count_as_received(self):
        params = self.open_question(); self.broker.wrong_method = True
        params.update(submissionID="wrong-reply", answers={"color": {"selected": ["0"]}})
        self.assertEqual(self.request("feedback.submit", params)["result"]["status"], "unknown")

    def test_stop_unsubscribes_and_process_exits_on_eof(self):
        self.open_question()
        self.assertEqual(self.request("stop")["result"], {})
        frames = []
        while not self.broker.frames.empty(): frames.append(self.broker.frames.get_nowait())
        self.assertTrue(any(frame.get("method") == "thread-stream-following-changed" and
                            frame["params"]["following"] is False for frame in frames))
        self.process.stdin.close(); self.assertEqual(self.process.wait(timeout=3), 0)


if __name__ == "__main__":
    unittest.main()
