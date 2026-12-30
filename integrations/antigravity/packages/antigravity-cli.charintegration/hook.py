import datetime
import json
import os
from pathlib import Path
import re
import socket
import sys


UUID = re.compile(r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')
WARP_HEX = re.compile(r'[0-9a-fA-F]{32}')
INPUT_LIMIT = 1024 * 1024
CLI_ID = 'com.char.integration.antigravity-cli'
DESKTOP_ID = 'com.char.integration.antigravity-desktop'
PLUGIN_ID = CLI_ID
TRANSCRIPT_NAMES = ('transcript.jsonl', 'transcript_full.jsonl')
STOP_REASONS = {
    'model_stop': 'turnEnded',
    'NO_TOOL_CALL': 'turnEnded',
    'TERMINAL_STEP_TYPE': 'turnEnded',
    'error': 'failure',
    'ERROR': 'failure',
    'max_steps_exceeded': 'failure',
    'MAX_INVOCATIONS': 'failure',
    'MAX_FORCED_INVOCATIONS': 'failure',
    'MAX_TOKEN_BUDGET_EXCEEDED': 'failure',
    'USER_CANCELED': 'unclassified',
}


def terminal_target(payload, env):
    target = {'terminalIdentityObserved': True}
    if isinstance(payload.get('cwd'), str) and payload['cwd']:
        target['projectPath'] = payload['cwd']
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


def verify_session(payload, client_root):
    native_id = payload.get('conversationId')
    if not isinstance(native_id, str) or not UUID.fullmatch(native_id):
        return None
    transcript = payload.get('transcriptPath')
    if not isinstance(transcript, str) or not transcript:
        return None
    logs_dir = client_root / 'brain' / native_id / '.system_generated/logs'
    if Path(transcript) not in tuple(logs_dir / name for name in TRANSCRIPT_NAMES):
        return None
    return native_id


verify_cli_session = verify_session


def build_message(payload, hook, client_root, timestamp, env, work_end=CLI_ID):
    native_id = verify_session(payload, client_root)
    if not native_id:
        return None
    base_event = {
        'workEnd': work_end,
        'nativeID': native_id,
        'timestamp': timestamp,
        'state': 'running',
    }
    if work_end == CLI_ID:
        base_event['target'] = terminal_target(payload, env)
    if hook == 'PreInvocation':
        return {'kind': 'event', 'event': base_event}
    if hook == 'Stop':
        reason = payload.get('terminationReason')
        if payload.get('fullyIdle') is not True or not isinstance(reason, str) or not reason:
            return None
        return {
            'kind': 'event',
            'event': {
                **base_event,
                'state': 'stopped',
                'reason': STOP_REASONS.get(reason, 'unclassified'),
            },
        }
    if hook == 'PreToolUse':
        tool_call = payload.get('toolCall')
        if not isinstance(tool_call, dict):
            return None
        tool_name = tool_call.get('name')
        if tool_name in ('ask_question', 'ask_user'):
            return {
                'kind': 'event',
                'event': {**base_event, 'state': 'stopped', 'reason': 'question'},
            }
        return None
    return None


def exchange(socket_path, message):
    raw = (json.dumps(message, ensure_ascii=False, separators=(',', ':')) + '\n').encode()
    if len(raw) > 256 * 1024:
        return False
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(0.15)
        client.connect(socket_path)
        client.sendall(raw)
        client.settimeout(0.25)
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
        return bool(isinstance(reply, dict) and reply.get('ok'))


def fallback_output(hook):
    if hook in ('Stop', 'PreToolUse'):
        return '{"decision":"allow"}'
    return '{}'


def main():
    socket_path, client_root, hook = sys.argv[1:4]
    work_end = sys.argv[4] if len(sys.argv) > 4 else CLI_ID
    try:
        raw = sys.stdin.buffer.read(INPUT_LIMIT + 1)
        if len(raw) <= INPUT_LIMIT:
            payload = json.loads(raw)
            timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
            message = build_message(payload, hook, Path(client_root), timestamp, os.environ, work_end)
            if message:
                exchange(socket_path, message)
    except (AttributeError, OSError, ValueError, TypeError, RecursionError):
        pass
    print(fallback_output(hook))


if __name__ == '__main__':
    main()
