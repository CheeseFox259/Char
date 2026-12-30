#!/usr/bin/env python3
"""Char Codex CLI capability adapter (monitor, lifecycle, Magic Bubble approval)."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shlex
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

WORK_END = 'codexCLI'
EVENTS = (
    'SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PermissionRequest',
    'PostToolUse', 'Stop', 'Interrupt', 'SessionEnd',
)
HOOK_TIMEOUT_SECONDS = 125
FILE_LIMIT = 1024 * 1024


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
    descriptor, temporary = tempfile.mkstemp(prefix='.char-codex-cli-', dir=path.parent)
    try:
        with os.fdopen(descriptor, 'wb') as output:
            os.fchmod(output.fileno(), mode)
            output.write(content)
            output.flush()
            os.fsync(output.fileno())
        if previous is not None and read_file(path) != previous:
            raise ValueError('hooks.json changed concurrently')
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def is_owned_command(command, install_root):
    if not isinstance(command, str):
        return False
    if 'CHAR_CODEX_CLI_HOOK=1' in command:
        return True
    try:
        tokens = shlex.split(command)
    except ValueError:
        return False
    if len(tokens) == 3 and tokens[0].startswith('CHAR_HOOK_EVENTS=') and Path(tokens[1]).name == 'char-hook' and tokens[2] == '--codex':
        return True
    return str(install_root) in command


def format_codex_submission(_record, answers):
    decision = answers.get('decision')
    if not isinstance(decision, dict) or len(answers) != 1:
        raise ValueError('Invalid approval answers')
    selected = decision.get('selected') or []
    if decision.get('text') or not isinstance(selected, list) or len(selected) != 1:
        raise ValueError('Expected single approval choice')
    # Strictly follows Codex 0.175.0 permission-request.command.output JSON Schema:
    # interrupt=true, updatedInput, and updatedPermissions fail closed if present.
    if selected[0] == 'allow':
        payload = {
            'hookSpecificOutput': {
                'hookEventName': 'PermissionRequest',
                'decision': {'behavior': 'allow'},
            }
        }
        return json.dumps(payload, ensure_ascii=False, separators=(',', ':'))
    if selected[0] == 'deny':
        payload = {
            'hookSpecificOutput': {
                'hookEventName': 'PermissionRequest',
                'decision': {'behavior': 'deny', 'message': '已在 Char 魔法气泡中拒绝本次命令。'},
            }
        }
        return json.dumps(payload, ensure_ascii=False, separators=(',', ':'))
    raise ValueError('Unsupported Codex approval choice')


class Adapter:
    def __init__(self, emit):
        self.emit = emit
        self.lock = threading.RLock()
        config = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
        home = Path.home()
        codex_home = Path(os.environ.get('CODEX_HOME', str(home / '.codex'))).expanduser()
        self.hooks_path = self._config_path(config, 'hooksFile', codex_home / 'hooks.json')
        support = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(home / 'Library/Application Support/Char'))).resolve()
        self.install_root = support / 'codex-cli'
        scope = fingerprint(os.fsencode(support))[:24]
        self.socket_path = Path('/tmp') / f'char-codex-cli-{os.getuid()}-{scope}' / 'feedback.sock'
        self.content = (ROOT / 'hook.py').read_bytes()
        self.bridge = self.install_root / f'hook-{fingerprint(self.content)[:24]}.py'
        self.broker = HookFeedbackBroker(
            WORK_END,
            self.socket_path,
            self.emit,
            format_codex_submission,
            emit_intervention_on_accept=False,
        )

    @staticmethod
    def _config_path(config, key, default):
        path = Path(config.get(key) or str(default)).expanduser()
        if not path.is_absolute() or '..' in path.parts:
            raise ValueError('Expected absolute client path')
        return path

    def hook_handler_for(self, event):
        interactive = event == 'PermissionRequest'
        wait = HOOK_TIMEOUT_SECONDS - 10 if interactive else 1
        cmd = f"CHAR_CODEX_CLI_HOOK=1 {shlex.join([sys.executable, '-B', str(self.bridge), str(self.socket_path), str(wait)])} 2>/dev/null || true"
        handler = {'type': 'command', 'command': cmd}
        if interactive:
            handler['timeout'] = HOOK_TIMEOUT_SECONDS
        return handler

    def current_settings(self):
        raw = read_file(self.hooks_path)
        settings = json.loads(raw.decode('utf-8-sig')) if raw is not None else {}
        if not isinstance(settings, dict):
            raise ValueError('hooks.json root must be an object')
        hooks = settings.get('hooks', {})
        if not isinstance(hooks, dict):
            raise ValueError('hooks.json hooks must be an object')
        return raw, settings

    def inspect(self):
        try:
            _, settings = self.current_settings()
            hooks = settings.get('hooks') or {}
            helper = read_file(self.bridge)
            for event in EVENTS:
                expected = self.hook_handler_for(event)
                entries = hooks.get(event)
                if not isinstance(entries, list):
                    return {'status': 'notInstalled', 'detail': '请安装或更新 Codex CLI 集成（含魔法气泡审批）。'}
                matches = [
                    h for group in entries if isinstance(group, dict)
                    for h in (group.get('hooks') or [])
                    if isinstance(h, dict) and h == expected
                ]
                owned = [
                    h for group in entries if isinstance(group, dict)
                    for h in (group.get('hooks') or [])
                    if isinstance(h, dict) and is_owned_command(h.get('command'), self.install_root)
                ]
                if len(matches) != 1 or len(owned) != 1:
                    return {'status': 'notInstalled', 'detail': '请安装或更新 Codex CLI 集成以启用魔法气泡审批。'}
            if helper != self.content:
                return {'status': 'reloadRequired' if helper is None else 'unavailable',
                        'detail': 'Hook 脚本缺失或已被外部修改。'}
            return {
                'status': 'ready',
                'detail': 'Codex CLI Hook 与魔法气泡审批已就绪（仅作用于本地 CLI 根会话；首次或更新后若交互式 codex 提示“Hooks need review”，需选择“Trust all and continue”后 Hook 才会执行）。',
            }
        except (OSError, ValueError):
            return {'status': 'unavailable', 'detail': '无法读取 Codex hooks.json；未修改任何文件。'}

    def maintain(self, method):
        private_socket_directory(self.install_root)
        lock_fd = os.open(self.install_root / 'maintenance.lock', os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)
        with os.fdopen(lock_fd, 'wb') as guard:
            fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
            raw, settings = self.current_settings()
            hooks = settings.setdefault('hooks', {})
            for event, entries in list(hooks.items()):
                if not isinstance(entries, list):
                    raise ValueError(f'hooks.{event} must be an array')
                cleaned_groups = []
                for group in entries:
                    if not isinstance(group, dict) or not isinstance(group.get('hooks'), list):
                        cleaned_groups.append(group)
                        continue
                    remaining = [
                        h for h in group['hooks']
                        if not (isinstance(h, dict) and is_owned_command(h.get('command'), self.install_root))
                    ]
                    if remaining:
                        cleaned_groups.append({**group, 'hooks': remaining})
                if cleaned_groups:
                    hooks[event] = cleaned_groups
                else:
                    hooks.pop(event, None)

            if method != 'uninstall':
                helper = read_file(self.bridge)
                if helper is None:
                    atomic_write(self.bridge, self.content)
                elif helper != self.content:
                    raise ValueError('Installed Codex CLI hook script was modified externally')
                for event in EVENTS:
                    entries = hooks.setdefault(event, [])
                    entries.append({'hooks': [self.hook_handler_for(event)]})
            elif not hooks:
                settings.pop('hooks', None)

            self.hooks_path.parent.mkdir(parents=True, exist_ok=True)
            mode = 0o600
            if raw is not None:
                mode = stat.S_IMODE(self.hooks_path.stat().st_mode) & 0o777
                backup_dir = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(self.install_root.parent))) / 'integration-backups'
                private_socket_directory(backup_dir)
                atomic_write(backup_dir / f'codex-hooks-{time.time_ns()}.json.bak', raw)
            rendered = (json.dumps(settings, ensure_ascii=False, indent=2) + '\n').encode()
            if len(rendered) > FILE_LIMIT:
                raise ValueError('Updated hooks.json exceeds size limit')
            atomic_write(self.hooks_path, rendered, mode, raw)

        if method == 'uninstall':
            return {'status': 'notInstalled', 'detail': '已移除 Char 的 Codex CLI Hook；保留备份与其他用户配置。'}
        return {
            'status': 'reloadRequired',
            'detail': '已配置 Codex CLI Hook 与魔法气泡审批；请在终端打开交互式 codex，若出现“Hooks need review”请选择“Trust all and continue”完成原生信任授权。',
        }

    def handle(self, request, deadline):
        method = request['method']
        params = request.get('params') or {}
        if method == 'hello':
            return {
                'protocolVersion': 1,
                'extensions': ['interaction-v1'],
                'feedbackKinds': ['approval'],
            }
        if method.startswith('feedback.'):
            return self.broker.handle_feedback(method, params, deadline)
        if not self.lock.acquire(timeout=max(0, deadline - time.monotonic())):
            raise TimeoutError('Codex CLI adapter busy')
        try:
            if method == 'inspect':
                return self.inspect()
            if method in ('install', 'update', 'uninstall'):
                return self.maintain(method)
            if method == 'start':
                if self.inspect()['status'] != 'ready':
                    raise ValueError('Codex CLI hooks are not installed')
                self.broker.start()
                return {}
            if method == 'stop':
                self.broker.stop()
                return {}
            raise ValueError('Unsupported Codex CLI adapter request')
        finally:
            self.lock.release()

    def stop(self):
        self.broker.stop()


if __name__ == '__main__':
    os.umask(0o077)
    output = ProtocolOutput()
    adapter = Adapter(output)
    serve(adapter.handle, adapter.stop, output, frame_limit=256 * 1024,
          error='Codex CLI 操作失败：请自检并检查 ~/.codex/hooks.json。')
