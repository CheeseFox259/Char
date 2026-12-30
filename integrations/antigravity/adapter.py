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


CLI_ID = 'com.char.integration.antigravity-cli'
DESKTOP_ID = 'com.char.integration.antigravity-desktop'
PLUGIN_ID = CLI_ID
PROFILES = {
    CLI_ID: {
        'rootKey': 'cliRoot',
        'defaultRoot': '.gemini/antigravity-cli',
        'installRoot': 'antigravity-cli',
        'socketPrefix': 'char-agy',
        'desktop': False,
    },
    DESKTOP_ID: {
        'rootKey': 'appRoot',
        'defaultRoot': '.gemini/antigravity',
        'installRoot': 'antigravity-desktop',
        'socketPrefix': 'char-agy-desktop',
        'desktop': True,
    },
}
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
    raise ValueError('Antigravity does not support inline feedback submission')


class Adapter:
    def __init__(self, emit):
        self.emit = emit
        self.lock = threading.RLock()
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
        hook_source = ROOT / 'hook.py'
        if not hook_source.is_file():
            hook_source = ROOT / 'client-extension/hook.py'
        self.content = hook_source.read_bytes()
        self.bridge = self.install_root / f'hook-{fingerprint(self.content)[:24]}.py'
        self.broker = HookFeedbackBroker(
            self.work_end,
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
            command = shlex.join([
                sys.executable,
                str(self.bridge),
                str(self.socket_path),
                str(self.client_root),
                hook,
                self.work_end,
            ])
            fallback = shlex.quote('{"decision":"allow"}' if hook == 'Stop' else '{}')
            block[hook] = [{
                'type': 'command',
                'timeout': 1,
                'command': f"{command} 2>/dev/null || printf '%s\\n' {fallback}",
            }]
        pre_cmd = shlex.join([
            sys.executable,
            str(self.bridge),
            str(self.socket_path),
            str(self.client_root),
            'PreToolUse',
            self.work_end,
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
                return {'status': 'reloadRequired', 'detail': f'请从 Char 的插件卡片更新集成以加载最新 {label} Hook 配置。'}
            helper = read_file(self.bridge)
            if helper is None:
                return {'status': 'reloadRequired', 'detail': 'Hook 脚本缺失，请从 Char 的插件卡片更新集成。'}
            if helper != self.content:
                return {'status': 'unavailable', 'detail': 'Hook 脚本已被修改；Char 不会覆盖。'}
            if not self.client_available():
                detail = '找不到 Antigravity Desktop 应用。' if self.profile['desktop'] else 'Char 的 PATH 中找不到 Antigravity CLI (agy)。'
                return {'status': 'unavailable', 'detail': detail}
            detail = (
                'Desktop Hook 已核对（支持运行/结束/失败/提问提醒）；请重启 Antigravity 后确认加载。'
                if self.profile['desktop']
                else 'CLI Hook 已核对（支持运行/结束/失败/提问提醒与 Warp 精准跳转）；新开 agy 会话后在 /hooks 查看。'
            )
            return {'status': 'ready', 'detail': detail}
        except (OSError, ValueError, RecursionError):
            return {'status': 'unavailable', 'detail': '无法读取 Antigravity 的 Hook 配置；未修改任何文件。'}

    def maintain(self, method):
        if method != 'uninstall' and not self.client_available():
            raise ValueError('Antigravity client is not available')
        private_socket_directory(self.install_root)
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
        detail = '已配置 Desktop Hook；请重启 Antigravity。' if self.profile['desktop'] else '已配置 CLI Hook；请新开 agy 会话，在 /hooks 查看。'
        return {'status': 'reloadRequired', 'detail': detail}

    def start(self):
        if self.work_end not in PROFILES or self.inspect()['status'] != 'ready':
            raise ValueError('Antigravity Hook is not ready')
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
          error='Antigravity 操作失败：请自检并确认 Hook 配置可用、未被其他程序修改。')
