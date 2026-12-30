#!/usr/bin/env python3
"""Create a self-contained v3 .charintegration package from official SDK templates.

Templates:
- skeleton (default): Minimal Node ESM protocol skeleton.
- cli-hook: Ready-to-customize Python CLI Hook adapter + HookFeedbackBroker (Magic Bubble + 0ms handoff).
- http-daemon: Python loopback HTTP/IPC daemon adapter (liveSnapshot + Magic Bubble receipts).
- in-process-socket: Node ESM adapter + in-process UNIX socket feedback bridge.
"""
import argparse
import json
import pathlib
import re
import shutil
import struct
import zipfile

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
PY_SDK = REPO_ROOT / 'integrations/sdk/char_plugin_sdk.py'
JS_SDK = REPO_ROOT / 'integrations/sdk/char_plugin_sdk.mjs'

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('directory', type=pathlib.Path)
p.add_argument('--id', required=True)
p.add_argument('--name', required=True)
p.add_argument('--bundle', required=True)
p.add_argument('--work-end')
p.add_argument('--interface', choices=['cli', 'desktop', 'application'], default='application')
p.add_argument('--capabilities', required=True, help='comma-separated monitor,visit,origin,lifecycle,feedback,intervention,sessionFocus')
p.add_argument('--icon', type=pathlib.Path, help='verified official or user-provided PNG to copy into the package')
p.add_argument('--template', choices=['skeleton', 'cli-hook', 'http-daemon', 'in-process-socket'], default='skeleton')
p.add_argument('--summary', default='', help='short user-facing plugin description')
p.add_argument('--shared-group', default='', help='optional shared client configuration group ID')
p.add_argument('--setup-hint', default='', help='optional post-install guidance displayed in Settings')
p.add_argument('--zip', action='store_true', help='also generate <directory>.zip ready for drag-and-drop import')
a = p.parse_args()

caps = a.capabilities.split(',')
if any(c not in ['monitor', 'visit', 'origin', 'lifecycle', 'feedback', 'intervention', 'sessionFocus'] for c in caps) or len(caps) != len(set(caps)):
    p.error('choose unique supported capabilities')
if 'monitor' in caps and not a.work_end:
    p.error('monitor requires --work-end')
if set(caps) & {'feedback', 'intervention', 'sessionFocus'} and ('monitor' not in caps or not a.work_end):
    p.error('interaction capabilities require monitor and --work-end')
for value in [a.id] + ([a.work_end] if a.work_end else []):
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,127}', value):
        p.error('invalid namespaced identity')
if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9-]*(\.[A-Za-z0-9][A-Za-z0-9-]*)+', a.bundle):
    p.error('invalid bundle identifier')
if not a.name.strip() or len(a.name) > 100:
    p.error('invalid name')
if a.directory.exists():
    p.error('output directory already exists')
if a.icon:
    try:
        with a.icon.open('rb') as source:
            header = source.read(24)
        if len(header) < 24 or header[:8] != b'\x89PNG\r\n\x1a\n' or header[12:16] != b'IHDR':
            p.error('--icon must be a PNG; convert other formats before packaging')
        width, height = struct.unpack('>II', header[16:24])
        if not (1 <= width <= 2048 and 1 <= height <= 2048):
            p.error('--icon dimensions must be between 1 and 2048 pixels')
        if a.icon.stat().st_size >= 8 * 1024 * 1024:
            p.error('--icon exceeds the package size limit')
    except OSError as error:
        p.error(f'could not read --icon: {error}')

use_python = a.template in ('cli-hook', 'http-daemon')
runtime = 'python3' if use_python else 'node'
entrypoint = 'adapter.py' if use_python else 'adapter.mjs'

a.directory.mkdir(parents=True)
manifest = dict(
    schemaVersion=3,
    id=a.id,
    name=a.name,
    bundleIdentifier=a.bundle,
    version='0.1.0',
    clientInterface=a.interface,
    adapter=dict(runtime=runtime, entrypoint=entrypoint, protocolVersion=1, capabilities=caps, configuration={}),
)
if a.work_end:
    manifest['workEnd'] = a.work_end
if a.summary.strip():
    manifest['summary'] = a.summary.strip()[:240]
if a.shared_group.strip():
    manifest['sharedGroup'] = a.shared_group.strip()
if a.setup_hint.strip():
    manifest['setupHint'] = a.setup_hint.strip()[:300]
if a.icon:
    (a.directory / 'icons').mkdir()
    shutil.copyfile(a.icon, a.directory / 'icons' / 'client.png')
    manifest['icon'] = 'icons/client.png'
(a.directory / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')

uses_interaction = bool(set(caps) & {'feedback', 'intervention', 'sessionFocus'})
has_feedback = 'feedback' in caps

if a.template == 'cli-hook':
    shutil.copyfile(PY_SDK, a.directory / 'char_plugin_sdk.py')
    work_end = a.work_end or a.id
    (a.directory / 'hook.py').write_text(f'''#!/usr/bin/env python3
"""Short-lived CLI hook entrypoint forwarding events and Magic Bubble approvals to adapter.py."""
import json
import sys
import uuid
from char_plugin_sdk import hook_exchange, now_iso, warp_terminal_target

WORK_END = {work_end!r}


def build_payload(raw):
    native_id = str(raw.get('session_id') or '')
    if not native_id:
        return None
    ts = now_iso()
    target = warp_terminal_target(raw.get('cwd'))
    phase = raw.get('hook_event_name')
    if phase in ('SessionStart', 'UserPromptSubmit'):
        return {{'kind': 'event', 'event': {{'workEnd': WORK_END, 'nativeID': native_id, 'timestamp': ts, 'state': 'running', 'target': target}}}}
    if phase == 'Stop':
        return {{'kind': 'event', 'event': {{'workEnd': WORK_END, 'nativeID': native_id, 'timestamp': ts, 'state': 'stopped', 'reason': 'turnEnded', 'target': target}}}}
    if phase == 'PermissionRequest':
        req_id = f'req-{{native_id}}-{{uuid.uuid4().hex[:12]}}'
        return {{
            'kind': 'feedback',
            'event': {{'workEnd': WORK_END, 'nativeID': native_id, 'timestamp': ts, 'state': 'stopped', 'reason': 'approval', 'target': target}},
            'feedback': {{
                'workEnd': WORK_END,
                'nativeID': native_id,
                'requestID': req_id,
                'revision': str(uuid.uuid4()),
                'stoppedAt': ts,
                'kind': 'approval',
                'title': {a.name!r} + ' · 工具审批',
                'detail': str(raw.get('tool_name') or ''),
                'questions': [{{
                    'id': 'decision',
                    'prompt': '允许执行本次操作？',
                    'options': [
                        {{'id': 'allow', 'title': '允许执行', 'detail': '向客户端返回原生放行决策'}},
                        {{'id': 'deny', 'title': '拒绝', 'detail': '阻止本次操作'}},
                    ],
                    'multiple': False, 'required': True, 'allowsText': False, 'defaults': [],
                }}],
            }},
        }}
    return None


def main():
    socket_path = sys.argv[1]
    wait_seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 110.0
    try:
        raw = json.loads(sys.stdin.buffer.read(1024 * 1024))
        payload = build_payload(raw) if isinstance(raw, dict) else None
        if payload and hook_exchange(socket_path, payload, wait_seconds=wait_seconds):
            if payload['kind'] == 'feedback':
                return
    except Exception:
        pass


if __name__ == '__main__':
    main()
''')
    hello_dict = {'protocolVersion': 1}
    if uses_interaction:
        hello_dict['extensions'] = ['interaction-v1']
        if has_feedback:
            hello_dict['feedbackKinds'] = ['approval']
    (a.directory / 'adapter.py').write_text(f'''#!/usr/bin/env python3
"""Self-contained CLI Hook capability adapter powered by char_plugin_sdk."""
import hashlib
import json
import os
from pathlib import Path
import sys

sys.dont_write_bytecode = True
from char_plugin_sdk import HookFeedbackBroker, ProtocolOutput, serve

WORK_END = os.environ.get('CHAR_WORK_END', {(a.work_end or a.id)!r})
SUPPORT = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', '/tmp')).resolve()
SCOPE = hashlib.sha256(os.fsencode(SUPPORT)).hexdigest()[:20]
SOCKET_PATH = Path('/tmp') / f'char-hook-{{os.getuid()}}-{{SCOPE}}' / 'feedback.sock'


def format_submission(_record, answers):
    selected = (answers.get('decision') or {{}}).get('selected') or []
    if len(selected) != 1 or (answers.get('decision') or {{}}).get('text'):
        raise ValueError('Expected single approval choice')
    # Replace with the target CLI's documented PermissionRequest stdout JSON contract:
    if selected[0] == 'allow':
        return json.dumps({{'decision': 'allow'}}, separators=(',', ':'))
    if selected[0] == 'deny':
        return json.dumps({{'decision': 'deny'}}, separators=(',', ':'))
    raise ValueError('Unknown choice')


output = ProtocolOutput()
broker = HookFeedbackBroker(WORK_END, SOCKET_PATH, output, format_submission)


def handle(request, deadline):
    method = request['method']
    params = request.get('params') or {{}}
    if method == 'hello':
        return {hello_dict!r}
    if method.startswith('feedback.'):
        return broker.handle_feedback(method, params, deadline)
    if method == 'inspect':
        return {{'status': 'notInstalled', 'detail': '请实现目标客户端的 Hook 检测与维护逻辑。'}}
    if method == 'start':
        broker.start()
        return {{}}
    if method == 'stop':
        broker.stop()
        return {{}}
    raise ValueError(f'Unsupported method: {{method}}')


if __name__ == '__main__':
    os.umask(0o077)
    serve(handle, broker.stop, output)
''')
elif a.template == 'http-daemon':
    shutil.copyfile(PY_SDK, a.directory / 'char_plugin_sdk.py')
    hello_dict = {'protocolVersion': 1}
    if uses_interaction:
        hello_dict['extensions'] = ['interaction-v1']
        if has_feedback:
            hello_dict['feedbackKinds'] = ['approval', 'questionnaire', 'shortReply']
    (a.directory / 'adapter.py').write_text(f'''#!/usr/bin/env python3
"""Self-contained loopback HTTP/IPC daemon capability adapter powered by char_plugin_sdk."""
import os
import sys

sys.dont_write_bytecode = True
from char_plugin_sdk import ProtocolOutput, serve

output = ProtocolOutput()


def handle(request, _deadline):
    method = request['method']
    params = request.get('params') or {{}}
    if method == 'hello':
        return {hello_dict!r}
    if method == 'inspect':
        return {{'status': 'notInstalled', 'detail': '请对接目标守护进程的回环发现与认证令牌。'}}
    if method in ('start', 'stop', 'feedback.handoff'):
        return {{}}
    if method == 'feedback.check':
        return {{'requestID': params.get('requestID'), 'revision': params.get('revision'), 'valid': False}}
    if method == 'feedback.submit':
        return {{'requestID': params.get('requestID'), 'revision': params.get('revision'), 'submissionID': params.get('submissionID'), 'status': 'expired'}}
    if method == 'feedback.result':
        return {{'requestID': params.get('requestID'), 'revision': params.get('revision'), 'submissionID': params.get('submissionID'), 'status': 'unknown'}}
    raise ValueError(f'Unsupported method: {{method}}')


if __name__ == '__main__':
    os.umask(0o077)
    serve(handle, lambda: None, output)
''')
elif a.template == 'in-process-socket':
    shutil.copyfile(JS_SDK, a.directory / 'char_plugin_sdk.mjs')
    hello_obj = {'protocolVersion': 1}
    if uses_interaction:
        hello_obj['extensions'] = ['interaction-v1']
        if has_feedback:
            hello_obj['feedbackKinds'] = ['approval', 'questionnaire', 'shortReply']
    (a.directory / 'package.json').write_text('{"type":"module"}\n')
    (a.directory / 'adapter.mjs').write_text(f'''import {{ serveAdapter }} from './char_plugin_sdk.mjs';

serveAdapter(async (method, params) => {{
  if (method === 'hello') return {json.dumps(hello_obj)};
  if (method === 'inspect') return {{ status: 'notInstalled', detail: '请实现客户端扩展挂载与套接字桥发现逻辑。' }};
  if (method === 'start' || method === 'stop' || method === 'feedback.handoff') return {{}};
  if (method === 'feedback.check') return {{ requestID: params.requestID, revision: params.revision, valid: false }};
  if (method === 'feedback.submit') return {{ requestID: params.requestID, revision: params.revision, submissionID: params.submissionID, status: 'expired' }};
  if (method === 'feedback.result') return {{ requestID: params.requestID, revision: params.revision, submissionID: params.submissionID, status: 'unknown' }};
  throw new Error(`Unsupported method: ${{method}}`);
}});
''')
else:
    hello_expr = "{protocolVersion:1}"
    if uses_interaction:
        hello_obj = {'protocolVersion': 1, 'extensions': ['interaction-v1']}
        if has_feedback:
            hello_obj['feedbackKinds'] = ['approval']
        hello_expr = json.dumps(hello_obj, separators=(',', ':'))

    feedback_stubs = ''
    if has_feedback:
        feedback_stubs = '''  // Magic Bubble (interaction-v1): update feedbackKinds in hello to match verified native channels.
  // Never simulate keystrokes or return status:'accepted' without a verified native delivery receipt.
  if (method === 'feedback.handoff') return {};
  if (method === 'feedback.check') return {requestID:params.requestID,revision:params.revision,valid:false};
  if (method === 'feedback.result') return {requestID:params.requestID,revision:params.revision,submissionID:params.submissionID,status:'unknown'};
  if (method === 'feedback.submit') return {requestID:params.requestID,revision:params.revision,submissionID:params.submissionID,status:'expired'};
'''

    (a.directory / 'adapter.mjs').write_text(f'''import {{createInterface}} from 'node:readline';
// Implement only declared capabilities using the target client's documented APIs.
// stdout is protocol-only. Never claim ready/exact/accepted until verified.
async function handle(method, params) {{
  if (method === 'hello') return {hello_expr};
  if (method === 'inspect') return {{status:'notInstalled',detail:'Adapter implementation is pending.'}};
{feedback_stubs}  throw new Error(`Unimplemented capability method: ${{method}}`);
}}
let queue = Promise.resolve();
createInterface({{input:process.stdin}}).on('line',line=>{{
  queue = queue.then(async()=>{{
    let request;
    try {{
      request=JSON.parse(line);
      if(request.version!==1) throw new Error('Unsupported protocol');
      const result=await handle(request.method,request.params||{{}});
      console.log(JSON.stringify({{version:1,id:request.id,result}}));
    }} catch(error) {{console.log(JSON.stringify({{version:1,id:request?.id,error:error.message}}));}}
  }});
}});
''')

if a.zip:
    zip_path = a.directory.with_name(a.directory.name + '.zip')
    with zipfile.ZipFile(zip_path, 'w', compression=zipfile.ZIP_DEFLATED) as zf:
        for item in sorted(a.directory.rglob('*')):
            if item.is_file():
                arcname = f"{a.directory.name}/{item.relative_to(a.directory)}"
                zf.write(item, arcname)
    print(zip_path.resolve())

print(a.directory.resolve())
print(f'Template ({a.template}): implement client-specific contracts before delivery. See docs/capability-adapter-protocol.md.')
