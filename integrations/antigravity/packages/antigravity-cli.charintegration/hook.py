import datetime
import json
from pathlib import Path
import re
import socket
import sys


UUID = re.compile(r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')
INPUT_LIMIT = 1024 * 1024


def event_from(payload, hook, cli_root, timestamp):
    native_id = payload.get('conversationId')
    if not isinstance(native_id, str) or not UUID.fullmatch(native_id):
        return None
    transcript = payload.get('transcriptPath')
    logs_dir = cli_root / 'brain' / native_id / '.system_generated/logs'
    if not isinstance(transcript, str) or Path(transcript) not in (
        logs_dir / 'transcript.jsonl',
        logs_dir / 'transcript_full.jsonl',
    ):
        return None
    event = {'nativeID': native_id, 'timestamp': timestamp, 'state': 'running'}
    if hook == 'Stop':
        reason = payload.get('terminationReason')
        if payload.get('fullyIdle') is not True or not isinstance(reason, str) or not reason:
            return None
        event['state'] = 'stopped'
        event['reason'] = {
            'model_stop': 'turnEnded',
            'NO_TOOL_CALL': 'turnEnded',
            'error': 'failure',
            'ERROR': 'failure',
            'max_steps_exceeded': 'failure',
            'MAX_INVOCATIONS': 'failure',
            'MAX_FORCED_INVOCATIONS': 'failure',
            'MAX_TOKEN_BUDGET_EXCEEDED': 'failure',
        }.get(reason, 'unclassified')
    return event


def main():
    socket_path, cli_root, hook = sys.argv[1:]
    response = '{"decision":"allow"}' if hook == 'Stop' else '{}'
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sender:
            sender.setblocking(False)
            sender.connect(socket_path)
            raw = sys.stdin.buffer.read(INPUT_LIMIT + 1)
            if len(raw) <= INPUT_LIMIT:
                timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
                event = event_from(json.loads(raw), hook, Path(cli_root), timestamp)
                if event:
                    sender.send(json.dumps(event, separators=(',', ':')).encode())
    except (AttributeError, OSError, ValueError, RecursionError):
        pass
    print(response)


if __name__ == '__main__':
    main()
