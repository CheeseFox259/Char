#!/usr/bin/env python3
"""Codex CLI hook bridge for Char monitoring and Magic Bubble approval."""
import datetime
import json
import os
from pathlib import Path
import re
import socket
import sys
import uuid

WARP_HEX = re.compile(r'[0-9a-fA-F]{32}')
INPUT_LIMIT = 1024 * 1024
WORK_END = 'codexCLI'


def read_codex_session_meta(transcript_path):
    try:
        with open(transcript_path, 'rb') as handle:
            chunk = handle.read(128000)
        first = chunk.split(b'\n', 1)[0]
        if not first:
            return None
        record = json.loads(first)
        if not isinstance(record, dict) or record.get('type') != 'session_meta':
            return None
        payload = record.get('payload')
        if not isinstance(payload, dict):
            return None
        session_id = payload.get('id') or payload.get('session_id')
        if not isinstance(session_id, str) or not session_id:
            return None
        originator = str(payload.get('originator') or '').lower()
        is_desktop = 'desktop' in originator
        source = payload.get('source')
        remote = source in ('remote', 'cloud') or payload.get('thread_source') == 'remote'
        child = (
            payload.get('parent_thread_id') is not None
            or payload.get('agent_path') is not None
            or payload.get('thread_source') == 'subagent'
            or isinstance(source, dict)
        )
        return {
            'id': session_id,
            'isCLI': not is_desktop,
            'isLocalRoot': not remote and not child,
            'projectPath': payload.get('cwd') if isinstance(payload.get('cwd'), str) else None,
        }
    except (OSError, ValueError, TypeError):
        return None


def terminal_target(record, source_path, fallback_cwd, env):
    target = {
        'bundleIdentifier': 'dev.warp.Warp-Stable',
        'sourcePath': source_path,
        'terminalIdentityObserved': True,
    }
    cwd = record.get('cwd') if isinstance(record.get('cwd'), str) and record.get('cwd') else fallback_cwd
    if cwd:
        target['projectPath'] = cwd
    name = record.get('session_name') or record.get('session_title')
    if isinstance(name, str) and name.strip():
        target['sessionName'] = name.strip()
    pane = record.get('tmux_pane') or record.get('tmuxPaneID') or env.get('TMUX_PANE')
    if isinstance(pane, str) and pane:
        target['tmuxPaneID'] = pane
    if isinstance(record.get('pid'), int):
        target['processID'] = record['pid']
    uuid_val = env.get('WARP_TERMINAL_SESSION_UUID', '')
    focus = env.get('WARP_FOCUS_URL', '')
    if env.get('TERM_PROGRAM') == 'WarpTerminal' and WARP_HEX.fullmatch(uuid_val):
        if focus == f'warposs://session/{uuid_val}':
            target['bundleIdentifier'] = 'dev.warp.WarpOss'
        elif focus == f'warp://session/{uuid_val}':
            target['bundleIdentifier'] = 'dev.warp.Warp-Stable'
        else:
            return target
        if not env.get('TMUX') and not target.get('tmuxPaneID'):
            target['terminalSessionUUID'] = uuid_val.lower()
    return target


def summarize_tool(tool_name, tool_input):
    if isinstance(tool_input, dict):
        cmd = tool_input.get('command') or tool_input.get('cmd')
        if isinstance(cmd, list):
            cmd = ' '.join(str(x) for x in cmd)
        if isinstance(cmd, str) and cmd:
            return f'允许 Codex CLI 执行以下命令？（{tool_name}）', cmd[:4000]
        for key in ('file_path', 'path', 'patch'):
            if isinstance(tool_input.get(key), str) and tool_input[key]:
                return f'允许 Codex CLI 执行 {tool_name}？', str(tool_input[key])[:3000]
        return f'允许 Codex CLI 执行 {tool_name}？', json.dumps(tool_input, ensure_ascii=False, indent=2)[:2000]
    if isinstance(tool_input, str) and tool_input:
        return f'允许 Codex CLI 执行 {tool_name}？', tool_input[:3000]
    return f'允许 Codex CLI 执行 {tool_name}？', ''


def build_message(record, timestamp, env):
    native_id = record.get('session_id')
    transcript = record.get('transcript_path')
    kind = record.get('hook_event_name')
    if (not isinstance(native_id, str) or not native_id
            or not isinstance(transcript, str) or not transcript
            or '/subagents/' in transcript or not isinstance(kind, str)):
        return None
    meta = read_codex_session_meta(transcript)
    if not meta or meta['id'] != native_id or not meta['isLocalRoot'] or not meta['isCLI']:
        return None
    target = terminal_target(record, transcript, meta.get('projectPath'), env)

    if kind == 'PermissionRequest':
        tool_name = record.get('tool_name') if isinstance(record.get('tool_name'), str) and record.get('tool_name') else 'Tool'
        prompt, detail = summarize_tool(tool_name, record.get('tool_input'))
        turn_id = record.get('turn_id') if isinstance(record.get('turn_id'), str) else ''
        request_id = f'codex-cli-perm-{native_id}-{turn_id}-{uuid.uuid4()}'[:512]
        feedback = {
            'workEnd': WORK_END,
            'nativeID': native_id,
            'requestID': request_id,
            'revision': str(uuid.uuid4()),
            'stoppedAt': timestamp,
            'kind': 'approval',
            'title': f'Codex CLI · {tool_name}',
            'detail': detail,
            'questions': [{
                'id': 'decision',
                'prompt': prompt,
                'options': [
                    {'id': 'allow', 'title': '允许本次执行', 'detail': '向 PermissionRequest 返回 behavior="allow"'},
                    {'id': 'deny', 'title': '拒绝', 'detail': '向 PermissionRequest 返回 behavior="deny"'},
                ],
                'multiple': False,
                'required': True,
                'allowsText': False,
                'defaults': [],
            }],
        }
        event = {
            'workEnd': WORK_END,
            'nativeID': native_id,
            'timestamp': timestamp,
            'state': 'stopped',
            'reason': 'approval',
            'target': target,
        }
        return {
            'kind': 'feedback',
            'event': event,
            'feedback': feedback,
            'context': {'toolName': tool_name, 'turnID': turn_id},
        }

    state = None
    reason = None
    if kind in ('SessionStart', 'UserPromptSubmit', 'PostToolUse'):
        state = 'running'
    elif kind == 'PreToolUse':
        if record.get('tool_name') in ('request_user_input', 'request_user_input_async'):
            state, reason = 'stopped', 'question'
        else:
            state = 'running'
    elif kind == 'Stop':
        state, reason = 'stopped', 'turnEnded'
    elif kind == 'Interrupt':
        state, reason = 'stopped', 'unclassified'
    elif kind == 'SessionEnd':
        state = 'closed'
    else:
        return None

    event = {
        'workEnd': WORK_END,
        'nativeID': native_id,
        'timestamp': timestamp,
        'state': state,
        'target': target,
    }
    if reason:
        event['reason'] = reason
    return {'kind': 'event', 'event': event}


def exchange(socket_path, message, wait_seconds=115.0):
    kind = message.get('kind')
    raw = (json.dumps(message, ensure_ascii=False, separators=(',', ':')) + '\n').encode()
    if len(raw) > 256 * 1024:
        return False
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(0.15)
        client.connect(socket_path)
        client.sendall(raw)
        client.settimeout(0.25 if kind == 'event' else wait_seconds)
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


def main():
    socket_path = sys.argv[1]
    wait_seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 115.0
    try:
        raw = sys.stdin.buffer.read(INPUT_LIMIT + 1)
        if len(raw) > INPUT_LIMIT:
            return
        record = json.loads(raw)
        if not isinstance(record, dict):
            return
        timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
        message = build_message(record, timestamp, os.environ)
        if message is not None:
            exchange(socket_path, message, wait_seconds=wait_seconds)
    except (AttributeError, OSError, ValueError, TypeError, RecursionError):
        pass


if __name__ == '__main__':
    main()
