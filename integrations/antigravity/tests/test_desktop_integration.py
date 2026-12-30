import hashlib
import json
import os
from pathlib import Path
import select
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / 'packages/antigravity-desktop.charintegration'
FIXTURE = json.loads((ROOT / 'fixtures/pre-invocation.json').read_text())
PLUGIN_ID = 'com.char.integration.antigravity-desktop'


class DesktopIntegrationTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="agy-desktop '测试 $ ")
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.app = self.home / '.gemini/antigravity'
        self.config = self.home / '.gemini/config/hooks.json'
        support = self.home / 'Char Support'
        self.package = self.home / PACKAGE.name
        shutil.copytree(PACKAGE, self.package)
        manifest = json.loads((self.package / 'manifest.json').read_text())
        self.env = {**os.environ, 'HOME': str(self.home), 'CHAR_SUPPORT_DIRECTORY': str(support),
                    'CHAR_PLUGIN_CONFIG': '{}', 'CHAR_PLUGIN_VERSION': manifest['version'] or '0.1.0',
                    'CHAR_WORK_END': PLUGIN_ID, 'PATH': '/usr/bin:/bin'}
        self.adapter = subprocess.Popen([sys.executable, manifest['adapter']['entrypoint']],
                                        cwd=self.package, env=self.env, stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, bufsize=0)
        self.addCleanup(self.finish)

    def finish(self):
        try:
            self.adapter.stdin.close()
            self.assertEqual(self.adapter.wait(timeout=3), 0)
        finally:
            if self.adapter.poll() is None:
                self.adapter.kill()
                self.adapter.wait()
            self.adapter.stdout.close()

    def frame(self):
        self.assertTrue(select.select([self.adapter.stdout], [], [], 2)[0], 'No protocol frame')
        frame = json.loads(self.adapter.stdout.readline())
        self.assertEqual(frame['version'], 1)
        return frame

    def ask(self, method):
        self.adapter.stdin.write((json.dumps({'version': 1, 'id': method, 'method': method, 'params': {}})+'\n').encode())
        response = self.frame()
        self.assertEqual(response['id'], method)
        return response.get('result', response.get('error'))

    def hook_command(self, name):
        entry = json.loads(self.config.read_text())[PLUGIN_ID][name][0]
        if name == 'PreToolUse':
            return entry['hooks'][0]['command']
        return entry['command']

    def hook(self, name, **changes):
        command = self.hook_command(name)
        payload = {**FIXTURE, 'transcriptPath': FIXTURE['transcriptPath'].replace('${CLI_ROOT}', str(self.app)),
                   **changes}
        result = subprocess.run(command, shell=True, input=json.dumps(payload).encode(), env=self.env,
                                capture_output=True, timeout=2)
        self.assertEqual((result.returncode, result.stderr), (0, b''))
        self.assertEqual(json.loads(result.stdout), {'decision': 'allow'} if name in ('Stop', 'PreToolUse') else {})

    def event(self, state, reason=None):
        event = self.frame()['event']
        expected = {'workEnd': PLUGIN_ID, 'nativeID': FIXTURE['conversationId'], 'state': state}
        if reason:
            expected['reason'] = reason
        self.assertEqual({key: value for key, value in event.items() if key != 'timestamp'}, expected)
        self.assertRegex(event['timestamp'], r'^\d{4}-\d\d-\d\dT.*Z$')

    def quiet(self):
        self.assertFalse(select.select([self.adapter.stdout], [], [], .1)[0])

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

    def test_app_hook_monitors_only_desktop_events(self):
        self.assertEqual(self.ask('hello'), {'protocolVersion': 1})
        self.assertEqual(self.ask('inspect')['status'], 'notInstalled')
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        socket_path = self.socket_path()
        self.addCleanup(self.clear_socket_directory, socket_path)
        self.assertEqual(self.ask('inspect')['status'], 'ready')
        self.assertEqual(self.ask('start'), {})
        self.hook('PreInvocation')
        self.event('running')
        self.hook('PreInvocation', transcriptPath=str(self.home / '.gemini/antigravity-cli/brain/session/transcript.jsonl'))
        self.quiet()
        self.hook('Stop', fullyIdle=True, terminationReason='model_stop')
        self.event('stopped', 'turnEnded')
        full_transcript = str(self.app / 'brain' / FIXTURE['conversationId'] / '.system_generated/logs/transcript_full.jsonl')
        self.hook('PreInvocation', transcriptPath=full_transcript)
        self.event('running')
        self.hook('PreInvocation', transcriptPath=str(self.home / '.gemini/antigravity-cli/brain' / FIXTURE['conversationId'] / '.system_generated/logs/transcript_full.jsonl'))
        self.quiet()
        self.hook('Stop', transcriptPath=full_transcript, fullyIdle=True, terminationReason='NO_TOOL_CALL')
        self.event('stopped', 'turnEnded')
        self.hook('Stop', transcriptPath=full_transcript, fullyIdle=True, terminationReason='ERROR')
        self.event('stopped', 'failure')
        self.hook('Stop', transcriptPath=full_transcript, fullyIdle=True, terminationReason='MAX_INVOCATIONS')
        self.event('stopped', 'failure')
        self.hook('Stop', transcriptPath=full_transcript, fullyIdle=True, terminationReason='MAX_FORCED_INVOCATIONS')
        self.event('stopped', 'failure')
        self.hook('Stop', transcriptPath=full_transcript, fullyIdle=True, terminationReason='MAX_TOKEN_BUDGET_EXCEEDED')
        self.event('stopped', 'failure')
        self.hook('Stop', transcriptPath=full_transcript, fullyIdle=True, terminationReason='USER_CANCELED')
        self.event('stopped', 'unclassified')
        self.hook('PreToolUse', transcriptPath=full_transcript, toolCall={'id': 'tc-q1', 'name': 'ask_question', 'args': {}})
        self.event('stopped', 'question')
        self.assertEqual(self.ask('stop'), {})

    def test_update_migrates_legacy_owned_nested_desktop_hooks(self):
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        self.addCleanup(self.clear_socket_directory, self.socket_path())
        current = json.loads(self.config.read_text())
        legacy_block = {hook: [{'hooks': entries}] for hook, entries in current[PLUGIN_ID].items()}
        marker_content = json.dumps(legacy_block, sort_keys=True, separators=(',', ':')).encode()
        marker_name = f'owned-{hashlib.sha256(marker_content).hexdigest()}'
        (self.home / 'Char Support/antigravity-desktop' / marker_name).write_bytes(marker_content)
        current[PLUGIN_ID] = legacy_block
        self.config.write_text(json.dumps(current, indent=2) + '\n')

        self.assertEqual(self.ask('inspect')['status'], 'reloadRequired')
        self.assertEqual(self.ask('update')['status'], 'reloadRequired')
        self.assertEqual(self.ask('inspect')['status'], 'ready')
        migrated = json.loads(self.config.read_text())[PLUGIN_ID]
        self.assertIn('command', migrated['PreInvocation'][0])
        self.assertIn('command', migrated['Stop'][0])
        self.assertNotIn('hooks', migrated['PreInvocation'][0])
        self.assertNotIn('hooks', migrated['Stop'][0])


if __name__ == '__main__':
    unittest.main()
