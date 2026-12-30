import http.server
import json
import os
from pathlib import Path
import select
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
DESKTOP_PACKAGE = ROOT / 'packages/kimi-desktop.charintegration'
CLI_PACKAGE = ROOT / 'packages/kimi-cli.charintegration'


class _MockKAPServer:
    def __init__(self, token):
        self.token = token
        self.sessions = {}
        self.interactions = {}
        self.received = []
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_args):
                pass

            def _auth(self):
                if self.headers.get('Authorization') != f'Bearer {outer.token}':
                    self.send_response(401)
                    self.end_headers()
                    return False
                return True

            def _json(self, status, payload):
                raw = json.dumps(payload).encode('utf-8')
                self.send_response(status)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            def do_GET(self):
                if not self._auth():
                    return
                if self.path.startswith('/api/v1/sessions?'):
                    self._json(200, {'code': 0, 'msg': 'success', 'data': {'items': list(outer.sessions.values())}})
                    return
                parts = self.path.split('?')[0].strip('/').split('/')
                # api/v1/sessions/<sid>/interactions
                if len(parts) == 5 and parts[:3] == ['api', 'v1', 'sessions'] and parts[4] == 'interactions':
                    sid = parts[3]
                    items = list(outer.interactions.get(sid, {}).values())
                    self._json(200, {'code': 0, 'msg': 'success', 'data': {'items': items}})
                    return
                self._json(404, {'code': 40401, 'msg': 'not found', 'data': None})

            def do_POST(self):
                if not self._auth():
                    return
                parts = self.path.strip('/').split('/')
                if len(parts) == 6 and parts[:3] == ['api', 'v1', 'sessions'] and parts[4] == 'interactions':
                    sid, iid = parts[3], parts[5]
                    length = int(self.headers.get('Content-Length') or '0')
                    body = json.loads(self.rfile.read(length).decode('utf-8'))
                    pending = outer.interactions.get(sid, {}).pop(iid, None)
                    if pending is None:
                        self._json(409, {'code': 40902, 'msg': 'already ended', 'data': None})
                        return
                    outer.received.append((sid, iid, body))
                    outcome = body.get('decision', 'answered')
                    self._json(200, {'code': 0, 'msg': 'success', 'data': {'outcome': outcome, 'ended_at': '2026-12-29T10:00:00Z'}})
                    return
                self._json(404, {'code': 40404, 'msg': 'not found', 'data': None})

        self.httpd = socketserver.TCPServer(('127.0.0.1', 0), Handler)
        self.port = self.httpd.server_address[1]
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()


class KimiIntegrationTests(unittest.TestCase):
    def test_kap_live_sync_approval_and_questionnaire_for_desktop_and_cli_fallback(self):
        with tempfile.TemporaryDirectory(prefix='char-kimi-kap-') as tmp:
            home = Path(tmp)
            kimi_home = home / '.kimi-code'
            (kimi_home / 'server/instances').mkdir(parents=True, mode=0o700)
            os.chmod(kimi_home, 0o700)
            token = 'secret-kap-token-123'
            token_file = kimi_home / 'server.token'
            token_file.write_text(token + '\n')
            token_file.chmod(0o600)

            kap = _MockKAPServer(token)
            self.addCleanup(kap.close)

            # Seed an active Desktop session with a live in-flight approval on startup!
            kap.sessions['desk-s1'] = {
                'id': 'desk-s1',
                'visibility': ['desktop'],
                'client_kind': 'desktop',
                'activity': 'turn',
                'pending_interaction': 'approval',
            }
            kap.interactions['desk-s1'] = {
                'approval_live_1': {
                    'interaction_id': 'approval_live_1',
                    'session_id': 'desk-s1',
                    'agent_id': 'main',
                    'kind': 'approval',
                    'created_at': '2026-12-29T10:00:00Z',
                    'request': {
                        'tool_name': 'Bash',
                        'action': 'Approve shell command',
                        'tool_input_display': {'summary': 'cargo test'},
                    },
                }
            }

            inst_file = kimi_home / 'server/instances/01TEST.json'
            inst_file.write_text(json.dumps({
                'server_id': '01TEST',
                'product': 'kimi-code-desktop',
                'pid': os.getpid(),
                'host': '127.0.0.1',
                'port': kap.port,
                'started_at': 1800000000000,
            }))
            # Real Kimi Code.app and kimi web 2.11.0 write 0o644 discovery files; world-writable files must still be rejected.
            inst_file.chmod(0o644)
            bad_inst = kimi_home / 'server/instances/02WRITABLE.json'
            bad_inst.write_text(json.dumps({
                'server_id': '02WRITABLE',
                'product': 'kimi-code-desktop',
                'pid': os.getpid(),
                'host': '127.0.0.1',
                'port': 1,
                'started_at': 1900000000000,
            }))
            bad_inst.chmod(0o666)

            hook_bin = home / 'char-hook'
            hook_bin.write_text('#!/bin/sh\nexit 0\n')
            hook_bin.chmod(0o700)
            support = home / 'CharSupport'
            events = support / 'harness-hooks.jsonl'
            pkg = home / DESKTOP_PACKAGE.name
            shutil.copytree(DESKTOP_PACKAGE, pkg)

            env = {
                **os.environ,
                'HOME': str(home),
                'KIMI_CODE_HOME': str(kimi_home),
                'CHAR_SUPPORT_DIRECTORY': str(support),
                'CHAR_HOOK_EVENTS': str(events),
                'CHAR_HOOK_BINARY': str(hook_bin),
                'CHAR_NATIVE_ROOT': str(ROOT.parent),
                'CHAR_WORK_END': 'kimiDesktop',
                'CHAR_PLUGIN_CONFIG': '{}',
            }
            proc = subprocess.Popen(
                [sys.executable, '-B', 'adapter.py'],
                cwd=pkg, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0,
            )
            pushed = []

            def raw_frame(timeout=3.0):
                self.assertTrue(select.select([proc.stdout], [], [], timeout)[0], 'Missing Kimi frame')
                return json.loads(proc.stdout.readline())

            def next_frame(timeout=3.0):
                return pushed.pop(0) if pushed else raw_frame(timeout)

            def ask(method, params=None):
                rid = f'{method}-{time.time_ns()}'
                proc.stdin.write((json.dumps({'version': 1, 'id': rid, 'method': method, 'params': params or {}}) + '\n').encode())
                while True:
                    f = raw_frame()
                    if f.get('id') == rid:
                        return f.get('result', f.get('error'))
                    pushed.append(f)

            try:
                self.assertEqual(ask('hello')['feedbackKinds'], ['approval', 'questionnaire', 'shortReply'])
                self.assertEqual(ask('install')['status'], 'reloadRequired')
                self.assertEqual(ask('inspect')['status'], 'ready')
                self.assertEqual(ask('start'), {})

                # 1. Startup Live Request Sync picks up approval_live_1!
                live_evt = next_frame()['event']
                live_fb = next_frame()['feedback']
                self.assertTrue(live_evt['liveSnapshot'])
                self.assertEqual((live_evt['nativeID'], live_evt['reason']), ('desk-s1', 'approval'))
                self.assertEqual(live_fb['requestID'], 'approval_live_1')
                self.assertIn('cargo test', live_fb['detail'])

                self.assertTrue(ask('feedback.check', {
                    'nativeID': 'desk-s1', 'requestID': 'approval_live_1', 'revision': live_fb['revision'],
                })['valid'])

                sub = ask('feedback.submit', {
                    'nativeID': 'desk-s1',
                    'requestID': 'approval_live_1',
                    'revision': live_fb['revision'],
                    'submissionID': 'sub-kimi-1',
                    'answers': {'decision': {'selected': ['allow']}},
                })
                self.assertEqual(sub['status'], 'accepted')
                resumed = next_frame()['event']
                self.assertEqual(resumed['state'], 'running')
                self.assertEqual(kap.received[-1], ('desk-s1', 'approval_live_1', {'kind': 'approval', 'decision': 'approved'}))

                # 2. Live 2-level sessions/<workspace>/<session>/agents/main/wire.jsonl AskUserQuestion -> KAP questionnaire submission
                wire_dir = kimi_home / 'sessions/wd_codefield_3a761f969b59/desk-s1/agents/main'
                wire_dir.mkdir(parents=True)
                kap.interactions['desk-s1'] = {
                    'question_live_2': {
                        'interaction_id': 'question_live_2',
                        'session_id': 'desk-s1',
                        'agent_id': 'main',
                        'kind': 'question',
                        'created_at': '2026-12-29T10:01:00Z',
                        'request': {
                            'questions': [{
                                'id': 'q_0',
                                'header': 'Mode',
                                'question': 'Choose deployment mode?',
                                'multi_select': False,
                                'allow_other': True,
                                'options': [
                                    {'id': 'opt_0_0', 'label': 'Canary', 'description': 'Gradual rollout'},
                                    {'id': 'opt_0_1', 'label': 'Full', 'description': 'All nodes'},
                                ],
                            }]
                        },
                    }
                }
                now_ms = time.time() * 1000.0 + 1000.0
                (wire_dir / 'wire.jsonl').write_text(json.dumps({
                    'agentId': 'main',
                    'time': now_ms,
                    'type': 'context.append_loop_event',
                    'event': {
                        'type': 'tool.call',
                        'toolCallId': 'tc-q2',
                        'name': 'AskUserQuestion',
                        'args': {'background': False},
                    },
                }) + '\n')

                q_evt = next_frame()['event']
                q_fb = next_frame()['feedback']
                self.assertEqual((q_evt['state'], q_evt['reason']), ('stopped', 'question'))
                self.assertEqual(q_fb['requestID'], 'question_live_2')

                q_sub = ask('feedback.submit', {
                    'nativeID': 'desk-s1',
                    'requestID': 'question_live_2',
                    'revision': q_fb['revision'],
                    'submissionID': 'sub-kimi-q2',
                    'answers': {'q_0': {'selected': ['opt_0_0']}},
                })
                self.assertEqual(q_sub['status'], 'accepted')
                self.assertEqual(next_frame()['event']['state'], 'running')
                self.assertEqual(kap.received[-1], (
                    'desk-s1', 'question_live_2',
                    {'kind': 'question', 'answers': {'q_0': {'kind': 'single', 'option_id': 'opt_0_0'}}},
                ))

                # Shared integration retention check
                self.assertEqual(ask('uninstall', {'retainSharedIntegration': True})['status'], 'ready')
                self.assertEqual(ask('uninstall')['status'], 'notInstalled')
            finally:
                proc.stdin.close()
                proc.wait(timeout=3)
                proc.stdout.close()

    def test_standalone_cli_two_level_wire_monitoring_without_kap(self):
        with tempfile.TemporaryDirectory(prefix='char-kimi-cli-') as tmp:
            home = Path(tmp)
            kimi_home = home / '.kimi-code'
            wire_dir = kimi_home / 'sessions/wd_repo_1234/session_cli-standalone-1/agents/main'
            wire_dir.mkdir(parents=True, mode=0o700)
            support = home / 'CharSupport'
            support.mkdir(parents=True, mode=0o700)
            events = support / 'harness-hooks.jsonl'
            hook_bin = home / 'char-hook'
            hook_bin.write_text('#!/bin/sh\nexit 0\n')
            hook_bin.chmod(0o700)
            pkg = home / CLI_PACKAGE.name
            shutil.copytree(CLI_PACKAGE, pkg)

            env = {
                **os.environ,
                'HOME': str(home),
                'KIMI_CODE_HOME': str(kimi_home),
                'CHAR_SUPPORT_DIRECTORY': str(support),
                'CHAR_HOOK_EVENTS': str(events),
                'CHAR_HOOK_BINARY': str(hook_bin),
                'CHAR_NATIVE_ROOT': str(ROOT.parent),
                'CHAR_WORK_END': 'kimiCLI',
                'CHAR_PLUGIN_CONFIG': '{}',
            }
            proc = subprocess.Popen(
                [sys.executable, '-B', 'adapter.py'],
                cwd=pkg, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0,
            )
            pushed = []

            def raw_frame(timeout=3.0):
                self.assertTrue(select.select([proc.stdout], [], [], timeout)[0], 'Missing Kimi CLI frame')
                return json.loads(proc.stdout.readline())

            def next_frame(timeout=3.0):
                return pushed.pop(0) if pushed else raw_frame(timeout)

            def ask(method, params=None):
                rid = f'{method}-{time.time_ns()}'
                proc.stdin.write((json.dumps({'version': 1, 'id': rid, 'method': method, 'params': params or {}}) + '\n').encode())
                while True:
                    f = raw_frame()
                    if f.get('id') == rid:
                        return f.get('result', f.get('error'))
                    pushed.append(f)

            try:
                self.assertEqual(ask('install')['status'], 'reloadRequired')
                self.assertEqual(ask('start'), {})
                time.sleep(0.35)

                now = time.time()
                events.write_text(json.dumps({
                    'schema': 'char.kimi-hook.v1',
                    'sessionID': 'session_cli-standalone-1',
                    'workEnd': 'kimiCLI',
                    'timestamp': now - 978307200,
                    'phase': 'SessionStart',
                    'target': {'bundleIdentifier': 'dev.warp.WarpOss', 'terminalSessionUUID': 'a' * 32, 'terminalIdentityObserved': True},
                }) + '\n')
                (wire_dir / 'wire.jsonl').write_text(
                    json.dumps({'agentId': 'main', 'time': (now + 0.1) * 1000.0, 'type': 'turn.prompt'}) + '\n' +
                    json.dumps({'agentId': 'main', 'time': (now + 0.2) * 1000.0, 'type': 'turn.ended', 'turnId': 1, 'reason': 'completed'}) + '\n'
                )

                run_evt = next_frame()['event']
                end_evt = next_frame()['event']
                self.assertEqual((run_evt['workEnd'], run_evt['nativeID'], run_evt['state']),
                                 ('kimiCLI', 'session_cli-standalone-1', 'running'))
                self.assertEqual((end_evt['workEnd'], end_evt['nativeID'], end_evt['state'], end_evt['reason']),
                                 ('kimiCLI', 'session_cli-standalone-1', 'stopped', 'turnEnded'))
                self.assertEqual(end_evt['target']['terminalSessionUUID'], 'a' * 32)
            finally:
                proc.stdin.close()
                proc.wait(timeout=3)
                proc.stdout.close()


if __name__ == '__main__':
    unittest.main()
