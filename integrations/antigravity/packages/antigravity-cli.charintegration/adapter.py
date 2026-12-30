import fcntl
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import stat
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent
if not (ROOT / 'char_adapter_runtime.py').is_file():
    sys.path.insert(0, str(ROOT.parent / 'native'))

from char_adapter_runtime import ProtocolOutput, serve
from char_hook_feedback import HookFeedbackBroker, private_socket_directory


PLUGIN_ID = 'com.char.integration.antigravity-cli'
FILE_LIMIT = 1024 * 1024
QUESTION_MATCHER = 'ask_question|ask_user'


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


def _reject_submission(_record, _answers):
    raise ValueError('Antigravity CLI does not support inline feedback submission')


class Adapter:
    def __init__(self, emit):
        self.emit = emit
        self.lock = threading.RLock()
        self.work_end = os.environ.get('CHAR_WORK_END', PLUGIN_ID)
        config = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
        home = Path.home()
        self.hooks = self.config_path(config, 'hooksFile', home / '.gemini/config/hooks.json')
        self.cli_root = self.config_path(config, 'cliRoot', home / '.gemini/antigravity-cli')
        support = Path(os.environ['CHAR_SUPPORT_DIRECTORY']).resolve()
        self.install_root = support / 'antigravity-cli'
        scope = fingerprint(os.fsencode(support))[:24]
        self.socket_path = Path('/tmp') / f'char-agy-{os.getuid()}-{scope}' / 'events.sock'
        hook_source = ROOT / 'hook.py'
        if not hook_source.is_file():
            hook_source = ROOT / 'client-extension/hook.py'
        self.content = hook_source.read_bytes()
        self.bridge = self.install_root / f'hook-{fingerprint(self.content)[:24]}.py'
        self.broker = HookFeedbackBroker(
            PLUGIN_ID,
            self.socket_path,
            self.emit,
            _reject_submission,
            emit_intervention_on_accept=False,
        )

    @staticmethod
    def config_path(config, key, default):
        path = Path(config.get(key, str(default))).expanduser()
        if not path.is_absolute() or '..' in path.parts:
            raise ValueError('Expected absolute client paths')
        return path

    def expected_hooks(self):
        block = {}
        for hook in ('PreInvocation', 'Stop'):
            command = shlex.join([sys.executable, str(self.bridge), str(self.socket_path), str(self.cli_root), hook])
            fallback = shlex.quote('{"decision":"allow"}' if hook == 'Stop' else '{}')
            block[hook] = [{
                'type': 'command',
                'timeout': 1,
                'command': f"{command} 2>/dev/null || printf '%s\\n' {fallback}",
            }]
        pre_cmd = shlex.join([
            sys.executable, str(self.bridge), str(self.socket_path), str(self.cli_root), 'PreToolUse',
        ])
        pre_fallback = shlex.quote('{"decision":"allow"}')
        block['PreToolUse'] = [{
            'matcher': QUESTION_MATCHER,
            'hooks': [{
                'type': 'command',
                'timeout': 1,
                'command': f"{pre_cmd} 2>/dev/null || printf '%s\\n' {pre_fallback}",
            }],
        }]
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

    def inspect(self):
        try:
            _, configuration = self.current_config()
            if PLUGIN_ID not in configuration:
                return {'status': 'notInstalled', 'detail': '请为 Antigravity CLI 安装集成 Hook（含提问提醒与 Warp 精准跳转）。'}
            block = configuration[PLUGIN_ID]
            if not self.owns_block(block):
                return {'status': 'unavailable', 'detail': 'Antigravity 的同名 Hook 已被修改或不属于 Char。'}
            if block != self.expected_hooks():
                return {'status': 'reloadRequired', 'detail': '请从 Char 的插件菜单更新集成以加载最新 CLI Hook 配置。'}
            helper = read_file(self.bridge)
            if helper is None:
                return {'status': 'reloadRequired', 'detail': 'Hook 脚本缺失，请从 Char 的插件菜单更新集成。'}
            if helper != self.content:
                return {'status': 'unavailable', 'detail': 'Hook 脚本已被修改；Char 不会覆盖。'}
            if not shutil.which('agy'):
                return {'status': 'unavailable', 'detail': 'Char 的 PATH 中找不到 Antigravity CLI (agy)。'}
            return {'status': 'ready', 'detail': 'CLI Hook 已核对（支持运行/结束/提问提醒与 Warp 精准跳转）；新开 agy 会话后在 /hooks 查看。'}
        except (OSError, ValueError, RecursionError):
            return {'status': 'unavailable', 'detail': '无法读取 Antigravity 的 Hook 配置；未修改任何文件。'}

    def maintain(self, method):
        if method != 'uninstall' and not shutil.which('agy'):
            raise ValueError('agy is not available')
        private_socket_directory(self.install_root)
        lock = os.open(self.install_root / 'maintenance.lock', os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)
        with os.fdopen(lock, 'wb') as guard:
            fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
            raw, configuration = self.current_config()
            installed = PLUGIN_ID in configuration
            if installed and not self.owns_block(configuration[PLUGIN_ID]):
                raise ValueError('The existing Hook does not belong to this plugin')
            if method == 'uninstall':
                if installed:
                    del configuration[PLUGIN_ID]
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
                if not installed or configuration[PLUGIN_ID] != block:
                    configuration[PLUGIN_ID] = block
                else:
                    return {'status': 'reloadRequired', 'detail': '配置已存在；请新开 agy 会话加载。'}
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
        return {'status': 'reloadRequired', 'detail': '已配置 CLI Hook；请新开 agy 会话，在 /hooks 查看。'}

    def start(self):
        if self.work_end != PLUGIN_ID or self.inspect()['status'] != 'ready':
            raise ValueError('Antigravity CLI Hook is not ready')
        self.broker.start()

    def stop(self):
        self.broker.stop()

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


if __name__ == '__main__':
    os.umask(0o077)
    output = ProtocolOutput()
    adapter = Adapter(output)
    serve(adapter.handle, adapter.stop, output, frame_limit=256 * 1024,
          error='Antigravity CLI 操作失败：请自检并确认 Hook 配置可用、未被其他程序修改。')
