#!/usr/bin/env python3
"""Char Pi adapter: existing-process UI callbacks and incremental metadata hooks."""
import datetime
import hashlib
import itertools
import json
import os
from pathlib import Path
import queue
import select
import socket
import stat
import subprocess
import sys
import threading
import time
import uuid
from install import OWNED_FILES, VERSION, installed_sources

ROOT = Path(__file__).resolve().parent
CONFIG = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
EVENTS = Path(os.environ.get('CHAR_HOOK_EVENTS', str(Path.home()/'Library/Application Support/Char/harness-hooks.jsonl'))).resolve()
DIRECTORY = Path(CONFIG.get('feedbackDirectory', str(EVENTS.parent/'pi-feedback'))).resolve()
EXTENSION = Path(CONFIG.get('extensionDirectory', str(Path.home()/'.pi/agent/extensions/char'))).absolute()
FILES = OWNED_FILES
LIMIT = 256 * 1024
if not (ROOT/'char_adapter_runtime.py').is_file():
    sys.path.insert(0, str(ROOT.parent/'native'))
from char_adapter_runtime import ProtocolOutput, serve
output = ProtocolOutput()
STOPPING = threading.Event()
CLIENTS = {}; LOCK = threading.RLock()
SESSIONS = {}
ACTIVE = False
HOOK_GENERATION = 0
HOOK_BASELINE = (None, 0)
CHILDREN = set()
MAINTENANCE = threading.Lock()


def private(path, kind):
    info = path.lstat()
    return kind(info.st_mode) and info.st_uid == os.getuid() and not info.st_mode & 0o077


def publish_event(event, expected_generation=None):
    ident = event['nativeID']
    observed = datetime.datetime.fromisoformat(event['timestamp'].replace('Z', '+00:00'))
    with LOCK:
        if not ACTIVE or (expected_generation is not None and expected_generation != HOOK_GENERATION): return
        previous = SESSIONS.get(ident)
        if previous and observed < previous['observed']: return
        stopped_at = previous['stoppedAt'] if previous and previous['state'] == 'stopped' and event['state'] == 'stopped' else event['timestamp'] if event['state'] == 'stopped' else None
        SESSIONS[ident] = {'state': event['state'], 'observed': observed, 'stoppedAt': stopped_at}
        if len(SESSIONS) > 128: SESSIONS.pop(next(iter(SESSIONS)))
        # Publication completes before stop/start can advance the generation.
        # The shared writer has a total bounded write deadline, including lock wait.
        output({'event': event})


class Client:
    def __init__(self, path, metadata):
        self.path = path; self.metadata = metadata; self.pending = {}; self.lock = threading.Lock()
        self.live = True; self.requests = {}; self.write_lock = threading.Lock(); self.socket = socket.socket(socket.AF_UNIX)
        try:
            self.socket.settimeout(.3); self.socket.connect(str(path)); self.socket.settimeout(None)
            self.thread = threading.Thread(target=self.read, daemon=True); self.thread.start()
            self.request('subscribe', {}, time.monotonic()+.5)
        except (OSError, ValueError, queue.Empty): self.close(); raise

    def request(self, method, params, deadline):
        if not self.live: raise OSError('Pi disconnected')
        ident = str(uuid.uuid4()); received = queue.Queue(maxsize=1)
        remaining = max(0, deadline-time.monotonic())
        if not self.lock.acquire(timeout=remaining): raise OSError('Pi write deadline')
        try:
            if len(self.pending) >= 16: raise OSError('Pi busy')
            self.pending[ident] = received
        finally: self.lock.release()
        try:
            data = memoryview((json.dumps({'id': ident, 'token': self.metadata['token'], 'method': method, 'params': params})+'\n').encode())
            if len(data) > LIMIT: raise ValueError('Pi frame too large')
            if not self.write_lock.acquire(timeout=max(0, deadline-time.monotonic())): raise OSError('Pi write deadline')
            try:
                while data:
                    remaining = deadline-time.monotonic()
                    if remaining <= 0 or not select.select([], [self.socket], [], remaining)[1]: raise OSError('Pi write deadline')
                    try: sent = self.socket.send(data, socket.MSG_DONTWAIT)
                    except BlockingIOError: continue
                    if sent <= 0: raise OSError('Pi disconnected')
                    data = data[sent:]
            finally: self.write_lock.release()
            response = received.get(timeout=max(.001, deadline-time.monotonic()))
            if response.get('error'): raise OSError('Pi request failed')
            return response['result']
        finally:
            with self.lock: self.pending.pop(ident, None)

    def read(self):
        try:
            stream = self.socket.makefile('rb')
            with stream:
                while self.live:
                    raw = stream.readline(LIMIT+1)
                    if not raw or len(raw) > LIMIT or not raw.endswith(b'\n'): break
                    value = json.loads(raw)
                    if 'id' in value:
                        with self.lock:
                            waiter = self.pending.get(value['id'])
                            if waiter: waiter.put_nowait(value)
                    elif ACTIVE:
                        for kind in ('event', 'feedback'):
                            item = value.get(kind)
                            if not isinstance(item, dict) or item.get('nativeID') != self.metadata['nativeID'] or item.get('workEnd') != 'pi': continue
                            if kind == 'feedback':
                                with LOCK: stopped_at = (SESSIONS.get(item['nativeID']) or {}).get('stoppedAt')
                                if not stopped_at: continue
                                item = {**item, 'stoppedAt': stopped_at}
                                self.requests[item['requestID']] = item['revision']
                                if len(self.requests) > 64: self.requests.pop(next(iter(self.requests)))
                                output({'feedback': item})
                            else: publish_event(item)
        except (OSError, ValueError, KeyError, TypeError, queue.Full): pass
        finally: self.close()

    def close(self):
        self.live = False
        try: self.socket.shutdown(socket.SHUT_RDWR)
        except OSError: pass
        self.socket.close()
        with self.lock:
            for waiter in self.pending.values():
                try: waiter.put_nowait({'error': 'disconnected'})
                except queue.Full: pass
            self.pending.clear()


def hook_event(value):
    if value.get('key', {}).get('workEnd') != 'pi': return None
    key = value['key']; state = value.get('state', {}); target = value.get('target', {})
    name = next((n for n in ('running', 'stopped', 'closed') if n in state), None)
    if name is None: return None
    timestamp = value.get('timestamp')
    if not isinstance(timestamp, (int, float)): return None
    # Foundation JSON dates are seconds since 2001, not Unix time.
    return {'workEnd': 'pi', 'nativeID': key['nativeID'], 'timestamp': datetime.datetime.fromtimestamp(timestamp+978307200, datetime.timezone.utc).isoformat().replace('+00:00', 'Z'),
            'state': name, 'target': target, **({'reason': state['stopped']['_0']} if name == 'stopped' else {})}


class ConnectionMarkers:
    """Cache immutable marker contents, while rechecking ownership on every scan."""
    def __init__(self):
        self.revision = None; self.paths = []; self.contents = {}

    @staticmethod
    def revision_of(info):
        return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)

    def scan(self):
        info = DIRECTORY.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise OSError('Untrusted directory')
        revision = self.revision_of(info)
        if revision != self.revision:
            paths = list(itertools.islice(DIRECTORY.glob('*.sock.json'), 65))
            self.paths = paths if len(paths) <= 64 else []
            self.revision = revision
            self.contents = {p: v for p, v in self.contents.items() if p in self.paths}
        for marker in self.paths:
            try:
                info = marker.lstat()
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or info.st_size > 4096:
                    self.contents.pop(marker, None); continue
                revision = self.revision_of(info)
                cached = self.contents.get(marker)
                if cached and cached[0] == revision: metadata = cached[1]
                else:
                    metadata = json.loads(marker.read_text())
                    if not isinstance(metadata, dict): continue
                    self.contents[marker] = (revision, metadata)
                if metadata.get('version') != 1 or not isinstance(metadata.get('nativeID'), str) or not isinstance(metadata.get('token'), str): continue
                path = Path(metadata.get('socketPath', ''))
                if path.parent != Path('/tmp/char-pi-'+str(os.getuid())) or not private(path.parent, stat.S_ISDIR) or not private(path, stat.S_ISSOCK): continue
                yield path, metadata
            except (OSError, ValueError, TypeError):
                self.contents.pop(marker, None)


def discover_connections():
    markers = ConnectionMarkers()
    while not STOPPING.wait(.5):
        if not ACTIVE: continue
        found = set()
        try:
            for path, metadata in markers.scan():
                if not ACTIVE or STOPPING.is_set(): break
                found.add(str(path))
                with LOCK:
                    previous = CLIENTS.get(str(path))
                    if previous and previous.live and previous.metadata == metadata: continue
                    if previous: previous.close()
                try: client = Client(path, metadata)
                except (OSError, ValueError, queue.Empty): continue
                with LOCK:
                    if ACTIVE and not STOPPING.is_set(): CLIENTS[str(path)] = client
                    else: client.close()
        except (OSError, ValueError): pass
        with LOCK:
            for key, client in list(CLIENTS.items()):
                if key not in found or not client.live: client.close(); CLIENTS.pop(key, None)


class HookChanges:
    """Two vnode descriptors, no thread. Push wakeups plus a 500ms reconciliation.

    Unsupported platforms retain the existing 50ms fallback rather than losing events.
    """
    def __init__(self):
        self.queue = select.kqueue() if hasattr(select, 'kqueue') else None
        self.descriptors = {}

    def wait(self, info):
        if not self.queue:
            STOPPING.wait(.05); return
        try:
            added = False
            for path, identity in ((EVENTS.parent, None), (EVENTS, (info.st_dev, info.st_ino) if info else None)):
                previous = self.descriptors.get(path)
                if previous and path == EVENTS and previous[1] != identity:
                    os.close(previous[0]); self.descriptors.pop(path); previous = None
                if previous or (path == EVENTS and info is None): continue
                descriptor = os.open(path, os.O_EVTONLY | os.O_CLOEXEC | os.O_NOFOLLOW)
                try:
                    actual = os.fstat(descriptor)
                    if identity and (actual.st_dev, actual.st_ino) != identity: raise OSError('Hook changed during watch')
                    event = select.kevent(descriptor, filter=select.KQ_FILTER_VNODE, flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR,
                                          fflags=select.KQ_NOTE_WRITE | select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME | select.KQ_NOTE_REVOKE)
                    self.queue.control([event], 0, 0)
                except Exception:
                    os.close(descriptor); raise
                self.descriptors[path] = (descriptor, identity); added = True
            if not added:
                for event in self.queue.control(None, 2, .5):
                    if event.fflags & (select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME | select.KQ_NOTE_REVOKE):
                        for path, (descriptor, _) in list(self.descriptors.items()):
                            if descriptor == event.ident:
                                os.close(descriptor); self.descriptors.pop(path)
        except OSError:
            # A missing parent, rotated file, or exhausted descriptor budget is
            # retried without weakening the original fallback latency.
            STOPPING.wait(.05)

    def close(self):
        for descriptor, _ in self.descriptors.values(): os.close(descriptor)
        if self.queue: self.queue.close()


def monitor():
    inode = None; offset = 0; partial = b''; generation = -1
    wakeup = HookChanges()
    try:
        while not STOPPING.is_set():
            with LOCK: active, current_generation, baseline = ACTIVE, HOOK_GENERATION, HOOK_BASELINE
            if not active:
                STOPPING.wait(.05); continue
            if current_generation != generation:
                inode, offset = baseline; partial = b''; generation = current_generation
            info = None; backlog = False
            try:
                info = EVENTS.lstat()
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                    info = None
                else:
                    pair = (info.st_dev, info.st_ino)
                    if inode is None: inode = pair
                    elif pair != inode or info.st_size < offset: inode = pair; offset = 0; partial = b''
                    if info.st_size > offset:
                        with EVENTS.open('rb') as stream: stream.seek(offset); raw = stream.read(256*1024)
                        offset += len(raw); pieces = (partial+raw).split(b'\n'); partial = pieces.pop()
                        backlog = offset < info.st_size
                        if len(partial) > LIMIT: partial = b''
                        for line in pieces:
                            if len(line) > LIMIT: continue
                            try: event = hook_event(json.loads(line))
                            except (ValueError, KeyError, TypeError): continue
                            if event:
                                with LOCK: connected = any(c.live and c.metadata['nativeID'] == event['nativeID'] for c in CLIENTS.values())
                                if not connected: publish_event(event, expected_generation=generation)
            except OSError: pass
            if not backlog: wakeup.wait(info)
    finally:
        wakeup.close()
        with LOCK:
            for c in CLIENTS.values(): c.close()
            CLIENTS.clear()


def inspect():
    try:
        marker = json.loads((EXTENSION/'package.json').read_text())
        valid = marker.get('name') == 'char-pi-observer' and marker.get('version') == VERSION
        valid = valid and all((EXTENSION/name).read_text() == source for name,source in installed_sources(ROOT).items())
        index = (EXTENSION/'index.ts').read_text()
        valid = valid and json.dumps(str(DIRECTORY)) in index and json.dumps(str(EVENTS)) in index
        return {'status': 'ready' if valid else 'notInstalled', 'detail': 'Pi extension ready; reload existing sessions.' if valid else 'Update the Char Pi extension and reload Pi.'}
    except (OSError, ValueError): return {'status': 'notInstalled', 'detail': 'Install the Char Pi extension, then reload Pi.'}


def maintain(method, deadline):
    backup = None
    if EXTENSION.is_symlink(): raise ValueError('Refusing a linked extension directory')
    if EXTENSION.exists():
        marker = EXTENSION/'package.json'
        try: owned = json.loads(marker.read_text()).get('name') == 'char-pi-observer'
        except (OSError, ValueError): owned = False
        if any(EXTENSION.iterdir()) and not owned: raise ValueError('Refusing to modify an unrelated extension')
        backup = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(EVENTS.parent)))/'integration-backups'/('pi-'+str(uuid.uuid4()))
        backup.mkdir(parents=True, mode=0o700)
        for name in FILES:
            file = EXTENSION/name
            if file.exists():
                if file.is_symlink(): raise ValueError('Refusing linked extension files')
                (backup/name).write_bytes(file.read_bytes()); (backup/name).chmod(0o600)
    if method == 'uninstall':
        for name in FILES: (EXTENSION/name).unlink(missing_ok=True)
        return {'status': 'notInstalled', 'detail': 'Owned extension removed; reload Pi. Backups retained.'}
    args = [sys.executable, '-B', str(ROOT/'install.py'), '--extension-dir', str(EXTENSION), '--hook-binary', os.environ['CHAR_HOOK_BINARY'], '--events-file', str(EVENTS), '--feedback-directory', str(DIRECTORY)]
    child = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    CHILDREN.add(child)
    try:
        if child.wait(timeout=max(.001, min(12, deadline-time.monotonic()))) != 0: raise ValueError('Installation failed')
    except (ValueError, subprocess.SubprocessError):
        if child.poll() is None: child.kill(); child.wait()
        for name in FILES:
            previous = backup/name if backup else None
            if previous and previous.exists():
                (EXTENSION/name).write_bytes(previous.read_bytes()); (EXTENSION/name).chmod(0o600)
            else: (EXTENSION/name).unlink(missing_ok=True)
        raise
    finally:
        if child.poll() is None: child.kill(); child.wait()
        CHILDREN.discard(child)
    return {'status': 'reloadRequired', 'detail': 'Extension updated; use /reload in Pi.'}


def handle(request, deadline):
    global ACTIVE, HOOK_BASELINE, HOOK_GENERATION
    if time.monotonic() >= deadline: raise OSError('Pi request deadline')
    method = request['method']; params = request.get('params', {})
    if method == 'hello': return {'protocolVersion': 1, 'extensions': ['interaction-v1'], 'feedbackKinds': ['approval', 'questionnaire', 'shortReply']}
    if method == 'inspect': return inspect()
    if method == 'start':
        with LOCK:
            if not ACTIVE:
                try:
                    info = EVENTS.lstat()
                    HOOK_BASELINE = ((info.st_dev, info.st_ino), info.st_size)
                except OSError: HOOK_BASELINE = (None, 0)
                HOOK_GENERATION += 1; ACTIVE = True
        return {}
    if method == 'stop':
        with LOCK:
            ACTIVE = False; HOOK_GENERATION += 1
            for c in CLIENTS.values(): c.close()
            CLIENTS.clear(); SESSIONS.clear()
        return {}
    if method in ('install', 'update', 'uninstall'):
        if not MAINTENANCE.acquire(blocking=False): raise OSError('Pi maintenance busy')
        try: return maintain(method, deadline)
        finally: MAINTENANCE.release()
    if method.startswith('feedback.'):
        with LOCK: candidates = [c for c in CLIENTS.values() if c.live and c.metadata['nativeID'] == params.get('nativeID')]
        if len(candidates) != 1:
            return {'requestID': params.get('requestID'), 'revision': params.get('revision'), **({'valid': False} if method == 'feedback.check' else {'submissionID': params.get('submissionID'), 'status': 'unknown' if method == 'feedback.result' else 'expired'})}
        return candidates[0].request(method, params, deadline)
    raise ValueError('Unsupported method')


def close():
    global ACTIVE
    ACTIVE = False; STOPPING.set()
    for child in list(CHILDREN):
        if child.poll() is None: child.kill()
    with LOCK:
        for client in CLIENTS.values(): client.close()
        CLIENTS.clear(); SESSIONS.clear()


if __name__ == '__main__':
    thread = threading.Thread(target=monitor, daemon=True); thread.start()
    discovery = threading.Thread(target=discover_connections, daemon=True); discovery.start()
    try: serve(handle, close, output, frame_limit=LIMIT, error='Pi operation unavailable')
    finally: discovery.join(timeout=1); thread.join(timeout=1)
