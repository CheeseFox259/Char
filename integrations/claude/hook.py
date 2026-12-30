#!/usr/bin/env python3
"""Claude Code CLI hook bridge for Char monitoring, intervention, and Magic Bubble."""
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
WORK_END = 'claudeCode'


def terminal_target(record, source_path, env):
    target = {
        'bundleIdentifier': 'dev.warp.Warp-Stable',
        'sourcePath': source_path,
        'terminalIdentityObserved': True,
    }
    if isinstance(record.get('cwd'), str) and record['cwd']:
        target['projectPath'] = record['cwd']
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
    if not isinstance(tool_input, dict):
        return f'允许执行 {tool_name}？', ''
    if tool_name == 'Bash':
        cmd = str(tool_input.get('command') or '')
        desc = str(tool_input.get('description') or '').strip()
        prompt = f'允许执行终端命令？（{desc}）' if desc else '允许执行以下终端命令？'
        return prompt, cmd[:4000]
    for key in ('file_path', 'path', 'notebook_path', 'url'):
        if isinstance(tool_input.get(key), str) and tool_input[key]:
            return f'允许 {tool_name} 访问或修改以下目标？', str(tool_input[key])[:2000]
    return f'允许执行工具 {tool_name}？', json.dumps(tool_input, ensure_ascii=False, indent=2)[:2000]


def build_questionnaire(native_id, record, timestamp, target):
    tool_input = record.get('tool_input')
    if not isinstance(tool_input, dict):
        return None
    raw_questions = tool_input.get('questions')
    if not isinstance(raw_questions, list) or not (1 <= len(raw_questions) <= 4):
        return None
    questions = []
    specs = []
    for idx, item in enumerate(raw_questions):
        if not isinstance(item, dict):
            return None
        question_text = item.get('question')
        raw_options = item.get('options')
        if not isinstance(question_text, str) or not question_text.strip():
            return None
        if not isinstance(raw_options, list) or not (1 <= len(raw_options) <= 16):
            return None
        header = str(item.get('header') or '').strip()
        prompt = f'{header}：{question_text.strip()}' if header else question_text.strip()
        options = []
        option_labels = {}
        for oidx, opt in enumerate(raw_options):
            if not isinstance(opt, dict) or not isinstance(opt.get('label'), str) or not opt['label'].strip():
                return None
            opt_id = f'opt_{idx}_{oidx}'
            label = opt['label'].strip()
            detail = str(opt.get('description') or '').strip()
            options.append({'id': opt_id, 'title': label, 'detail': detail})
            option_labels[opt_id] = label
        multiple = bool(item.get('multiSelect'))
        qid = f'q_{idx}'
        questions.append({
            'id': qid,
            'prompt': prompt,
            'options': options,
            'multiple': multiple,
            'required': True,
            'allowsText': True,
            'defaults': [],
        })
        specs.append({
            'id': qid,
            'question': question_text,
            'multiple': multiple,
            'optionLabels': option_labels,
        })
    tool_use_id = record.get('tool_use_id')
    req_suffix = tool_use_id if isinstance(tool_use_id, str) and tool_use_id else str(uuid.uuid4())
    request_id = f'claude-q-{native_id}-{req_suffix}'[:512]
    feedback = {
        'workEnd': WORK_END,
        'nativeID': native_id,
        'requestID': request_id,
        'revision': str(uuid.uuid4()),
        'stoppedAt': timestamp,
        'kind': 'questionnaire',
        'title': 'Claude Code 提问',
        'detail': str(record.get('cwd') or ''),
        'questions': questions,
    }
    event = {
        'workEnd': WORK_END,
        'nativeID': native_id,
        'timestamp': timestamp,
        'state': 'stopped',
        'reason': 'question',
        'target': target,
    }
    return {
        'kind': 'feedback',
        'event': event,
        'feedback': feedback,
        'context': {
            'hookEventName': 'PreToolUse',
            'toolName': 'AskUserQuestion',
            'toolInput': tool_input,
            'questionSpecs': specs,
        },
    }


def build_approval(native_id, record, timestamp, target):
    tool_name = record.get('tool_name')
    if not isinstance(tool_name, str) or not tool_name or tool_name == 'AskUserQuestion':
        return None
    tool_input = record.get('tool_input') if isinstance(record.get('tool_input'), dict) else {}
    prompt, detail = summarize_tool(tool_name, tool_input)
    request_id = f'claude-perm-{native_id}-{uuid.uuid4()}'[:512]
    feedback = {
        'workEnd': WORK_END,
        'nativeID': native_id,
        'requestID': request_id,
        'revision': str(uuid.uuid4()),
        'stoppedAt': timestamp,
        'kind': 'approval',
        'title': f'Claude Code · {tool_name}',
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
        'context': {'hookEventName': 'PermissionRequest', 'toolName': tool_name},
    }


def build_message(record, timestamp, env):
    native_id = record.get('session_id')
    kind = record.get('hook_event_name')
    transcript = record.get('transcript_path')
    if (not isinstance(native_id, str) or not native_id
            or not isinstance(kind, str) or record.get('agent_id') is not None
            or not isinstance(transcript, str) or '/subagents/' in transcript):
        return None
    target = terminal_target(record, transcript, env)
    if kind == 'PreToolUse' and record.get('tool_name') == 'AskUserQuestion':
        q_msg = build_questionnaire(native_id, record, timestamp, target)
        if q_msg is not None:
            return q_msg
    if kind == 'PermissionRequest':
        if record.get('tool_name') == 'AskUserQuestion':
            return None
        a_msg = build_approval(native_id, record, timestamp, target)
        if a_msg is not None:
            return a_msg

    state = None
    reason = None
    if kind in ('UserPromptSubmit', 'UserPromptExpansion', 'SessionStart', 'PostToolUse', 'PostToolUseFailure', 'ElicitationResult'):
        state = 'running'
    elif kind == 'PreToolUse':
        if record.get('tool_name') == 'AskUserQuestion':
            state, reason = 'stopped', 'question'
        else:
            state = 'running'
    elif kind == 'Elicitation':
        state, reason = 'stopped', 'question'
    elif kind == 'Stop':
        state, reason = 'stopped', 'turnEnded'
    elif kind == 'StopFailure':
        err = record.get('error')
        state = 'stopped'
        reason = 'rateLimit' if err == 'rate_limit' else ('unclassified' if err is None else 'failure')
    elif kind == 'Notification':
        ntype = record.get('notification_type')
        if ntype == 'elicitation_dialog':
            state, reason = 'stopped', 'question'
        elif ntype == 'permission_prompt':
            state, reason = 'stopped', 'approval'
        else:
            return None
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
    if kind == 'UserPromptExpansion' and record.get('expansion_type') == 'slash_command':
        event['intervention'] = 'userInput'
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
