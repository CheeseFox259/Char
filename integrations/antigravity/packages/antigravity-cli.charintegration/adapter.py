import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import select
import shlex
import shutil
import socket
import stat
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True

from char_adapter_runtime import ProtocolOutput, serve
from hook import UUID


CLI_ID = 'com.char.integration.antigravity-cli'
DESKTOP_ID = 'com.char.integration.antigravity-desktop'
PROFILES = {
    CLI_ID: {
        'rootKey': 'cliRoot', 'defaultRoot': '.gemini/antigravity-cli',
        'installRoot': 'antigravity-cli', 'socketPrefix': 'char-agy', 'desktop': False,
    },
    DESKTOP_ID: {
        'rootKey': 'appRoot', 'defaultRoot': '.gemini/antigravity',
        'installRoot': 'antigravity-desktop', 'socketPrefix': 'char-agy-desktop', 'desktop': True,
    },
}
PLUGIN_ID = CLI_ID
HOOKS = ('PreInvocation', 'Stop')
FILE_LIMIT = 1024 * 1024
PACKET_LIMIT = 1024


def fingerprint(content):
    return hashlib.sha256(content).hexdigest()


def read_file(path, limit=FILE_LIMIT):
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return None
    with os.fdopen(descriptor, 'rb') as source:
        if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
            raise ValueError('Expected a regular file')
        content = source.read(limit + 1)
        if len(content) > limit:
            raise ValueError('File too large')
        return content


def atomic_write(path, content, mode=0o600, previous=None):
    descriptor, temporary = tempfile.mkstemp(prefix='.char-agy-', dir=path.parent)
    try:
        with os.fdopen(descriptor, 'wb') as output:
            os.fchmod(output.fileno(), mode)
            output.write(content)
            output.flush()
            os.fsync(output.fileno())
        if read_file(path) != previous:
            raise ValueError('File changed while preparing update')
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def private_directory(path):
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError('Unsafe private directory')


def validated_packet(packet, work_end=PLUGIN_ID):
    if len(packet) > PACKET_LIMIT:
        return None
    try:
        payload = json.loads(packet)
        native_id = payload['nativeID']
        timestamp = payload['timestamp']
        state = payload['state']
        if not UUID.fullmatch(native_id) or not timestamp.endswith('Z'):
            return None
        datetime.datetime.fromisoformat(timestamp[:-1] + '+00:00')
        event = {'workEnd': work_end, 'nativeID': native_id, 'timestamp': timestamp, 'state': state}
        if state == 'stopped' and payload.get('reason') in ('turnEnded', 'failure', 'unclassified'):
            event['reason'] = payload['reason']
        elif state != 'running':
            return None
        return event
    except (KeyError, TypeError, ValueError, AttributeError, RecursionError):
        return None


class Adapter:
    def __init__(self, emit):
        self.emit = emit
        self.lock = threading.Lock()
        self.subscription = None
        self.work_end = os.environ.get('CHAR_WORK_END', PLUGIN_ID)
        if self.work_end not in PROFILES:
            raise ValueError('Unknown Antigravity work end')
        self.profile = PROFILES[self.work_end]
        config = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
        home = Path.home()
        self.hooks = self.config_path(config, 'hooksFile', home / '.gemini/config/hooks.json')
        default_root = home / self.profile['defaultRoot']
        self.client_root = self.config_path(config, self.profile['rootKey'], default_root)
        support = Path(os.environ['CHAR_SUPPORT_DIRECTORY']).resolve()
        self.install_root = support / self.profile['installRoot']
        scope = fingerprint(os.fsencode(support))[:24]
        socket_name = f"{self.profile['socketPrefix']}-{os.getuid()}-{scope}"
        self.socket_path = Path('/tmp') / socket_name / 'events.sock'
        self.content = Path(__file__).with_name('hook.py').read_bytes()
        self.bridge = self.install_root / f'hook-{fingerprint(self.content)[:24]}.py'

    @staticmethod
    def config_path(config, key, default):
        path = Path(config.get(key, str(default))).expanduser()
        if not path.is_absolute() or '..' in path.parts:
            raise ValueError('Expected absolute client paths')
        return path

    def expected_hooks(self):
        block = {}
        for hook in HOOKS:
            command = shlex.join([sys.executable, str(self.bridge), str(self.socket_path), str(self.client_root), hook])
            fallback = shlex.quote('{"decision":"allow"}' if hook == 'Stop' else '{}')
            handler = {'type': 'command', 'timeout': 1,
                       'command': f"{command} 2>/dev/null || printf '%s\\n' {fallback}"}
            block[hook] = [handler]
        return block

    def current_config(self):
        raw = read_file(self.hooks)
        configuration = json.loads(raw.decode('utf-8-sig')) if raw is not None else {}
        if not isinstance(configuration, dict):
            raise ValueError('Expected an object in hooks.json')
        return raw, configuration

    def ownership(self, block):
        content = json.dumps(block, sort_keys=True, separators=(',', ':')).encode()
        return self.install_root / f'owned-{fingerprint(content)}', content

    def owns_block(self, block):
        marker, content = self.ownership(block)
        return read_file(marker) == content

    def client_available(self):
        if self.profile['desktop']:
            return Path('/Applications/Antigravity.app').is_dir()
        return shutil.which('agy') is not None

    def inspect(self):
        label = 'Desktop' if self.profile['desktop'] else 'CLI'
        try:
            _, configuration = self.current_config()
            if self.work_end not in configuration:
                return {'status': 'notInstalled', 'detail': f'请为 Antigravity {label} 安装集成 Hook。'}
            block = configuration[self.work_end]
            if not self.owns_block(block):
                return {'status': 'unavailable', 'detail': 'Antigravity 的同名 Hook 已被修改或不属于 Char。'}
            if block != self.expected_hooks():
                return {'status': 'reloadRequired', 'detail': '请从 Char 的插件菜单更新集成。'}
            helper = read_file(self.bridge)
            if helper is None:
                return {'status': 'reloadRequired', 'detail': 'Hook 脚本缺失，请从 Char 的插件菜单更新集成。'}
            if helper != self.content:
                return {'status': 'unavailable', 'detail': 'Hook 脚本已被修改；Char 不会覆盖。'}
            if not self.client_available():
                detail = '找不到 Antigravity Desktop 应用。' if self.profile['desktop'] else 'Char 的 PATH 中找不到 Antigravity CLI (agy)。'
                return {'status': 'unavailable', 'detail': detail}
            detail = ('Desktop Hook 配置已核对；请重启 Antigravity 后确认加载。' if self.profile['desktop']
                      else 'CLI Hook 配置已核对；新开 agy 会话后，在 /hooks 查看是否加载。')
            return {'status': 'ready', 'detail': detail}
        except (OSError, ValueError, RecursionError):
            return {'status': 'unavailable', 'detail': '无法读取 Antigravity 的 Hook 配置；未修改任何文件。'}

    def maintain(self, method):
        if method != 'uninstall' and not self.client_available():
            raise ValueError('Antigravity client is not available')
        private_directory(self.install_root)
        lock_path = self.install_root.parent / 'antigravity-maintenance.lock'
        lock = os.open(lock_path, os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)
        with os.fdopen(lock, 'wb') as guard:
            fcntl.flock(guard, fcntl.LOCK_EX)
            raw, configuration = self.current_config()
            installed = self.work_end in configuration
            if installed and not self.owns_block(configuration[self.work_end]):
                raise ValueError('The existing Hook does not belong to this plugin')
            if method == 'uninstall':
                if installed:
                    del configuration[self.work_end]
            else:
                block = self.expected_hooks()
                helper = read_file(self.bridge)
                if helper is None:
                    atomic_write(self.bridge, self.content)
                elif helper != self.content:
                    raise ValueError('The installed helper was modified')
                marker, content = self.ownership(block)
                if read_file(marker) is None:
                    atomic_write(marker, content)
                if not self.owns_block(block):
                    raise ValueError('The ownership record was modified')
                if not installed or configuration[self.work_end] != block:
                    configuration[self.work_end] = block
                else:
                    detail = '配置已存在；请重启 Antigravity。' if self.profile['desktop'] else '配置已存在；请新开 agy 会话加载。'
                    return {'status': 'reloadRequired', 'detail': detail}
            if method != 'uninstall' or installed:
                self.hooks.parent.mkdir(parents=True, exist_ok=True)
                mode = 0o600
                if raw is not None:
                    mode = stat.S_IMODE(self.hooks.stat().st_mode) & 0o777
                    backup = self.hooks.with_name(f'{self.hooks.name}.char-{time.time_ns()}.bak')
                    atomic_write(backup, raw)
                content = (json.dumps(configuration, ensure_ascii=False, indent=2) + '\n').encode()
                if len(content) > FILE_LIMIT:
                    raise ValueError('Updated hooks.json is too large')
                atomic_write(self.hooks, content, mode, raw)
        if method == 'uninstall':
            return {'status': 'notInstalled', 'detail': '已移除 Char Hook；保留备份和旧会话的兼容脚本。'}
        detail = '已配置 Hook；请重启 Antigravity。' if self.profile['desktop'] else '已配置 Hook；请新开 agy 会话，在 /hooks 查看。'
        return {'status': 'reloadRequired', 'detail': detail}

    def receive(self, receiver, wake):
        try:
            while True:
                readable, _, _ = select.select([wake, receiver], [], [])
                if wake in readable:
                    return
                packet = receiver.recv(PACKET_LIMIT + 1)
                event = validated_packet(packet, self.work_end)
                if event:
                    self.emit({'event': event})
        except (OSError, TimeoutError):
            self.emit.abort()

    def start(self):
        if self.subscription is not None:
            return
        if self.work_end not in PROFILES or self.inspect()['status'] != 'ready':
            raise ValueError('Antigravity Hook is not ready')
        private_directory(self.socket_path.parent)
        lock = os.open(self.socket_path.with_suffix('.lock'), os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)
        receiver = wake = notify = None
        bound = False
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.socket_path.unlink(missing_ok=True)
            receiver = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
            receiver.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 256 * 1024)
            receiver.bind(str(self.socket_path))
            bound = True
            wake, notify = socket.socketpair()
            worker = threading.Thread(target=self.receive, args=(receiver, wake), daemon=True)
            worker.start()
            self.subscription = worker, receiver, wake, notify, lock
        except BaseException:
            if bound:
                self.socket_path.unlink(missing_ok=True)
            for channel in (receiver, wake, notify):
                if channel is not None:
                    channel.close()
            os.close(lock)
            raise

    def stop(self):
        if self.subscription is None:
            return
        worker, receiver, wake, notify, lock = self.subscription
        self.subscription = None
        notify.close()
        worker.join(timeout=.5)
        wake.close()
        receiver.close()
        try:
            self.socket_path.unlink(missing_ok=True)
        finally:
            os.close(lock)

    def handle(self, request, deadline):
        method = request['method']
        if method == 'hello':
            return {'protocolVersion': 1}
        if not self.lock.acquire(timeout=max(0, deadline - time.monotonic())):
            raise TimeoutError('Antigravity adapter is busy')
        try:
            if method == 'inspect':
                return self.inspect()
            if method in ('install', 'update', 'uninstall'):
                return self.maintain(method)
            if method == 'start':
                self.start()
                return {}
            if method == 'stop':
                self.stop()
                return {}
            raise ValueError('Unknown Antigravity adapter request')
        finally:
            self.lock.release()


os.umask(0o077)
output = ProtocolOutput()
adapter = Adapter(output)
serve(adapter.handle, adapter.stop, output, frame_limit=64 * 1024,
      error='Antigravity 操作失败：请自检并确认 Hook 配置可用、未被其他程序修改。')
