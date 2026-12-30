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
PACKAGE = ROOT / 'packages/claude-code.charintegration'


class ClaudeIntegrationTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='char-claude-test-')
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.settings = self.home / '.claude/settings.json'
        self.support = self.home / 'CharSupport'
        self.package = self.home / PACKAGE.name
        shutil.copytree(PACKAGE, self.package)
        self.env = {
            **os.environ,
            'HOME': str(self.home),
            'CHAR_SUPPORT_DIRECTORY': str(self.support),
            'CHAR_PLUGIN_CONFIG': '{}',
            'CHAR_WORK_END': 'claudeCode',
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
        data = json.loads(self.settings.read_text())
        return data['hooks'][event][-1]['hooks'][0]['command']

    def test_lifecycle_migration_approval_questionnaire_and_handoff(self):
        self.settings.parent.mkdir(parents=True, exist_ok=True)
        # Simulate pre-existing user hook + legacy passive char-hook entry.
        self.settings.write_text(json.dumps({
            'theme': 'dark',
            'hooks': {
                'Stop': [
                    {'hooks': [{'type': 'command', 'command': 'echo user-stop'}]},
                    {'hooks': [{'type': 'command', 'command': 'CHAR_HOOK_EVENTS=/tmp/e /Applications/Char.app/Contents/MacOS/char-hook'}]},
                ],
            },
        }))

        hello = self.ask('hello')
        self.assertEqual(hello, {
            'protocolVersion': 1,
            'extensions': ['interaction-v1'],
            'feedbackKinds': ['approval', 'questionnaire'],
        })
        self.assertEqual(self.ask('inspect')['status'], 'notInstalled')
        self.assertEqual(self.ask('install')['status'], 'ready')
        self.assertEqual(self.ask('inspect')['status'], 'ready')
        installed_cfg = json.loads(self.settings.read_text())
        self.assertEqual(installed_cfg['theme'], 'dark')
        self.assertEqual(installed_cfg['hooks']['Stop'][0]['hooks'][0]['command'], 'echo user-stop')
        self.assertEqual(len(installed_cfg['hooks']['Stop']), 2)

        self.assertEqual(self.ask('start'), {})
        transcript = str(self.home / '.claude/projects/demo/sess-1.jsonl')

        # 1. Verified slash command intervention
        exp_cmd = self.hook_cmd('UserPromptExpansion')
        res = subprocess.run(exp_cmd, shell=True, input=json.dumps({
            'session_id': 'sess-1',
            'transcript_path': transcript,
            'hook_event_name': 'UserPromptExpansion',
            'expansion_type': 'slash_command',
            'cwd': '/tmp/demo',
        }).encode(), env={
            **self.env,
            'TERM_PROGRAM': 'WarpTerminal',
            'WARP_TERMINAL_SESSION_UUID': 'c7598b11de4d4560877a5e3881619aaa',
            'WARP_FOCUS_URL': 'warposs://session/c7598b11de4d4560877a5e3881619aaa',
        }, capture_output=True, timeout=2)
        self.assertEqual((res.returncode, res.stdout), (0, b''))
        evt = self.frame()['event']
        self.assertEqual(evt['state'], 'running')
        self.assertEqual(evt['intervention'], 'userInput')
        self.assertEqual(evt['target']['terminalSessionUUID'], 'c7598b11de4d4560877a5e3881619aaa')

        # 2. PermissionRequest Magic Bubble approval (allow)
        perm_cmd = self.hook_cmd('PermissionRequest')
        proc = subprocess.Popen(perm_cmd, shell=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env)
        proc.stdin.write(json.dumps({
            'session_id': 'sess-1',
            'transcript_path': transcript,
            'hook_event_name': 'PermissionRequest',
            'tool_name': 'Bash',
            'tool_input': {'command': 'git status', 'description': 'Check repository state'},
            'cwd': '/tmp/demo',
        }).encode())
        proc.stdin.close()
        proc.stdin = None

        stop_evt = self.frame()['event']
        fb = self.frame()['feedback']
        self.assertEqual((stop_evt['state'], stop_evt['reason']), ('stopped', 'approval'))
        self.assertEqual(fb['kind'], 'approval')
        self.assertIn('git status', fb['detail'])
        self.assertTrue(self.ask('feedback.check', {
            'nativeID': 'sess-1', 'requestID': fb['requestID'], 'revision': fb['revision'],
        })['valid'])

        sub = self.ask('feedback.submit', {
            'nativeID': 'sess-1', 'requestID': fb['requestID'], 'revision': fb['revision'],
            'submissionID': 'sub-claude-1',
            'answers': {'decision': {'selected': ['allow']}},
        })
        self.assertEqual(sub['status'], 'accepted')
        resumed = self.frame()['event']
        self.assertEqual((resumed['state'], resumed['intervention']), ('running', 'userInput'))
        out, _ = proc.communicate(timeout=2)
        self.assertEqual(json.loads(out), {
            'hookSpecificOutput': {
                'hookEventName': 'PermissionRequest',
                'decision': {'behavior': 'allow'},
            }
        })

        # 3. PreToolUse AskUserQuestion Magic Bubble questionnaire (option + custom text)
        pre_cmd = self.hook_cmd('PreToolUse')
        tool_input = {
            'questions': [
                {
                    'header': 'Database',
                    'question': 'Which storage engine?',
                    'multiSelect': False,
                    'options': [
                        {'label': 'SQLite', 'description': 'Embedded single-file'},
                        {'label': 'Postgres', 'description': 'Server database'},
                    ],
                },
                {
                    'header': 'Features',
                    'question': 'Which extras?',
                    'multiSelect': True,
                    'options': [
                        {'label': 'FTS', 'description': 'Full-text search'},
                        {'label': 'WAL', 'description': 'Write-ahead log'},
                    ],
                },
            ]
        }
        proc_q = subprocess.Popen(pre_cmd, shell=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env)
        proc_q.stdin.write(json.dumps({
            'session_id': 'sess-1',
            'transcript_path': transcript,
            'hook_event_name': 'PreToolUse',
            'tool_name': 'AskUserQuestion',
            'tool_use_id': 'toolu_ask_1',
            'tool_input': tool_input,
            'cwd': '/tmp/demo',
        }).encode())
        proc_q.stdin.close()
        proc_q.stdin = None

        q_evt = self.frame()['event']
        q_fb = self.frame()['feedback']
        self.assertEqual((q_evt['state'], q_evt['reason']), ('stopped', 'question'))
        self.assertEqual(q_fb['kind'], 'questionnaire')
        self.assertEqual(len(q_fb['questions']), 2)

        q_sub = self.ask('feedback.submit', {
            'nativeID': 'sess-1',
            'requestID': q_fb['requestID'],
            'revision': q_fb['revision'],
            'submissionID': 'sub-claude-q1',
            'answers': {
                'q_0': {'selected': [], 'text': 'DuckDB'},
                'q_1': {'selected': ['opt_1_0', 'opt_1_1']},
            },
        })
        self.assertEqual(q_sub['status'], 'accepted')
        self.assertEqual(self.frame()['event']['state'], 'running')
        q_out, _ = proc_q.communicate(timeout=2)
        self.assertEqual(json.loads(q_out), {
            'hookSpecificOutput': {
                'hookEventName': 'PreToolUse',
                'permissionDecision': 'allow',
                'updatedInput': {
                    **tool_input,
                    'answers': {
                        'Which storage engine?': 'DuckDB',
                        'Which extras?': 'FTS, WAL',
                    },
                },
            }
        })

        # 4. Handoff ("Open Agent") releases blocking hook with empty stdout so native TUI renders.
        proc_h = subprocess.Popen(perm_cmd, shell=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env)
        proc_h.stdin.write(json.dumps({
            'session_id': 'sess-1',
            'transcript_path': transcript,
            'hook_event_name': 'PermissionRequest',
            'tool_name': 'Write',
            'tool_input': {'file_path': '/tmp/a.txt'},
        }).encode())
        proc_h.stdin.close()
        proc_h.stdin = None
        self.frame()  # stopped event
        h_fb = self.frame()['feedback']
        self.assertEqual(self.ask('feedback.handoff', {'nativeID': 'sess-1'}), {})
        h_out, _ = proc_h.communicate(timeout=2)
        self.assertEqual(h_out, b'')
        self.assertFalse(self.ask('feedback.check', {
            'nativeID': 'sess-1', 'requestID': h_fb['requestID'], 'revision': h_fb['revision'],
        })['valid'])

        # 5. Uninstall preserves unrelated user hooks and settings.
        self.assertEqual(self.ask('uninstall')['status'], 'notInstalled')
        after_uninstall = json.loads(self.settings.read_text())
        self.assertEqual(after_uninstall['theme'], 'dark')
        self.assertEqual(after_uninstall['hooks'], {
            'Stop': [{'hooks': [{'type': 'command', 'command': 'echo user-stop'}]}]
        })


if __name__ == '__main__':
    unittest.main()
