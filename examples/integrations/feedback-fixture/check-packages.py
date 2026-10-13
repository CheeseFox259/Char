#!/usr/bin/env python3
"""Exercise generated manual fixtures through their public JSONL protocol."""
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parent
for package in sorted((root / 'packages').glob('*.charintegration')):
    manifest = json.loads((package / 'manifest.json').read_text())
    config = manifest['adapter']['configuration']
    process = subprocess.Popen([sys.executable, str(package / 'adapter.py')], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, text=True, env=dict(os.environ, CHAR_WORK_END=manifest['workEnd'], CHAR_PLUGIN_CONFIG=json.dumps(config)))
    # communicate avoids an unbounded wait: each case has one current request and one answer.
    question = config['kind']
    replies = [dict(version=1, id='hello', method='hello', params={}), dict(version=1, id='inspect', method='inspect', params={}),
               dict(version=1, id='start', method='start', params={})]
    output, error = process.communicate(''.join(json.dumps(r)+'\n' for r in replies), timeout=3)
    assert process.returncode == 0 and not error
    frames = [json.loads(line) for line in output.splitlines()]
    hello = next(f['result'] for f in frames if f.get('id') == 'hello')
    assert hello['extensions'] == ['interaction-v1'] and question in hello['feedbackKinds']
    assert next(f['result'] for f in frames if f.get('id') == 'inspect')['status'] == 'ready'
    event = next(f['event'] for f in frames if 'event' in f)
    feedback = next(f['feedback'] for f in frames if 'feedback' in f)
    assert event['workEnd'] == feedback['workEnd'] == manifest['workEnd']
    assert event['nativeID'] == feedback['nativeID'] and event['timestamp'] == feedback['stoppedAt']
    assert feedback['kind'] == question
    assert (package / 'adapter.py').read_bytes() == (root / 'adapter.py').read_bytes()
    assert manifest['adapter']['capabilities'] == ['monitor', 'feedback']
    print(package.name + ': actual handshake, inspect, isolated request event and source parity passed')
