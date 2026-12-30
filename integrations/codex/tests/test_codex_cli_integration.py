import json
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / 'packages/codex-cli.charintegration'


class CodexCLIIntegrationTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='char-codex-cli-test-')
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.hooks = self.home / '.codex/hooks.json'
        self.support = self.home / 'CharSupport'
        self.package = self.home / PACKAGE.name
        shutil.copytree(PACKAGE, self.package)
        self.env = {
            **os.environ,
            'HOME': str(self.home),
            'CODEX_HOME': str(self.home / '.codex'),
            'CHAR_SUPPORT_DIRECTORY': str(self.support),
            'CHAR_PLUGIN_CONFIG': '{}',
            'CHAR_WORK_END': 'codexCLI',
        }
        self.pushed = []
        self.adapter = subprocess.Popen(
            [sys.executable, '-B', 'adapter.py'],
            cwd=self.package, env=self.env,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0,
        )
        self.addCleanup(self.finish)

    def finish(self):
        try:
            if not self.adapter.stdin.closed:
                self.adapter.stdin.close()
            self.assertEqual(self.adapter.wait(timeout=3), 0)
        finally:
            if self.adapter.poll() is None:
                self.adapter.kill()
                self.adapter.wait()
            if not self.adapter.stdout.closed:
                self.adapter.stdout.close()

    def _raw_frame(self, timeout=2.5):
        self.assertTrue(select.select([self.adapter.stdout], [], [], timeout)[0], 'Missing adapter frame')
        frame = json.loads(self.adapter.stdout.readline())
        self.assertEqual(frame['version'], 1)
        return frame

    def frame(self, timeout=2.5):
        if self.pushed:
            return self.pushed.pop(0)
        return self._raw_frame(timeout)

    def ask(self, method, params=None):
        req_id = f'{method}-{time.time_ns()}'
        self.adapter.stdin.write((json.dumps({
            'version': 1, 'id': req_id, 'method': method, 'params': params or {},
        }) + '\n').encode())
        while True:
            frame = self._raw_frame()
            if frame.get('id') == req_id:
                return frame.get('result', frame.get('error'))
            self.pushed.append(frame)

    def hook_cmd(self, event):
        data = json.loads(self.hooks.read_text())
        return data['hooks'][event][-1]['hooks'][0]['command']

    def test_cli_only_filtering_approval_deny_and_handoff(self):
        self.assertEqual(self.ask('hello'), {
            'protocolVersion': 1,
            'extensions': ['interaction-v1'],
            'feedbackKinds': ['approval'],
        })
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        self.assertEqual(self.ask('inspect')['status'], 'ready')
        self.assertEqual(self.ask('start'), {})

        cli_transcript = self.home / 'cli-session.jsonl'
        cli_transcript.write_text(json.dumps({
            'type': 'session_meta',
            'payload': {'id': 'cli-1', 'originator': 'codex_cli_rs', 'cwd': '/tmp/proj'},
        }) + '\n')

        desktop_transcript = self.home / 'desktop-session.jsonl'
        desktop_transcript.write_text(json.dumps({
            'type': 'session_meta',
            'payload': {'id': 'desk-1', 'originator': 'Codex Desktop', 'cwd': '/tmp/proj'},
        }) + '\n')

        perm_cmd = self.hook_cmd('PermissionRequest')

        # Desktop sessions sharing hooks.json MUST pass straight through untouched (< 1s, empty stdout, no CLI event).
        desk_res = subprocess.run(perm_cmd, shell=True, input=json.dumps({
            'session_id': 'desk-1',
            'transcript_path': str(desktop_transcript),
            'turn_id': 'turn-1',
            'cwd': '/tmp/proj',
            'hook_event_name': 'PermissionRequest',
            'model': 'gpt-5',
            'permission_mode': 'default',
            'tool_name': 'Bash',
            'tool_input': {'command': 'ls'},
        }).encode(), env=self.env, capture_output=True, timeout=2)
        self.assertEqual((desk_res.returncode, desk_res.stdout), (0, b''))
        self.assertFalse(select.select([self.adapter.stdout], [], [], 0.1)[0])

        # CLI root session PermissionRequest enters Magic Bubble and strictly obeys Codex 0.175.0 output schema.
        proc = subprocess.Popen(perm_cmd, shell=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env)
        proc.stdin.write(json.dumps({
            'session_id': 'cli-1',
            'transcript_path': str(cli_transcript),
            'turn_id': 'turn-2',
            'cwd': '/tmp/proj',
            'hook_event_name': 'PermissionRequest',
            'model': 'gpt-5',
            'permission_mode': 'default',
            'tool_name': 'Bash',
            'tool_input': {'command': 'rm -rf build'},
        }).encode())
        proc.stdin.close()
        proc.stdin = None

        evt = self.frame()['event']
        fb = self.frame()['feedback']
        self.assertEqual((evt['workEnd'], evt['state'], evt['reason']), ('codexCLI', 'stopped', 'approval'))
        self.assertEqual(fb['kind'], 'approval')
        self.assertIn('rm -rf build', fb['detail'])

        sub = self.ask('feedback.submit', {
            'nativeID': 'cli-1',
            'requestID': fb['requestID'],
            'revision': fb['revision'],
            'submissionID': 'sub-codex-deny-1',
            'answers': {'decision': {'selected': ['deny']}},
        })
        self.assertEqual(sub['status'], 'accepted')
        self.assertEqual(self.frame()['event']['state'], 'running')
        out, _ = proc.communicate(timeout=2)
        parsed = json.loads(out)
        self.assertEqual(parsed['hookSpecificOutput']['hookEventName'], 'PermissionRequest')
        self.assertEqual(parsed['hookSpecificOutput']['decision']['behavior'], 'deny')
        self.assertNotIn('updatedInput', parsed['hookSpecificOutput']['decision'])
        self.assertNotIn('interrupt', parsed['hookSpecificOutput']['decision'])

        # PreToolUse request_user_input reports stopped(question) immediately without blocking native TUI.
        pre_cmd = self.hook_cmd('PreToolUse')
        q_res = subprocess.run(pre_cmd, shell=True, input=json.dumps({
            'session_id': 'cli-1',
            'transcript_path': str(cli_transcript),
            'turn_id': 'turn-3',
            'cwd': '/tmp/proj',
            'hook_event_name': 'PreToolUse',
            'model': 'gpt-5',
            'permission_mode': 'default',
            'tool_name': 'request_user_input',
            'tool_use_id': 'call-1',
            'tool_input': {'questions': []},
        }).encode(), env=self.env, capture_output=True, timeout=2)
        self.assertEqual((q_res.returncode, q_res.stdout), (0, b''))
        q_evt = self.frame()['event']
        self.assertEqual((q_evt['state'], q_evt['reason']), ('stopped', 'question'))


if __name__ == '__main__':
    unittest.main()
