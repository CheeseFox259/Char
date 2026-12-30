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
PACKAGE = ROOT / 'packages/deepseek-desktop.charintegration'


class DeepSeekAdapterTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='char-dsh-adapter-')
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.support = self.home / 'CharSupport'
        self.fb_dir = self.support / 'deepseek-feedback'
        self.events = self.support / 'harness-hooks.jsonl'
        self.patch = self.home / '.dsh/profiles/desktop/cordis.patch.yml'
        self.package = self.home / PACKAGE.name
        shutil.copytree(PACKAGE, self.package)
        hook_bin = self.home / 'char-hook'
        hook_bin.write_text('#!/bin/sh\nexit 0\n')
        hook_bin.chmod(0o700)
        self.env = {
            **os.environ,
            'HOME': str(self.home),
            'CHAR_SUPPORT_DIRECTORY': str(self.support),
            'CHAR_HOOK_EVENTS': str(self.events),
            'CHAR_HOOK_BINARY': str(hook_bin),
            'CHAR_NATIVE_ROOT': str(ROOT.parent),
            'CHAR_PLUGIN_CONFIG': '{}',
            'CHAR_WORK_END': 'deepseekDesktop',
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

    def _raw_frame(self, timeout=3.0):
        self.assertTrue(select.select([self.adapter.stdout], [], [], timeout)[0], 'Missing DeepSeek frame')
        frame = json.loads(self.adapter.stdout.readline())
        self.assertEqual(frame['version'], 1)
        return frame

    def frame(self, timeout=3.0):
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

    def test_end_to_end_cordis_bridge_and_python_adapter(self):
        self.assertEqual(self.ask('hello'), {
            'protocolVersion': 1,
            'extensions': ['interaction-v1'],
            'feedbackKinds': ['approval', 'questionnaire', 'shortReply'],
        })
        self.assertEqual(self.ask('inspect')['status'], 'notInstalled')
        self.assertEqual(self.ask('install')['status'], 'reloadRequired')
        self.assertEqual(self.ask('inspect')['status'], 'ready')
        self.assertIn('feedbackDirectory:', self.patch.read_text())
        self.assertEqual(self.ask('start'), {})

        # Spawn a mock Cordis host running the real integrations/deepseek/index.js module.
        node_driver = f"""
import {{ observe }} from {json.dumps(str(ROOT / 'index.js'))};
const keepAlive = setInterval(() => {{}}, 1000);
const handlers = new Map();
const root = {{ id: 'dsh-sess-1', header: {{}} }};
const ctx = {{
  handlers,
  agents: {{ roots: () => [{{ session: root }}] }},
  logger: {{ warn() {{}} }},
  on(name, fn) {{ handlers.set(name, fn); }},
  effect() {{}},
}};
const bridge = observe(ctx, {{
  eventsFile: {json.dumps(str(self.events))},
  feedbackDirectory: {json.dumps(str(self.fb_dir))},
}});
setTimeout(async () => {{
  handlers.get('session/event')(root, {{ type: 'approval/asked', time: Date.now(), data: {{ id: 'ap-99', toolName: 'bash', reason: 'npm test' }} }});
  const outcome = await handlers.get('approval/request')(
    {{ agent: {{ session: root }}, toolName: 'bash', reason: 'npm test' }},
    () => new Promise(() => {{}}),
  );
  handlers.get('session/event')(root, {{ type: 'approval/decided', time: Date.now(), data: {{ id: 'ap-99', outcome }} }});
  console.log(JSON.stringify({{ outcome }}));
  setTimeout(() => {{
    clearInterval(keepAlive);
    bridge.close();
    process.exit(0);
  }}, 100);
}}, 700);
"""
        host_proc = subprocess.Popen(['node', '--input-type=module', '-e', node_driver],
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            evt = self.frame(timeout=4.0)['event']
            fb = self.frame(timeout=4.0)['feedback']
            self.assertEqual((evt['workEnd'], evt['state'], evt['reason']), ('deepseekDesktop', 'stopped', 'approval'))
            self.assertEqual(fb['requestID'], 'ap-99')
            self.assertEqual(fb['stoppedAt'], evt['timestamp'])

            chk = self.ask('feedback.check', {
                'nativeID': 'dsh-sess-1', 'requestID': 'ap-99', 'revision': fb['revision'],
            })
            self.assertTrue(chk['valid'])

            sub = self.ask('feedback.submit', {
                'nativeID': 'dsh-sess-1',
                'requestID': 'ap-99',
                'revision': fb['revision'],
                'submissionID': 'sub-dsh-1',
                'answers': {'decision': {'selected': ['allow']}},
            })
            self.assertEqual(sub['status'], 'accepted')
            resumed = self.frame(timeout=3.0)['event']
            self.assertEqual(resumed['state'], 'running')
            out, err = host_proc.communicate(timeout=3)
            self.assertEqual(host_proc.returncode, 0, err)
            self.assertEqual(json.loads(out.strip()), {'outcome': 'allowed-once'})
        finally:
            if host_proc.poll() is None:
                host_proc.kill()
                host_proc.wait()

        self.assertEqual(self.ask('uninstall')['status'], 'notInstalled')


if __name__ == '__main__':
    unittest.main()
