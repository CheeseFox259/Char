#!/usr/bin/env python3
"""Char Claude Code CLI capability adapter (monitor, lifecycle, intervention, Magic Bubble feedback)."""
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

WORK_END = 'claudeCode'
EVENTS = (
    'SessionStart', 'UserPromptSubmit', 'UserPromptExpansion',
    'PreToolUse', 'PostToolUse', 'PostToolUseFailure',
    'PermissionRequest', 'Elicitation', 'ElicitationResult',
    'Notification', 'Stop', 'StopFailure', 'SessionEnd',
)
INTERACTIVE_EVENTS = ('PreToolUse', 'PermissionRequest')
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
    descriptor, temporary = tempfile.mkstemp(prefix='.char-claude-', dir=path.parent)
    try:
        with os.fdopen(descriptor, 'wb') as output:
            os.fchmod(output.fileno(), mode)
            output.write(content)
            output.flush()
            os.fsync(output.fileno())
        if previous is not None and read_file(path) != previous:
            raise ValueError('Settings changed concurrently')
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def is_owned_command(command, install_root):
    if not isinstance(command, str):
        return False
    if 'CHAR_CLAUDE_HOOK=1' in command:
        return True
    try:
        tokens = shlex.split(command)
    except ValueError:
        return False
    if len(tokens) == 2 and tokens[0].startswith('CHAR_HOOK_EVENTS=') and Path(tokens[1]).name == 'char-hook':
        return True
    return str(install_root) in command


def format_claude_submission(record, answers):
    ctx = record.context
    hook_event = ctx.get('hookEventName')
    if hook_event == 'PermissionRequest':
        decision = answers.get('decision')
        if not isinstance(decision, dict) or len(answers) != 1:
            raise ValueError('Invalid approval answers')
        selected = decision.get('selected') or []
        if decision.get('text') or not isinstance(selected, list) or len(selected) != 1:
            raise ValueError('Expected single approval choice')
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
                    'decision': {'behavior': 'deny', 'message': '已在 Char 魔法气泡中拒绝本次操作。'},
                }
            }
            return json.dumps(payload, ensure_ascii=False, separators=(',', ':'))
        raise ValueError('Unsupported approval option')

    if hook_event == 'PreToolUse' and ctx.get('toolName') == 'AskUserQuestion':
        specs = ctx.get('questionSpecs')
        tool_input = ctx.get('toolInput')
        if not isinstance(specs, list) or not specs or not isinstance(tool_input, dict):
            raise ValueError('Missing AskUserQuestion context')
        if not isinstance(answers, dict) or set(answers.keys()) - {s['id'] for s in specs}:
            raise ValueError('Unexpected question IDs')
        resolved = {}
        for spec in specs:
            ans = answers.get(spec['id'])
            if not isinstance(ans, dict):
                raise ValueError('Missing question answer')
            selected = ans.get('selected') or []
            custom = (ans.get('text') or '').strip() if ans.get('text') is not None else ''
            if not isinstance(selected, list) or len(custom.encode('utf-8')) > 32768:
                raise ValueError('Malformed question answer')
            labels = []
            option_labels = spec['optionLabels']
            for opt_id in selected:
                if opt_id not in option_labels:
                    raise ValueError('Unknown option ID')
                labels.append(option_labels[opt_id])
            if spec['multiple']:
                parts = list(labels)
                if custom:
                    parts.append(custom)
                if not parts:
                    raise ValueError('At least one answer required')
                resolved[spec['question']] = ', '.join(parts)
            else:
                if labels and custom:
                    raise ValueError('Single choice does not combine option and custom text')
                if len(labels) == 1:
                    resolved[spec['question']] = labels[0]
                elif custom:
                    resolved[spec['question']] = custom
                else:
                    raise ValueError('Answer required')
        payload = {
            'hookSpecificOutput': {
                'hookEventName': 'PreToolUse',
                'permissionDecision': 'allow',
                'updatedInput': {**tool_input, 'answers': resolved},
            }
        }
        return json.dumps(payload, ensure_ascii=False, separators=(',', ':'))

    raise ValueError('Unsupported Claude hook submission')


class Adapter:
    def __init__(self, emit):
        self.emit = emit
        self.lock = threading.RLock()
        config = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
        home = Path.home()
        self.settings_path = self._config_path(config, 'settingsFile', home / '.claude/settings.json')
        support = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(home / 'Library/Application Support/Char'))).resolve()
        self.install_root = support / 'claude-code'
        scope = fingerprint(os.fsencode(support))[:24]
        self.socket_path = Path('/tmp') / f'char-claude-{os.getuid()}-{scope}' / 'feedback.sock'
        self.content = (ROOT / 'hook.py').read_bytes()
        self.bridge = self.install_root / f'hook-{fingerprint(self.content)[:24]}.py'
        self.broker = HookFeedbackBroker(
            WORK_END,
            self.socket_path,
            self.emit,
            format_claude_submission,
            emit_intervention_on_accept=True,
        )

    @staticmethod
    def _config_path(config, key, default):
        path = Path(config.get(key) or str(default)).expanduser()
        if not path.is_absolute() or '..' in path.parts:
            raise ValueError('Expected absolute client path')
        return path

    def hook_handler_for(self, event):
        wait = HOOK_TIMEOUT_SECONDS - 10 if event in INTERACTIVE_EVENTS else 1
        cmd = f"CHAR_CLAUDE_HOOK=1 {shlex.join([sys.executable, '-B', str(self.bridge), str(self.socket_path), str(wait)])} 2>/dev/null || true"
        handler = {'type': 'command', 'command': cmd}
        if event in INTERACTIVE_EVENTS:
            handler['timeout'] = HOOK_TIMEOUT_SECONDS
        return handler

    def current_settings(self):
        raw = read_file(self.settings_path)
        settings = json.loads(raw.decode('utf-8-sig')) if raw is not None else {}
        if not isinstance(settings, dict):
            raise ValueError('settings.json root must be an object')
        hooks = settings.get('hooks', {})
        if not isinstance(hooks, dict):
            raise ValueError('settings.hooks must be an object')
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
                    return {'status': 'notInstalled', 'detail': '请安装或更新 Claude Code 集成（含魔法气泡支持）。'}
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
                    return {'status': 'notInstalled', 'detail': '请安装或更新 Claude Code 集成以启用魔法气泡。'}
            if helper != self.content:
                return {'status': 'reloadRequired' if helper is None else 'unavailable',
                        'detail': 'Hook 脚本缺失或已被外部修改。'}
            return {'status': 'ready', 'detail': 'Claude Code Hook 与魔法气泡（审批 + 问卷）已就绪。'}
        except (OSError, ValueError):
            return {'status': 'unavailable', 'detail': '无法读取 Claude Code 的 settings.json；未修改任何文件。'}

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
                    raise ValueError('Installed Claude hook script was modified externally')
                for event in EVENTS:
                    entries = hooks.setdefault(event, [])
                    entries.append({'hooks': [self.hook_handler_for(event)]})
            elif not hooks:
                settings.pop('hooks', None)

            self.settings_path.parent.mkdir(parents=True, exist_ok=True)
            mode = 0o600
            if raw is not None:
                mode = stat.S_IMODE(self.settings_path.stat().st_mode) & 0o777
                backup_dir = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(self.install_root.parent))) / 'integration-backups'
                private_socket_directory(backup_dir)
                atomic_write(backup_dir / f'claude-settings-{time.time_ns()}.json.bak', raw)
            rendered = (json.dumps(settings, ensure_ascii=False, indent=2) + '\n').encode()
            if len(rendered) > FILE_LIMIT:
                raise ValueError('Updated settings.json exceeds size limit')
            atomic_write(self.settings_path, rendered, mode, raw)

        if method == 'uninstall':
            return {'status': 'notInstalled', 'detail': '已移除 Char 的 Claude Code Hook；保留备份与其他用户配置。'}
        return {'status': 'ready', 'detail': '已更新 Claude Code Hook 与魔法气泡；新事件立即生效。'}

    def handle(self, request, deadline):
        method = request['method']
        params = request.get('params') or {}
        if method == 'hello':
            return {
                'protocolVersion': 1,
                'extensions': ['interaction-v1'],
                'feedbackKinds': ['approval', 'questionnaire'],
            }
        if method.startswith('feedback.'):
            return self.broker.handle_feedback(method, params, deadline)
        if not self.lock.acquire(timeout=max(0, deadline - time.monotonic())):
            raise TimeoutError('Claude Code adapter busy')
        try:
            if method == 'inspect':
                return self.inspect()
            if method in ('install', 'update', 'uninstall'):
                return self.maintain(method)
            if method == 'start':
                if self.inspect()['status'] != 'ready':
                    raise ValueError('Claude Code hooks are not installed')
                self.broker.start()
                return {}
            if method == 'stop':
                self.broker.stop()
                return {}
            raise ValueError('Unsupported Claude Code adapter request')
        finally:
            self.lock.release()

    def stop(self):
        self.broker.stop()


if __name__ == '__main__':
    os.umask(0o077)
    output = ProtocolOutput()
    adapter = Adapter(output)
    serve(adapter.handle, adapter.stop, output, frame_limit=256 * 1024,
          error='Claude Code 操作失败：请自检并检查 ~/.claude/settings.json。')
