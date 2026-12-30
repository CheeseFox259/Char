#!/usr/bin/env python3
"""Char DeepSeek Harness Desktop capability adapter (monitor, lifecycle, intervention, Magic Bubble)."""
import datetime
import itertools
import json
import os
from pathlib import Path
import queue
import re
import select
import socket
import stat
import sys
import tempfile
import threading
import time
import uuid

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent
if not (ROOT / 'char_adapter_runtime.py').is_file():
    sys.path.insert(0, str(ROOT.parent / 'native'))

from char_adapter_runtime import ProtocolOutput, serve

WORK_END = 'deepseekDesktop'
LIMIT = 256 * 1024
CONFIG = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
HOME = Path(os.environ.get('HOME', str(Path.home())))
SUPPORT = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(HOME / 'Library/Application Support/Char'))).resolve()
EVENTS = Path(os.environ.get('CHAR_HOOK_EVENTS', str(SUPPORT / 'harness-hooks.jsonl'))).resolve()
FEEDBACK_DIR = Path(CONFIG.get('feedbackDirectory') or str(SUPPORT / 'deepseek-feedback')).resolve()
PATCH_PATH = Path(CONFIG.get('profilePatch') or str(HOME / '.dsh/profiles/desktop/cordis.patch.yml')).expanduser()
NATIVE_ROOT = Path(os.environ.get('CHAR_NATIVE_ROOT', str(ROOT.parent))).resolve()
OBSERVER_MODULE = (NATIVE_ROOT / 'deepseek/index.js') if (NATIVE_ROOT / 'deepseek/index.js').is_file() else (ROOT / 'index.js')
HOOK_BINARY = os.environ.get('CHAR_HOOK_BINARY', '/Applications/Char.app/Contents/MacOS/char-hook')

output = ProtocolOutput()
STOPPING = threading.Event()
LOCK = threading.RLock()
MAINTENANCE = threading.Lock()
CLIENTS = {}
SESSIONS = {}
ACTIVE = False
HOOK_GENERATION = 0
HOOK_BASELINE = (None, 0)


def private_stat(path, predicate):
    info = path.lstat()
    return predicate(info.st_mode) and info.st_uid == os.getuid() and not (info.st_mode & 0o077)


def publish_event(event, expected_generation=None):
    ident = event.get('nativeID')
    if not isinstance(ident, str) or not ident:
        return
    observed = datetime.datetime.fromisoformat(event['timestamp'].replace('Z', '+00:00'))
    with LOCK:
        if not ACTIVE or (expected_generation is not None and expected_generation != HOOK_GENERATION):
            return
        previous = SESSIONS.get(ident)
        if previous and observed < previous['observed'] and not event.get('liveSnapshot'):
            return
        if event['state'] == 'closed':
            stopped_at = None
        elif previous and previous['state'] == 'stopped' and event['state'] == 'stopped':
            stopped_at = previous['stoppedAt']
        elif event['state'] == 'stopped':
            stopped_at = event['timestamp']
        else:
            stopped_at = None
        SESSIONS[ident] = {'state': event['state'], 'observed': observed, 'stoppedAt': stopped_at}
        if len(SESSIONS) > 128:
            SESSIONS.pop(next(iter(SESSIONS)))
        output({'event': event})


class HostClient:
    def __init__(self, path, metadata):
        self.path = path
        self.metadata = metadata
        self.pending = {}
        self.lock = threading.Lock()
        self.write_lock = threading.Lock()
        self.live = True
        self.sessions = set()
        self.requests = {}
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            self.socket.settimeout(0.3)
            self.socket.connect(str(path))
            self.socket.settimeout(None)
            self.thread = threading.Thread(target=self.read, daemon=True)
            self.thread.start()
            self.request('subscribe', {}, time.monotonic() + 0.5)
        except (OSError, ValueError, queue.Empty):
            self.close()
            raise

    def request(self, method, params, deadline):
        if not self.live:
            raise OSError('DeepSeek host disconnected')
        ident = str(uuid.uuid4())
        received = queue.Queue(maxsize=1)
        remaining = max(0, deadline - time.monotonic())
        if not self.lock.acquire(timeout=remaining):
            raise OSError('DeepSeek write deadline')
        try:
            if len(self.pending) >= 16:
                raise OSError('DeepSeek busy')
            self.pending[ident] = received
        finally:
            self.lock.release()
        try:
            frame = (json.dumps({
                'id': ident,
                'token': self.metadata['token'],
                'method': method,
                'params': params,
            }) + '\n').encode()
            if len(frame) > LIMIT:
                raise ValueError('Frame too large')
            data = memoryview(frame)
            if not self.write_lock.acquire(timeout=max(0, deadline - time.monotonic())):
                raise OSError('DeepSeek write deadline')
            try:
                while data:
                    rem = deadline - time.monotonic()
                    if rem <= 0 or not select.select([], [self.socket], [], rem)[1]:
                        raise OSError('DeepSeek write deadline')
                    try:
                        sent = self.socket.send(data, socket.MSG_DONTWAIT)
                    except BlockingIOError:
                        continue
                    if sent <= 0:
                        raise OSError('DeepSeek host disconnected')
                    data = data[sent:]
            finally:
                self.write_lock.release()
            response = received.get(timeout=max(0.001, deadline - time.monotonic()))
            if response.get('error'):
                raise OSError('DeepSeek bridge error')
            return response['result']
        finally:
            with self.lock:
                self.pending.pop(ident, None)

    def read(self):
        try:
            with self.socket.makefile('rb') as stream:
                while self.live:
                    raw = stream.readline(LIMIT + 1)
                    if not raw or len(raw) > LIMIT or not raw.endswith(b'\n'):
                        break
                    value = json.loads(raw)
                    if 'id' in value:
                        with self.lock:
                            waiter = self.pending.get(value['id'])
                            if waiter:
                                waiter.put_nowait(value)
                    elif ACTIVE:
                        evt = value.get('event')
                        if isinstance(evt, dict) and evt.get('workEnd') == WORK_END and isinstance(evt.get('nativeID'), str):
                            self.sessions.add(evt['nativeID'])
                            publish_event(evt)
                        fb = value.get('feedback')
                        if isinstance(fb, dict) and fb.get('workEnd') == WORK_END and isinstance(fb.get('nativeID'), str):
                            self.sessions.add(fb['nativeID'])
                            with LOCK:
                                stopped_at = (SESSIONS.get(fb['nativeID']) or {}).get('stoppedAt')
                            if not stopped_at:
                                continue
                            fb = {**fb, 'stoppedAt': stopped_at}
                            self.requests[fb['requestID']] = fb['nativeID']
                            while len(self.requests) > 64:
                                self.requests.pop(next(iter(self.requests)))
                            output({'feedback': fb})
        except (OSError, ValueError, KeyError, TypeError, queue.Full):
            pass
        finally:
            self.close()

    def close(self):
        self.live = False
        try:
            self.socket.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.socket.close()
        with self.lock:
            for waiter in self.pending.values():
                try:
                    waiter.put_nowait({'error': 'disconnected'})
                except queue.Full:
                    pass
            self.pending.clear()


def scan_markers():
    if not FEEDBACK_DIR.exists() or not private_stat(FEEDBACK_DIR, stat.S_ISDIR):
        return
    socket_parent = Path(f'/tmp/char-deepseek-{os.getuid()}')
    for marker in itertools.islice(FEEDBACK_DIR.glob('*.sock.json'), 32):
        try:
            info = marker.lstat()
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or (info.st_mode & 0o077) or info.st_size > 4096:
                continue
            metadata = json.loads(marker.read_text())
            if not isinstance(metadata, dict) or metadata.get('version') != 1 or not isinstance(metadata.get('token'), str):
                continue
            sock_path = Path(metadata.get('socketPath', ''))
            if sock_path.parent != socket_parent or not private_stat(socket_parent, stat.S_ISDIR) or not private_stat(sock_path, stat.S_ISSOCK):
                continue
            yield sock_path, metadata
        except (OSError, ValueError, TypeError):
            continue


def discover_connections():
    while not STOPPING.wait(0.4):
        if not ACTIVE:
            continue
        found = set()
        for path, metadata in list(scan_markers() or ()):
            if not ACTIVE or STOPPING.is_set():
                break
            key = str(path)
            found.add(key)
            with LOCK:
                previous = CLIENTS.get(key)
                if previous and previous.live and previous.metadata == metadata:
                    continue
                if previous:
                    previous.close()
            try:
                client = HostClient(path, metadata)
            except (OSError, ValueError, queue.Empty):
                continue
            with LOCK:
                if ACTIVE and not STOPPING.is_set():
                    CLIENTS[key] = client
                else:
                    client.close()
        with LOCK:
            for key, client in list(CLIENTS.items()):
                if key not in found or not client.live:
                    client.close()
                    CLIENTS.pop(key, None)


def decode_hook_event(value):
    if value.get('key', {}).get('workEnd') != WORK_END:
        return None
    key = value['key']
    state = value.get('state', {})
    target = value.get('target', {})
    name = next((n for n in ('running', 'stopped', 'closed') if n in state), None)
    timestamp = value.get('timestamp')
    if name is None or not isinstance(timestamp, (int, float)):
        return None
    iso = datetime.datetime.fromtimestamp(timestamp + 978307200, datetime.timezone.utc).isoformat().replace('+00:00', 'Z')
    return {
        'workEnd': WORK_END,
        'nativeID': key['nativeID'],
        'timestamp': iso,
        'state': name,
        'target': target,
        **({'reason': state['stopped']['_0']} if name == 'stopped' else {}),
    }


def monitor_fallback_file():
    inode = None
    offset = 0
    partial = b''
    generation = -1
    while not STOPPING.wait(0.25):
        with LOCK:
            active, current_generation, baseline = ACTIVE, HOOK_GENERATION, HOOK_BASELINE
        if not active:
            continue
        if current_generation != generation:
            inode, offset = baseline
            partial = b''
            generation = current_generation
        try:
            info = EVENTS.lstat()
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                continue
            pair = (info.st_dev, info.st_ino)
            if inode is None:
                inode = pair
            elif pair != inode or info.st_size < offset:
                inode = pair
                offset = 0
                partial = b''
            if info.st_size > offset:
                with EVENTS.open('rb') as stream:
                    stream.seek(offset)
                    raw = stream.read(256 * 1024)
                offset += len(raw)
                pieces = (partial + raw).split(b'\n')
                partial = pieces.pop()
                if len(partial) > LIMIT:
                    partial = b''
                for line in pieces:
                    if not line or len(line) > LIMIT:
                        continue
                    try:
                        evt = decode_hook_event(json.loads(line))
                    except (ValueError, KeyError, TypeError):
                        continue
                    if evt:
                        with LOCK:
                            live_bridged = any(c.live for c in CLIENTS.values())
                        if not live_bridged:
                            publish_event(evt, expected_generation=generation)
        except OSError:
            pass


def find_patch_entry(source):
    marker = '    - id: char-desktop-observer\n'
    first = source.find(marker)
    if first < 0:
        return None
    if source.find(marker, first + len(marker)) >= 0:
        raise ValueError('More than one Char Desktop mount exists')
    rest = source[first + len(marker):]
    m = re.search(r'(?m)^(?:    - id:|\S)', rest)
    end = len(source) if m is None else first + len(marker) + m.start()
    return first, end, source[first:end]


def expected_patch_block():
    return (
        f'    - id: char-desktop-observer\n'
        f'      name: {OBSERVER_MODULE}\n'
        f'      config:\n'
        f'        hookBinary: {HOOK_BINARY}\n'
        f'        eventsFile: {EVENTS}\n'
        f'        feedbackDirectory: {FEEDBACK_DIR}\n'
    )


def inspect_patch():
    try:
        source = PATCH_PATH.read_text() if PATCH_PATH.exists() else ''
        entry = find_patch_entry(source)
        if not entry:
            return {'status': 'notInstalled', 'detail': '请安装 DeepSeek Harness 集成（含魔法气泡支持）。'}
        _, _, block = entry
        matches = (
            f'name: {OBSERVER_MODULE}\n' in block
            and f'eventsFile: {EVENTS}\n' in block
            and f'feedbackDirectory: {FEEDBACK_DIR}\n' in block
        )
        return {
            'status': 'ready' if matches else 'notInstalled',
            'detail': 'DeepSeek Harness 桌面扩展与魔法气泡桥接配置就绪；更新后请重载 Desktop。' if matches else '请更新 DeepSeek Harness 桌面集成以启用魔法气泡。',
        }
    except (OSError, ValueError):
        return {'status': 'unavailable', 'detail': '无法读取 DeepSeek Harness Desktop 配置文件。'}


def maintain_patch(method):
    uninstall = method == 'uninstall'
    source = PATCH_PATH.read_text() if PATCH_PATH.exists() else ''
    entry = find_patch_entry(source)
    backup_dir = SUPPORT / 'integration-backups'
    backup_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    if PATCH_PATH.exists():
        bak = backup_dir / f'deepseek-cordis-{time.time_ns()}.patch.yml.bak'
        bak.write_bytes(PATCH_PATH.read_bytes())
        bak.chmod(0o600)
    if uninstall:
        if entry:
            start, end, _ = entry
            prefix = '- insert:\n'
            if source[:start].endswith(prefix) and not source[end:].startswith('    - id:'):
                start -= len(prefix)
            result = source[:start] + source[end:]
        else:
            result = source
    else:
        FEEDBACK_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(FEEDBACK_DIR, 0o700)
        block = expected_patch_block()
        if entry:
            start, end, _ = entry
            result = source[:start] + block + source[end:]
        else:
            sep = '' if not source or source.endswith('\n') else '\n'
            result = f'{source}{sep}\n- insert:\n{block}' if source.strip() else f'- insert:\n{block}'
    PATCH_PATH.parent.mkdir(parents=True, exist_ok=True)
    mode = (PATCH_PATH.stat().st_mode & 0o777) if PATCH_PATH.exists() else 0o600
    fd, tmp = tempfile.mkstemp(prefix='.char-dsh-', dir=PATCH_PATH.parent)
    try:
        with os.fdopen(fd, 'w') as out:
            os.fchmod(out.fileno(), mode)
            out.write(result)
            out.flush()
            os.fsync(out.fileno())
        os.replace(tmp, PATCH_PATH)
    finally:
        Path(tmp).unlink(missing_ok=True)
    return {
        'status': 'notInstalled' if uninstall else 'reloadRequired',
        'detail': '已移除 DeepSeek Harness 集成；请重载客户端。' if uninstall else '已写入 DeepSeek Harness 魔法气泡扩展配置；请重载或重启客户端。',
    }


def handle(request, deadline):
    global ACTIVE, HOOK_BASELINE, HOOK_GENERATION
    if time.monotonic() >= deadline:
        raise TimeoutError('DeepSeek request deadline')
    method = request['method']
    params = request.get('params') or {}
    if method == 'hello':
        return {
            'protocolVersion': 1,
            'extensions': ['interaction-v1'],
            'feedbackKinds': ['approval', 'questionnaire', 'shortReply'],
        }
    if method == 'inspect':
        return inspect_patch()
    if method == 'start':
        with LOCK:
            if not ACTIVE:
                FEEDBACK_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
                try:
                    os.chmod(FEEDBACK_DIR, 0o700)
                except OSError:
                    pass
                try:
                    info = EVENTS.lstat()
                    HOOK_BASELINE = ((info.st_dev, info.st_ino), info.st_size)
                except OSError:
                    HOOK_BASELINE = (None, 0)
                HOOK_GENERATION += 1
                ACTIVE = True
        return {}
    if method == 'stop':
        with LOCK:
            ACTIVE = False
            HOOK_GENERATION += 1
            for client in CLIENTS.values():
                client.close()
            CLIENTS.clear()
            SESSIONS.clear()
        return {}
    if method in ('install', 'update', 'uninstall'):
        if not MAINTENANCE.acquire(blocking=False):
            raise OSError('DeepSeek maintenance busy')
        try:
            return maintain_patch(method)
        finally:
            MAINTENANCE.release()
    if method == 'feedback.handoff':
        return {}
    if method.startswith('feedback.'):
        req_id = params.get('requestID')
        native_id = params.get('nativeID')
        with LOCK:
            candidates = [
                c for c in CLIENTS.values()
                if c.live and (c.requests.get(req_id) == native_id or native_id in c.sessions)
            ]
            if not candidates:
                candidates = [c for c in CLIENTS.values() if c.live]
        for client in candidates:
            try:
                res = client.request(method, params, deadline)
                if method == 'feedback.check' and res.get('valid') is True:
                    return res
                if method != 'feedback.check' and res.get('status') not in ('expired', 'unknown'):
                    return res
            except OSError:
                continue
        if method == 'feedback.check':
            return {'requestID': req_id, 'revision': params.get('revision'), 'valid': False}
        return {
            'requestID': req_id,
            'revision': params.get('revision'),
            'submissionID': params.get('submissionID'),
            'status': 'unknown' if method == 'feedback.result' else 'expired',
        }
    raise ValueError('Unsupported DeepSeek adapter method')


def close():
    global ACTIVE
    ACTIVE = False
    STOPPING.set()
    with LOCK:
        for client in CLIENTS.values():
            client.close()
        CLIENTS.clear()
        SESSIONS.clear()


if __name__ == '__main__':
    t_mon = threading.Thread(target=monitor_fallback_file, daemon=True)
    t_mon.start()
    t_disc = threading.Thread(target=discover_connections, daemon=True)
    t_disc.start()
    try:
        serve(handle, close, output, frame_limit=LIMIT, error='DeepSeek Harness 操作不可用')
    finally:
        t_disc.join(timeout=1)
        t_mon.join(timeout=1)
