import json
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
CLI_ID = 'com.char.integration.antigravity-cli'
DESKTOP_ID = 'com.char.integration.antigravity-desktop'


class SharedMaintenanceTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='agy-dual-maintenance')
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.config = self.home / '.gemini/config/hooks.json'
        self.config.parent.mkdir(parents=True)
        self.config.write_text('{"other":{"Stop":[]}}\n')
        self.support = self.home / 'Char Support'
        self.adapters = {}
        for identity in (CLI_ID, DESKTOP_ID):
            package = self.home / f'{identity}.charintegration'
            source = ROOT / 'packages' / f'{identity.removeprefix("com.char.integration.")}.charintegration'
            shutil.copytree(source, package)
            manifest = json.loads((package / 'manifest.json').read_text())
            env = {**os.environ, 'HOME': str(self.home), 'CHAR_SUPPORT_DIRECTORY': str(self.support),
                   'CHAR_PLUGIN_CONFIG': '{}', 'CHAR_PLUGIN_VERSION': '0.1.0', 'CHAR_WORK_END': identity,
                   'PATH': f'{self.home}/bin:/usr/bin:/bin'}
            if identity == CLI_ID:
                binary = self.home / 'bin'
                binary.mkdir(exist_ok=True)
                agy = binary / 'agy'
                agy.write_text('#!/bin/sh\nprintf "1.5.18\\n"\n')
                agy.chmod(0o700)
            process = subprocess.Popen([sys.executable, manifest['adapter']['entrypoint']], cwd=package,
                                       env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
            self.adapters[identity] = process
        self.addCleanup(self.finish)

    def finish(self):
        for process in self.adapters.values():
            try:
                process.stdin.close()
                self.assertEqual(process.wait(timeout=3), 0)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                process.stdout.close()

    def request(self, identity, method):
        process = self.adapters[identity]
        request_id = f'{identity}-{method}'
        process.stdin.write((json.dumps({'version': 1, 'id': request_id, 'method': method, 'params': {}})+'\n').encode())
        process.stdin.flush()
        self.assertTrue(select.select([process.stdout], [], [], 3)[0], f'No response for {request_id}')
        response = json.loads(process.stdout.readline())
        self.assertEqual(response['id'], request_id)
        return response.get('result', response.get('error'))

    def install_both(self):
        for identity in self.adapters:
            process = self.adapters[identity]
            request_id = f'{identity}-install'
            process.stdin.write((json.dumps({'version': 1, 'id': request_id, 'method': 'install', 'params': {}})+'\n').encode())
            process.stdin.flush()
        results = {}
        for identity, process in self.adapters.items():
            self.assertTrue(select.select([process.stdout], [], [], 3)[0])
            response = json.loads(process.stdout.readline())
            results[identity] = response.get('result', response.get('error'))
        for identity, result in list(results.items()):
            if isinstance(result, str):
                results[identity] = self.request(identity, 'install')
        self.assertEqual([results[identity]['status'] for identity in results], ['reloadRequired', 'reloadRequired'])
        configuration = json.loads(self.config.read_text())
        self.assertIn(CLI_ID, configuration)
        self.assertIn(DESKTOP_ID, configuration)
        for identity in self.adapters:
            self.assertEqual(self.request(identity, 'inspect')['status'], 'ready')
        cli_hook = configuration[CLI_ID]['PreInvocation'][0]['command']
        desktop_hook = configuration[DESKTOP_ID]['PreInvocation'][0]['command']
        self.assertNotEqual(cli_hook, desktop_hook)

    def test_concurrent_install_and_both_uninstall_orders_preserve_each_client(self):
        self.install_both()
        for first in (CLI_ID, DESKTOP_ID):
            with self.subTest(first=first):
                second = DESKTOP_ID if first == CLI_ID else CLI_ID
                self.assertEqual(self.request(first, 'uninstall')['status'], 'notInstalled')
                configuration = json.loads(self.config.read_text())
                self.assertNotIn(first, configuration)
                self.assertIn(second, configuration)
                self.assertEqual(configuration['other'], {'Stop': []})
                self.assertEqual(self.request(first, 'inspect')['status'], 'notInstalled')
                self.assertEqual(self.request(second, 'inspect')['status'], 'ready')
                self.assertEqual(self.request(second, 'uninstall')['status'], 'notInstalled')
                self.assertNotIn(second, json.loads(self.config.read_text()))
                if second == DESKTOP_ID:
                    self.install_both()


if __name__ == '__main__':
    unittest.main()
