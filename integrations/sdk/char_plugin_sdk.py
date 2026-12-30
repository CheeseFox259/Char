"""Official zero-dependency single-file Python SDK for Char Integration Plugins (.charintegration).

Provides:
- Bounded non-blocking JSONL v1 protocol server (`ProtocolOutput`, `serve`)
- Synchronous CLI Hook Magic Bubble & 0ms `feedback.handoff` broker (`HookFeedbackBroker`, `hook_exchange`)
- Warp / tmux terminal target extraction (`warp_terminal_target`)
- Atomic, symlink-safe client configuration maintenance (`safe_read_file`, `atomic_write_file`)
"""
import concurrent.futures
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import select
import signal
import socket
import stat
import sys
import tempfile
import threading
import time

WARP_HEX = re.compile(r'[0-9a-fA-F]{32}')


def now_iso():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')


def canonical_json(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':'))


def warp_terminal_target(cwd=None, env=None):
    """Extract verified Warp / WarpOss / tmux terminal identity from hook environment."""
    env = os.environ if env is None else env
    target = {'terminalIdentityObserved': True}
    if isinstance(cwd, str) and cwd:
        target['projectPath'] = cwd
    pane = env.get('TMUX_PANE')
    if pane:
        target['tmuxPaneID'] = pane
    uuid_val = env.get('WARP_TERMINAL_SESSION_UUID', '')
    focus = env.get('WARP_FOCUS_URL', '')
    if env.get('TERM_PROGRAM') == 'WarpTerminal' and WARP_HEX.fullmatch(uuid_val):
        if focus == f'warposs://session/{uuid_val}':
            target['bundleIdentifier'] = 'dev.warp.WarpOss'
        elif focus == f'warp://session/{uuid_val}':
            target['bundleIdentifier'] = 'dev.warp.Warp-Stable'
        if 'bundleIdentifier' in target and not env.get('TMUX') and not pane:
            target['terminalSessionUUID'] = uuid_val.lower()
    return target


def safe_read_file(path, limit=1024 * 1024):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return None
    with os.fdopen(fd, 'rb') as source:
        if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
            raise ValueError('Expected a regular file')
        content = source.read(limit + 1)
        if len(content) > limit:
            raise ValueError('File exceeds size limit')
        return content


def atomic_write_file(path, content, mode=0o600, previous=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix='.char-cfg-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as output:
            os.fchmod(output.fileno(), mode)
            output.write(content)
            output.flush()
            os.fsync(output.fileno())
        if previous is not None and safe_read_file(path) != previous:
            raise ValueError('Target file changed concurrently')
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def private_socket_directory(path):
    path = Path(path)
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or (info.st_mode & 0o077):
        raise ValueError('Unsafe private socket directory')
    return path


class ProtocolOutput:
    def __init__(self):
        self.lock = threading.Lock()
        self.state_lock = threading.Lock()
        self.descriptor = sys.stdout.fileno()
        self.closed = False
        os.set_blocking(self.descriptor, False)

    def abort(self):
        with self.state_lock:
            if self.closed:
                return
            self.closed = True
            try:
                os.close(self.descriptor)
            except OSError:
                pass

    def __call__(self, value):
        line = (json.dumps({**value, 'version': 1}, ensure_ascii=False, separators=(',', ':')) + '\n').encode()
        if len(line) > 1024 * 1024:
            raise ValueError('Adapter output frame exceeds limit')
        until = time.monotonic() + 0.2
        if not self.lock.acquire(timeout=0.2):
            self.abort()
            raise TimeoutError('Adapter output busy')
        descriptor = None
        try:
            with self.state_lock:
                if self.closed:
                    raise OSError('Adapter output closed')
                descriptor = os.dup(self.descriptor)
            remaining = memoryview(line)
            while remaining:
                if self.closed:
                    raise OSError('Adapter output closed')
                seconds = until - time.monotonic()
                if seconds <= 0 or not select.select([], [descriptor], [], seconds)[1]:
                    raise OSError('Adapter output deadline')
                try:
                    count = os.write(descriptor, remaining)
                except BlockingIOError:
                    continue
                if count <= 0:
                    raise OSError('Adapter output closed')
                remaining = remaining[count:]
        except OSError:
            self.abort()
            raise
        finally:
            if descriptor is not None:
                os.close(descriptor)
            self.lock.release()


def serve(handle, close, emit, *, frame_limit=1024 * 1024, ordinary_seconds=2.7,
          maintenance_seconds=14.5, error='Adapter request unavailable'):
    executor = concurrent.futures.ThreadPoolExecutor(max_workers=4)
    capacity = threading.BoundedSemaphore(16)
    closed = False

    def finish():
        nonlocal closed
        if not closed:
            closed = True
            close()

    def terminate(_signal, _frame):
        try:
            finish()
        finally:
            os._exit(0)

    def respond(request, deadline):
        try:
            if request.get('version') != 1:
                raise ValueError('Unsupported protocol')
            if time.monotonic() >= deadline:
                raise TimeoutError('Request deadline')
            emit({'id': request['id'], 'result': handle(request, deadline)})
        except Exception:
            try:
                emit({'id': request.get('id', ''), 'error': error})
            except (OSError, ValueError):
                pass
        finally:
            capacity.release()

    previous = signal.signal(signal.SIGTERM, terminate)
    try:
        while True:
            line = sys.stdin.buffer.readline(frame_limit + 1)
            if not line:
                break
            if len(line) > frame_limit or not line.endswith(b'\n'):
                break
            admitted_at = time.monotonic()
            deadline = admitted_at + ordinary_seconds
            try:
                request = json.loads(line)
            except (ValueError, UnicodeError):
                continue
            if not isinstance(request, dict):
                continue
            if request.get('method') in ('install', 'update', 'uninstall'):
                deadline = admitted_at + maintenance_seconds
            if not capacity.acquire(blocking=False):
                emit({'id': request.get('id', ''), 'error': 'Too many pending requests'})
                continue
            try:
                executor.submit(respond, request, deadline)
            except Exception:
                capacity.release()
                raise
    finally:
        try:
            executor.shutdown(wait=True, cancel_futures=False)
        finally:
            try:
                finish()
            finally:
                signal.signal(signal.SIGTERM, previous)


class _PendingHookRecord:
    def __init__(self, request_id, native_id, revision, feedback, context, conn, target):
        self.request_id = request_id
        self.native_id = native_id
        self.revision = revision
        self.feedback = feedback
        self.context = context
        self.conn = conn
        self.target = target
        self.status = 'pending'
        self.lock = threading.Lock()
        self.closed = False

    def is_peer_alive(self):
        with self.lock:
            if self.closed or self.status != 'pending':
                return False
            try:
                readable, _, _ = select.select([self.conn], [], [], 0)
                if not readable:
                    return True
                peek = self.conn.recv(1, socket.MSG_PEEK | socket.MSG_DONTWAIT)
                if not peek:
                    self.status = 'canceled'
                    self._close_locked()
                    return False
                return True
            except BlockingIOError:
                return True
            except OSError:
                self.status = 'canceled'
                self._close_locked()
                return False

    def send_and_wait_flush(self, stdout_text, deadline):
        frame = (json.dumps({'action': 'respond', 'stdout': stdout_text}, ensure_ascii=False, separators=(',', ':')) + '\n').encode()
        try:
            self._sendall(frame, deadline)
            ack = self._readline(deadline, limit=4096)
            if not ack:
                return False
            parsed = json.loads(ack)
            return isinstance(parsed, dict) and parsed.get('status') == 'flushed'
        except (OSError, ValueError, TypeError):
            return False
        finally:
            with self.lock:
                self._close_locked()

    def release_passthrough(self, new_status='expired'):
        with self.lock:
            if self.closed:
                return
            if self.status == 'pending':
                self.status = new_status
            try:
                self.conn.settimeout(0.1)
                self.conn.sendall(b'{"action":"passthrough"}\n')
            except OSError:
                pass
            finally:
                self._close_locked()

    def _sendall(self, data, deadline):
        view = memoryview(data)
        while view:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([], [self.conn], [], remaining)[1]:
                raise TimeoutError('Hook socket write deadline')
            try:
                sent = self.conn.send(view, socket.MSG_DONTWAIT)
            except BlockingIOError:
                continue
            if sent <= 0:
                raise OSError('Hook socket disconnected')
            view = view[sent:]

    def _readline(self, deadline, limit=4096):
        buf = bytearray()
        while len(buf) <= limit:
            nl = buf.find(b'\n')
            if nl >= 0:
                return bytes(buf[:nl])
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([self.conn], [], [], remaining)[0]:
                return None
            try:
                chunk = self.conn.recv(min(1024, limit + 1 - len(buf)))
            except BlockingIOError:
                continue
            if not chunk:
                return None
            buf.extend(chunk)
        return None

    def _close_locked(self):
        if self.closed:
            return
        self.closed = True
        try:
            self.conn.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            self.conn.close()
        except OSError:
            pass


class HookFeedbackBroker:
    def __init__(self, work_end, socket_path, emit, format_submission, *,
                 emit_intervention_on_accept=False, frame_limit=256 * 1024, max_pending=32):
        self.work_end = work_end
        self.socket_path = Path(socket_path)
        self.emit = emit
        self.format_submission = format_submission
        self.emit_intervention_on_accept = emit_intervention_on_accept
        self.frame_limit = frame_limit
        self.max_pending = max_pending
        self.lock = threading.RLock()
        self.active = False
        self.server_state = None
        self.records = {}
        self.receipts = {}

    def start(self):
        with self.lock:
            if self.server_state is not None:
                self.active = True
                return
            private_socket_directory(self.socket_path.parent)
            lock_fd = os.open(self.socket_path.with_suffix('.lock'), os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)
            listener = wake_r = wake_w = None
            bound = False
            try:
                fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                self.socket_path.unlink(missing_ok=True)
                listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                listener.bind(str(self.socket_path))
                os.chmod(self.socket_path, 0o600)
                listener.listen(16)
                listener.setblocking(False)
                bound = True
                wake_r, wake_w = socket.socketpair()
                self.active = True
                worker = threading.Thread(target=self._accept_loop, args=(listener, wake_r), daemon=True)
                worker.start()
                self.server_state = (worker, listener, wake_r, wake_w, lock_fd)
            except BaseException:
                self.active = False
                if bound:
                    self.socket_path.unlink(missing_ok=True)
                for ch in (listener, wake_r, wake_w):
                    if ch is not None:
                        try:
                            ch.close()
                        except OSError:
                            pass
                os.close(lock_fd)
                raise

    def stop(self):
        with self.lock:
            self.active = False
            state = self.server_state
            self.server_state = None
            pending = list(self.records.values())
            self.records.clear()
            self.receipts.clear()
        for record in pending:
            record.release_passthrough('expired')
        if state is None:
            return
        worker, listener, wake_r, wake_w, lock_fd = state
        try:
            wake_w.close()
        except OSError:
            pass
        worker.join(timeout=0.5)
        for ch in (wake_r, listener):
            try:
                ch.close()
            except OSError:
                pass
        try:
            self.socket_path.unlink(missing_ok=True)
        finally:
            os.close(lock_fd)

    def _accept_loop(self, listener, wake_r):
        try:
            while True:
                readable, _, _ = select.select([wake_r, listener], [], [], 1.0)
                self._reap_disconnected()
                if wake_r in readable:
                    return
                if listener not in readable:
                    continue
                try:
                    conn, _ = listener.accept()
                except OSError:
                    continue
                threading.Thread(target=self._handle_connection, args=(conn,), daemon=True).start()
        except OSError:
            pass

    def _reap_disconnected(self):
        with self.lock:
            candidates = [r for r in self.records.values() if r.status == 'pending']
        for record in candidates:
            record.is_peer_alive()

    def _read_initial_frame(self, conn):
        deadline = time.monotonic() + 0.5
        buf = bytearray()
        while len(buf) <= self.frame_limit:
            nl = buf.find(b'\n')
            if nl >= 0:
                return json.loads(bytes(buf[:nl]))
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([conn], [], [], remaining)[0]:
                return None
            try:
                chunk = conn.recv(min(16384, self.frame_limit + 1 - len(buf)))
            except BlockingIOError:
                continue
            if not chunk:
                return None
            buf.extend(chunk)
        return None

    def _handle_connection(self, conn):
        keep_open = False
        try:
            conn.setblocking(False)
            payload = self._read_initial_frame(conn)
            if not isinstance(payload, dict):
                return
            kind = payload.get('kind')
            if kind == 'event':
                event = payload.get('event')
                if isinstance(event, dict) and event.get('workEnd') == self.work_end:
                    with self.lock:
                        is_active = self.active
                        if is_active and event.get('state') in ('running', 'closed'):
                            for old in list(self.records.values()):
                                if old.native_id == event.get('nativeID') and old.status == 'pending':
                                    old.release_passthrough('expired')
                    if is_active:
                        self.emit({'event': event})
                try:
                    conn.settimeout(0.15)
                    conn.sendall(b'{"ok":true}\n')
                except OSError:
                    pass
                return

            if kind == 'feedback':
                event = payload.get('event')
                feedback = payload.get('feedback')
                context = payload.get('context') if isinstance(payload.get('context'), dict) else {}
                if (not isinstance(event, dict) or not isinstance(feedback, dict)
                        or event.get('workEnd') != self.work_end or feedback.get('workEnd') != self.work_end
                        or event.get('nativeID') != feedback.get('nativeID')
                        or event.get('timestamp') != feedback.get('stoppedAt')
                        or not isinstance(feedback.get('requestID'), str)
                        or not isinstance(feedback.get('revision'), str)):
                    self._send_passthrough_and_close(conn)
                    return
                with self.lock:
                    if not self.active:
                        self._send_passthrough_and_close(conn)
                        return
                    live_pending = [r for r in self.records.values() if r.status == 'pending']
                    if len(live_pending) >= self.max_pending:
                        self._send_passthrough_and_close(conn)
                        return
                    native_id = feedback['nativeID']
                    for old in live_pending:
                        if old.native_id == native_id:
                            old.release_passthrough('expired')
                    record = _PendingHookRecord(
                        request_id=feedback['requestID'],
                        native_id=native_id,
                        revision=feedback['revision'],
                        feedback=feedback,
                        context=context,
                        conn=conn,
                        target=event.get('target') if isinstance(event.get('target'), dict) else None,
                    )
                    self.records[record.request_id] = record
                    while len(self.records) > 64:
                        oldest_key = next(iter(self.records))
                        oldest = self.records.pop(oldest_key)
                        if oldest.status == 'pending':
                            oldest.release_passthrough('expired')
                    keep_open = True
                self.emit({'event': event})
                self.emit({'feedback': feedback})
                return
        except (OSError, ValueError, TypeError):
            pass
        finally:
            if not keep_open:
                try:
                    conn.close()
                except OSError:
                    pass

    @staticmethod
    def _send_passthrough_and_close(conn):
        try:
            conn.settimeout(0.1)
            conn.sendall(b'{"action":"passthrough"}\n')
        except OSError:
            pass
        finally:
            try:
                conn.close()
            except OSError:
                pass

    def handle_feedback(self, method, params, deadline):
        if method == 'feedback.handoff':
            native_id = params.get('nativeID')
            request_id = params.get('requestID')
            with self.lock:
                targets = [
                    r for r in self.records.values()
                    if r.status == 'pending'
                    and (not native_id or r.native_id == native_id)
                    and (not request_id or r.request_id == request_id)
                ]
            for record in targets:
                record.release_passthrough('expired')
            return {}

        request_id = params.get('requestID')
        revision = params.get('revision')
        native_id = params.get('nativeID')
        submission_id = params.get('submissionID')
        base = {
            'requestID': request_id,
            'revision': revision,
            **({'submissionID': submission_id} if submission_id is not None else {}),
        }

        if method == 'feedback.check':
            with self.lock:
                record = self.records.get(request_id)
                matched = (
                    self.active
                    and record is not None
                    and record.native_id == native_id
                    and record.revision == revision
                )
            return {**base, 'valid': bool(matched and record.is_peer_alive())}

        identity = f'{native_id}/{request_id}/{revision}'
        signature = hashlib.sha256(canonical_json(params).encode()).hexdigest()

        if method == 'feedback.result':
            with self.lock:
                prior = self.receipts.get(submission_id)
            status = prior['status'] if prior and prior['identity'] == identity else 'unknown'
            return {**base, 'status': status}

        if method != 'feedback.submit':
            raise ValueError('Unsupported feedback method')
        if not isinstance(submission_id, str) or not submission_id or len(submission_id) > 1024:
            return {**base, 'status': 'rejected'}

        with self.lock:
            prior = self.receipts.get(submission_id)
            if prior is not None:
                return {**base, 'status': prior['status'] if prior['signature'] == signature else 'rejected'}
            record = self.records.get(request_id)
            if not self.active or record is None or record.native_id != native_id or record.revision != revision:
                return {**base, 'status': 'expired'}
            if not record.is_peer_alive():
                return {**base, 'status': 'expired' if record.status == 'accepted' else record.status}
            try:
                stdout_text = self.format_submission(record, params.get('answers') or {})
            except ValueError:
                return {**base, 'status': 'rejected'}
            record.status = 'submitting'
            receipt = {'identity': identity, 'signature': signature, 'status': 'unknown'}
            self.receipts[submission_id] = receipt
            while len(self.receipts) > 64:
                self.receipts.pop(next(iter(self.receipts)))

        flushed = record.send_and_wait_flush(stdout_text, min(deadline, time.monotonic() + 2.0))
        with self.lock:
            if flushed:
                record.status = 'accepted'
                receipt['status'] = 'accepted'
                active_now = self.active
            else:
                record.status = 'unknown'
                receipt['status'] = 'unknown'
                active_now = False

        if flushed and active_now:
            resumed = {
                'workEnd': self.work_end,
                'nativeID': native_id,
                'timestamp': now_iso(),
                'state': 'running',
            }
            if record.target:
                resumed['target'] = record.target
            if self.emit_intervention_on_accept:
                resumed['intervention'] = 'userInput'
            self.emit({'event': resumed})

        return {**base, 'status': receipt['status']}


def hook_exchange(socket_path, payload, *, wait_seconds=115.0):
    kind = payload.get('kind')
    raw = (json.dumps(payload, ensure_ascii=False, separators=(',', ':')) + '\n').encode()
    if len(raw) > 256 * 1024:
        return False
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(0.15)
            client.connect(str(socket_path))
            client.sendall(raw)
            client.settimeout(0.25 if kind == 'event' else max(0.2, float(wait_seconds)))
            buf = bytearray()
            while len(buf) <= 256 * 1024:
                nl = buf.find(b'\n')
                if nl >= 0:
                    break
                chunk = client.recv(16384)
                if not chunk:
                    return False
                buf.extend(chunk)
            else:
                return False
            reply = json.loads(bytes(buf[:nl]))
            if kind == 'event':
                return bool(isinstance(reply, dict) and reply.get('ok'))
            if isinstance(reply, dict) and reply.get('action') == 'respond' and isinstance(reply.get('stdout'), str):
                text = reply['stdout']
                if text:
                    sys.stdout.write(text if text.endswith('\n') else text + '\n')
                sys.stdout.flush()
                client.settimeout(0.5)
                client.sendall(b'{"status":"flushed"}\n')
                return True
            return False
    except (OSError, ValueError, TypeError):
        return False
