"""Bounded projection of Codex Desktop's existing local coordination stream."""
import json
import os
from pathlib import Path
import re
import select
import socket
import stat
import struct
import sys
import threading
import time
import uuid

FRAME_LIMIT = 45 * 1024 * 1024  # Installed Desktop's own IPC limit.
VALUE_LIMIT = 512 * 1024
SPECIAL = re.compile(rb'["{}\[\]]')
STRING_SPECIAL = re.compile(rb'["\\]')


class Body:
    def __init__(self, stream, size):
        self.stream = stream; self.remaining = size; self.buffer = b""; self.index = 0
        self.retained = 0

    def charge(self, length):
        self.retained += length
        if self.retained > VALUE_LIMIT: raise ValueError("Native projection exceeds bound")

    def fill(self):
        if self.index < len(self.buffer): return
        if not self.remaining: raise ValueError("Incomplete frame")
        self.buffer = self.stream.read(min(self.remaining, 65536)); self.index = 0
        if not self.buffer: raise EOFError()
        self.remaining -= len(self.buffer)

    def peek(self):
        self.fill(); return self.buffer[self.index]

    def byte(self):
        value = self.peek(); self.index += 1; return value

    def whitespace(self):
        while self.peek() in b" \t\r\n": self.index += 1

    def string(self, retain=True, reply_only=False, max_bytes=None):
        retained_before = self.retained
        if self.byte() != 34: raise ValueError("Expected string")
        parts = [b'"'] if retain else None; length = 1
        prefix = b'"<send_user_message_question_reply>'; undecided = b'"' if reply_only else None
        while True:
            self.fill(); match = STRING_SPECIAL.search(self.buffer, self.index)
            end = match.start() + 1 if match else len(self.buffer)
            piece = self.buffer[self.index:end]; self.index = end
            if undecided is not None:
                undecided += piece[:len(prefix)-len(undecided)]
                if not prefix.startswith(undecided):
                    retain = False; parts = None; undecided = None
                elif len(undecided) == len(prefix): undecided = None
            if retain:
                length += len(piece)
                if max_bytes is not None and length > max_bytes:
                    retain = False; parts = None; self.retained = retained_before
            if retain:
                if length > VALUE_LIMIT: raise ValueError("Native value exceeds bound")
                self.charge(len(piece))
                parts.append(piece)
            if not match: continue
            if piece[-1] == 34:
                return json.loads(b"".join(parts)) if retain else None
            escaped = self.byte()
            if retain:
                self.charge(1); parts.append(bytes([escaped]))

    def skip(self):
        self.whitespace(); first = self.peek()
        if first == 34: self.string(False); return
        if first not in (123, 91):
            while self.peek() not in b",]} \r\n\t": self.index += 1
            return
        self.index += 1; depth = 1
        while depth:
            self.fill(); match = SPECIAL.search(self.buffer, self.index)
            if not match: self.index = len(self.buffer); continue
            self.index = match.start(); token = self.peek()
            if token == 34: self.string(False)
            else:
                self.index += 1; depth += 1 if token in (123, 91) else -1
                if depth > 128: raise ValueError("Native nesting exceeds bound")

    def value(self, mode=None, depth=0):
        if depth > 64: raise ValueError("Projection nesting exceeds bound")
        self.whitespace(); first = self.peek()
        if first == 34: return self.string(reply_only=mode == "replyText", max_bytes=8192 if mode == "fileChanges" else None)
        if first == 91:
            self.index += 1; sparse = mode in {"turns", "receiptItems", "asyncItems"}; result = {} if sparse else []; index = 0; self.whitespace()
            if self.peek() == 93: self.index += 1; return result
            while True:
                child = {"patches": "patch", "turns": "turn", "receiptItems": "receipt", "asyncItems": "asyncItem"}.get(mode, mode)
                before = self.retained; value = self.value(child, depth+1)
                if sparse:
                    if mode == "turns" and value.get("items") or mode == "receiptItems" and value.get("type") in {"userInputResponse", "permissionRequest"} or mode == "asyncItems" and (value.get("type") in {"permissionRequest", "fileChange"} or value.get("questions") or any(entry.get("text") for entry in value.get("input", [])+value.get("content", []))):
                        result[index] = value
                    else: self.retained = before
                else: result.append(value)
                index += 1
                if len(result) > 4096: raise ValueError("Native array exceeds bound")
                self.whitespace(); separator = self.byte()
                if separator == 93: return result
                if separator != 44: raise ValueError("Invalid native array")
        if first == 123:
            self.index += 1; result = {}; self.whitespace()
            if self.peek() == 125: self.index += 1; return result
            while True:
                self.whitespace()
                # Keys on skipped history objects are transient parser tokens.
                before = self.retained; key = self.string(); self.retained = before
                self.whitespace()
                if self.byte() != 58: raise ValueError("Invalid native object")
                allowed, child = self.field(mode, key, result)
                if allowed:
                    self.charge(len(key)+16)
                    result[key] = self.value(child, depth+1)
                else: self.skip()
                if len(result) > 4096: raise ValueError("Native object exceeds bound")
                self.whitespace(); separator = self.byte()
                if separator == 125: return result
                if separator != 44: raise ValueError("Invalid native object")
        token = bytearray()
        while True:
            token.append(self.byte())
            if self.remaining == 0 and self.index == len(self.buffer): break
            if self.peek() in b",]} \r\n\t": break
            if len(token) > 128: raise ValueError("Invalid native scalar")
        self.charge(len(token)+16)
        return json.loads(token)

    @staticmethod
    def field(mode, key, partial):
        if mode is None: return True, None
        if mode == "fileChanges": return True, "fileChanges"
        if mode == "frame":
            return key in {"type", "method", "requestId", "sourceClientId", "handledByClientId", "version", "resultType", "result", "error", "params"}, "params" if key == "params" else None
        if mode == "params":
            return key in {"conversationId", "hostId", "change", "clientId", "status"}, "change" if key == "change" else None
        if mode == "change":
            return key in {"type", "revision", "baseRevision", "conversationState", "patches"}, {"conversationState": "state", "patches": "patches"}.get(key)
        if mode == "state":
            return key in {"id", "requests", "cwd", "title", "parentThreadId", "updatedAt", "threadRuntimeStatus", "turns", "turnHistory"}, {"turns": "turns", "turnHistory": "turnHistory"}.get(key)
        if mode == "turnHistory": return key == "history", "history"
        if mode == "history": return key == "entitiesByKey", "entities"
        if mode == "entities": return True, "asyncTurn"
        if mode == "asyncTurn": return key in {"turnId", "status", "items"}, "asyncItems" if key == "items" else None
        if mode == "asyncItem":
            if key == "response": return partial.get("type") == "permissionRequest", None
            return key in {"id", "type", "status", "clientUserMessageId", "questions", "input", "content", "requestId", "turnId", "completed", "response", "changes"}, "replyContent" if key in {"input", "content"} else "fileChanges" if key == "changes" else None
        if mode == "replyContent": return key in {"type", "text"}, "replyText" if key == "text" else None
        if mode == "turn":
            return key in {"id", "items"}, "receiptItems" if key == "items" else None
        if mode == "patch":
            if key == "value":
                path = partial.get("path")
                if not isinstance(path, list) or not path: raise ValueError("Unsupported native patch order")
                if path[0] == "turnHistory":
                    if path == ["turnHistory"]: return True, "turnHistory"
                    if path[-1] == "history": return True, "history"
                    if path[-1] == "entitiesByKey": return True, "entities"
                    if len(path) == 4 and path[1:3] == ["history", "entitiesByKey"]: return True, "asyncTurn"
                    if len(path) == 5: return path[-1] in {"turnId", "status", "items"}, "asyncItems" if path[-1] == "items" else None
                    if len(path) == 6 and path[4] == "items": return True, "asyncItem"
                    if len(path) >= 7 and path[4] == "items":
                        if path[6] == "questions": return True, None
                        if path[6] == "changes": return True, "fileChanges"
                        if path[6] in {"input", "content"}:
                            if len(path) == 7: return True, "replyContent"
                            if len(path) == 8: return True, "replyContent"
                            return path[-1] in {"text", "type"}, "replyText" if path[-1] == "text" else None
                        # A field-only delta cannot prove its item's type.
                        # Permission submit refreshes a typed snapshot before
                        # receipt verification instead of retaining tool output.
                        if path[6] == "response": return False, None
                        return len(path) == 7 and path[-1] in {"id", "type", "status", "clientUserMessageId", "requestId", "turnId", "completed"}, None
                    return False, None
                if path[0] == "turns":
                    if "response" in path: return False, None
                    if "answers" in path or path[-1] in {"type", "requestId", "turnId", "completed"}: return True, None
                    return isinstance(path[-1], int) or path[-1] in {"items", "turns"}, "receipt"
                return path[0] in {"requests", "cwd", "title", "threadRuntimeStatus", "updatedAt", "parentThreadId"}, None
            return key in {"op", "path"}, None
        if mode == "receipt":
            if key == "response": return partial.get("type") == "permissionRequest", None
            return key in {"id", "type", "requestId", "turnId", "completed", "answers", "response", "items"}, None if key in {"answers", "response"} else "receipt"
        raise ValueError("Unsupported projection")


def receive(stream):
    header = stream.read(4)
    if not header: raise EOFError()
    if len(header) != 4: raise ValueError("Incomplete IPC header")
    size = struct.unpack("<I", header)[0]
    if not 0 < size <= FRAME_LIMIT: raise ValueError("Native IPC frame exceeds bound")
    body = Body(stream, size); result = body.value("frame")
    # Drain only JSON whitespace; another value/trailing garbage is rejected.
    while body.remaining or body.index < len(body.buffer):
        if body.byte() not in b" \t\r\n": raise ValueError("Trailing native data")
    if len(json.dumps(result).encode()) > VALUE_LIMIT: raise ValueError("Native projection exceeds bound")
    return result


class DesktopConnection:
    def __init__(self, path, callback, lost):
        self.path = Path(path); self.callback = callback; self.lost = lost
        self.socket = None; self.client = "initializing-client"; self.lock = threading.Lock()
        self.pending = {}; self.pending_lock = threading.Lock(); self.connected = False

    def connect(self, deadline):
        owner = os.getuid()
        for path in [self.path.parent, self.path]:
            info = path.lstat()
            if info.st_uid != owner or stat.S_ISLNK(info.st_mode) or stat.S_IMODE(info.st_mode) & 0o022:
                raise ValueError("Desktop socket is not private to current user")
        if not stat.S_ISSOCK(self.path.stat().st_mode): raise ValueError("Desktop socket missing")
        self.socket = socket.socket(socket.AF_UNIX); self.socket.settimeout(max(.01, deadline-time.monotonic()))
        try:
            self.socket.connect(str(self.path)); self.socket.settimeout(None); self.connected = True
            threading.Thread(target=self.read, daemon=True).start()
            response = self.request("initialize", {"clientType": "char"}, deadline, version=0)
            client = response.get("result", {}).get("clientId")
            if response.get("resultType") != "success" or not isinstance(client, str) or not client:
                raise ValueError("Desktop handshake failed")
            self.client = client
        except (OSError, ValueError, TimeoutError):
            self.close(); raise

    def send(self, value, deadline=None):
        body = json.dumps(value, separators=(",", ":")).encode()
        if len(body) > VALUE_LIMIT: raise ValueError("Outgoing native frame exceeds bound")
        deadline = min(deadline or time.monotonic()+.4, time.monotonic()+.4)
        if not self.lock.acquire(timeout=max(0, deadline-time.monotonic())): raise TimeoutError()
        try:
            if not self.connected: raise OSError("Desktop disconnected")
            outgoing = memoryview(struct.pack("<I", len(body)) + body)
            while outgoing:
                remaining = deadline-time.monotonic()
                if remaining <= 0: raise TimeoutError()
                if not select.select([], [self.socket], [], remaining)[1]: raise TimeoutError()
                try: written = self.socket.send(outgoing, socket.MSG_DONTWAIT)
                except BlockingIOError: continue
                if not written: raise OSError("Desktop disconnected")
                outgoing = outgoing[written:]
        except (OSError, ValueError, TimeoutError):
            # A partial frame must never be reused by a subsequent operation.
            self.close(); raise
        finally: self.lock.release()

    def request(self, method, params, deadline, target=None, version=1):
        identity = str(uuid.uuid4()); event = threading.Event(); slot = {"event": event}
        with self.pending_lock:
            if len(self.pending) >= 16: raise ValueError("Too many native requests")
            self.pending[identity] = slot
        try:
            remaining = max(0, deadline-time.monotonic())
            if not remaining: raise TimeoutError()
            value = {"type": "request", "requestId": identity, "sourceClientId": self.client, "version": version,
                     "method": method, "params": params, "timeoutMs": max(1, int(remaining*1000))}
            if target: value["targetClientId"] = target
            self.send(value, deadline)
            if not event.wait(max(0, deadline-time.monotonic())): raise TimeoutError()
            if "response" not in slot: raise OSError("Desktop disconnected")
            if slot["response"].get("method") != method: raise ValueError("Desktop response mismatch")
            return slot["response"]
        finally:
            with self.pending_lock: self.pending.pop(identity, None)

    def follow(self, thread, following=True, deadline=None):
        self.send({"type": "broadcast", "sourceClientId": self.client, "version": 1,
                   "method": "thread-stream-following-changed", "params": {
                       "conversationId": thread, "hostId": "local", "following": following}}, deadline)

    def read(self):
        stream = None
        try:
            stream = self.socket.makefile("rb")
            while self.connected:
                frame = receive(stream)
                if frame.get("type") == "response":
                    with self.pending_lock:
                        slot = self.pending.get(frame.get("requestId"))
                        if slot is not None: slot["response"] = frame; slot["event"].set()
                elif frame.get("type") == "client-discovery-request":
                    self.send({"type": "client-discovery-response", "requestId": frame["requestId"], "response": {"canHandle": False}})
                else: self.callback(frame)
        except (OSError, EOFError, ValueError, KeyError, TypeError) as failure:
            print("Desktop stream closed: " + type(failure).__name__, file=sys.stderr)
        finally:
            self.close()
            if stream: stream.close()
            self.lost()

    def close(self):
        self.connected = False
        if self.socket:
            try: self.socket.shutdown(socket.SHUT_RDWR)
            except OSError: pass
            self.socket.close()
        with self.pending_lock:
            for slot in self.pending.values(): slot["event"].set()
