import json
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import select
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / 'packages/antigravity-cli.charintegration'
FIXTURE = json.loads((ROOT / 'fixtures/pre-invocation.json').read_text())
PLUGIN_ID = 'com.char.integration.antigravity-cli'


class IntegrationTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="agy '测试 $ ")
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.cli = self.home / '.gemini/antigravity-cli'
        self.config = self.home / '.gemini/config/hooks.json'
        support = self.home / 'Char Support'
        self.package = self.home / PACKAGE.name
        shutil.copytree(PACKAGE, self.package)
        binaries = self.home / 'bin'
        binaries.mkdir()
        agy = binaries / 'agy'
        agy.write_text('#!/bin/sh\nprintf "1.6.5\\n"\n')
        agy.chmod(0o700)
        manifest = json.loads((self.package / 'manifest.json').read_text())
        self.env = {
            **os.environ,
            'HOME': str(self.home),
            'CHAR_SUPPORT_DIRECTORY': str(support),
            'CHAR_PLUGIN_CONFIG': '{}',
            'CHAR_PLUGIN_VERSION': manifest['version'] or '0.2.1',
            'CHAR_WORK_END': PLUGIN_ID,
            'PATH': f'{binaries}:/usr/bin:/bin',
        }
        self.pushed = []
        self.adapter = subprocess.Popen(
            [sys.executable, manifest['adapter']['entrypoint']],
            cwd=self.package, env=self.env, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, bufsize=0,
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
        self.assertTrue(select.select([self.adapter.stdout], [], [], timeout)[0], 'No protocol frame')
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

    def hook_command(self, name):
        entry = json.loads(self.config.read_text())[PLUGIN_ID][name][0]
        if name == 'PreToolUse':
            return entry['hooks'][0]['command']
        return entry['command']

    def hook(self, name, transcript_name='transcript_full.jsonl', **changes):
        command = self.hook_command(name)
        default_transcript = str(
            self.cli / 'brain' / FIXTURE['conversationId'] / '.system_generated/logs' / transcript_name
        )
        payload = {
            **FIXTURE,
            'transcriptPath': default_transcript,
            **changes,
        }
        result = subprocess.run(command, shell=True, input=json.dumps(payload).encode(), env=self.env,
                                capture_output=True, timeout=3)
        self.assertEqual((result.returncode, result.stderr), (0, b''))
        expected = {'decision': 'allow'} if name in ('Stop', 'PreToolUse') else {}
        self.assertEqual(json.loads(result.stdout), expected)

    def event(self, state, reason=None):
        event = self.frame()['event']
        expected = {'workEnd': PLUGIN_ID, 'nativeID': FIXTURE['conversationId'], 'state': state}
        if reason:
            expected['reason'] = reason
        self.assertEqual(
            {key: value for key, value in event.items() if key not in ('timestamp', 'target')},
            expected,
        )
        self.assertRegex(event['timestamp'], r'^\d{4}-\d\d-\d\dT.*Z$')
        return event

    def quiet(self):
        self.assertEqual(self.pushed, [])
        self.assertFalse(select.select([self.adapter.stdout], [], [], .1)[0])

    def test_monitor_from_real_164_transcript_full_and_question_pretooluse(self):
        self.assertEqual(self.ask('hello'), {'protocolVersion': 1})
        self.assertEqual(self.ask('inspect')['status'], 'notInstalled')
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        socket_path = self.socket_path()
        self.addCleanup(self.clear_socket_directory, socket_path)
        self.assertEqual(self.ask('inspect')['status'], 'ready')
        self.hook('PreInvocation')
        self.assertEqual(self.ask('start'), {})
        self.assertEqual(self.ask('start'), {})
        self.quiet()

        # Reject Antigravity Desktop/IDE and subagent transcript paths (both transcript.jsonl and transcript_full.jsonl)
        self.hook('PreInvocation', transcriptPath=str(self.home / '.gemini/antigravity/brain' / FIXTURE['conversationId'] / '.system_generated/logs/transcript_full.jsonl'))
        self.hook('PreInvocation', transcriptPath=str(self.home / 'antigravity-ide/brain/transcript.jsonl'))
        self.hook('PreInvocation', transcriptPath=str(self.cli / 'brain/parent/subagents/transcript_full.jsonl'))
        self.quiet()

        # Accept real agy 1.6.4/1.6.5 transcript_full.jsonl as well as legacy 1.5.x transcript.jsonl
        self.hook('PreInvocation', transcript_name='transcript_full.jsonl')
        self.event('running')
        self.hook('PreInvocation', transcript_name='transcript.jsonl')
        self.event('running')

        # Both legacy 1.5.x and 1.6.4+ uppercase terminationReason values are supported.
        self.hook('Stop', fullyIdle=False, terminationReason='NO_TOOL_CALL')
        self.quiet()
        self.hook('Stop', fullyIdle=True, terminationReason='NO_TOOL_CALL')
        self.event('stopped', 'turnEnded')
        self.hook('PreInvocation')
        self.event('running')
        self.hook('Stop', fullyIdle=True, terminationReason='ERROR', error='not-for-char')
        self.event('stopped', 'failure')

        # ask_question PreToolUse reports a question stop and immediately outputs {"decision":"allow"}
        self.hook('PreToolUse', toolCall={'id': 'tc-q1', 'name': 'ask_question', 'args': {'questions': []}})
        self.event('stopped', 'question')

        # Non-question tools never emit fake approval or force {"decision":"ask"}
        self.hook('PreToolUse', toolCall={'id': 'tc-cmd-1', 'name': 'run_command', 'args': {'CommandLine': 'echo hi'}})
        self.quiet()

        self.assertEqual(self.ask('stop'), {})
        self.assertEqual(self.ask('stop'), {})
        self.hook('PreInvocation')
        self.quiet()
        self.assertEqual(self.ask('start'), {})
        self.quiet()
        self.hook('PreInvocation')
        self.event('running')
        self.assertIsInstance(self.ask('unknown'), str)

    def socket_path(self):
        command = json.loads(self.config.read_text())[PLUGIN_ID]['PreInvocation'][0]['command']
        return Path(shlex.split(command)[2])

    def clear_socket_directory(self, socket_path):
        if self.adapter.poll() is None:
            self.finish()
        self.assertFalse(socket_path.exists())
        socket_path.with_suffix('.lock').unlink(missing_ok=True)
        if socket_path.parent.exists():
            socket_path.parent.rmdir()

    def test_concurrent_hooks_keep_complete_distinct_events(self):
        self.ask('install')
        self.addCleanup(self.clear_socket_directory, self.socket_path())
        self.assertEqual(self.ask('start'), {})
        conversation_ids = [FIXTURE['conversationId'][:-2] + f'{index:02x}' for index in range(24)]

        def send(native_id):
            transcript = self.cli / 'brain' / native_id / '.system_generated/logs/transcript_full.jsonl'
            self.hook('PreInvocation', conversationId=native_id, transcriptPath=str(transcript))

        with ThreadPoolExecutor(8) as executor:
            list(executor.map(send, conversation_ids))
        events = [self.frame()['event'] for _ in conversation_ids]
        self.assertCountEqual([event['nativeID'] for event in events], conversation_ids)
        self.assertTrue(all(event['state'] == 'running' and event['workEnd'] == PLUGIN_ID for event in events))
        self.quiet()

    def test_config_ownership_and_backup(self):
        self.config.parent.mkdir(parents=True)
        previous = '{"other":{"Stop":[]}}\n'
        self.config.write_text(previous)
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        installed = self.config.read_bytes()
        self.assertEqual(json.loads(installed)['other'], {'Stop': []})
        backups = list(self.config.parent.glob('hooks.json.char-*.bak'))
        self.assertEqual([backup.read_text() for backup in backups], [previous])
        self.assertEqual(self.ask('update')['status'], 'reloadRequired')
        self.assertEqual(self.config.read_bytes(), installed)
        self.assertEqual(list(self.config.parent.glob('hooks.json.char-*.bak')), backups)

        edited = json.loads(installed)
        edited[PLUGIN_ID]['Stop'][0]['command'] = 'external command'
        self.config.write_text(json.dumps(edited))
        before = self.config.read_bytes()
        self.assertEqual(self.ask('inspect')['status'], 'unavailable')
        self.assertIsInstance(self.ask('update'), str)
        self.assertIsInstance(self.ask('uninstall'), str)
        self.assertEqual(self.config.read_bytes(), before)

        self.config.write_bytes(installed)
        self.assertEqual(self.ask('uninstall')['status'], 'notInstalled')
        self.assertEqual(json.loads(self.config.read_text()), json.loads(previous))
        command = json.loads(installed)[PLUGIN_ID]['Stop'][0]['command']
        self.assertTrue(Path(shlex.split(command)[1]).is_file(), 'Old CLI snapshots retain a safe helper')
        self.assertEqual(self.ask('uninstall')['status'], 'notInstalled')

    def test_sigterm_releases_subscription(self):
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        self.assertEqual(self.ask('start'), {})
        socket_path = self.socket_path()
        self.addCleanup(self.clear_socket_directory, socket_path)
        self.assertTrue(socket_path.is_socket())
        self.adapter.terminate()
        self.assertEqual(self.adapter.wait(timeout=3), 0)
        self.assertFalse(socket_path.exists())
        self.hook('PreInvocation')


if __name__ == '__main__':
    unittest.main()
