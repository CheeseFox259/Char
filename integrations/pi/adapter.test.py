import json
import socket
import select
import threading
import time
import uuid
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

PACKAGE = Path(__file__).resolve().parent/'packages/pi.charintegration'

class Maintenance(unittest.TestCase):
    def test_install_update_uninstall_preserve_user_files_and_backups(self):
        with tempfile.TemporaryDirectory(prefix='char-pi-lifecycle-') as temporary:
            root = Path(temporary); extension = root/'extension quote " $ test'
            binary = root/'char-hook'; binary.write_text('#!/bin/sh\nexit 0\n'); binary.chmod(0o700)
            env = {**os.environ, 'CHAR_SUPPORT_DIRECTORY': str(root), 'CHAR_HOOK_BINARY': str(binary),
                   'CHAR_HOOK_EVENTS': str(root/'events.jsonl'), 'CHAR_PLUGIN_CONFIG': json.dumps({'extensionDirectory': str(extension)})}
            p = subprocess.Popen([sys.executable, '-B', str(PACKAGE/'adapter.py')], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            counter = 0
            def request(method):
                nonlocal counter
                counter += 1; p.stdin.write(json.dumps({'version': 1, 'id': str(counter), 'method': method})+'\n'); p.stdin.flush()
                frame = json.loads(p.stdout.readline()); self.assertEqual(frame['id'], str(counter)); return frame
            try:
                self.assertEqual(request('inspect')['result']['status'], 'notInstalled')
                self.assertEqual(request('install')['result']['status'], 'reloadRequired')
                self.assertEqual(request('inspect')['result']['status'], 'ready')
                (extension/'index.js').write_text('legacy entry')
                (extension/'observer.mjs').write_text('legacy observer')
                (extension/'user.txt').write_text('keep me')
                self.assertEqual(request('update')['result']['status'], 'reloadRequired')
                self.assertFalse((extension/'index.js').exists())
                self.assertFalse((extension/'observer.mjs').exists())
                self.assertTrue(list((root/'integration-backups').glob('*/index.js')))
                self.assertEqual(request('uninstall')['result']['status'], 'notInstalled')
                self.assertEqual((extension/'user.txt').read_text(), 'keep me')
                self.assertTrue(list((root/'integration-backups').glob('*/index.ts')))
                self.assertIn('error', request('install'), 'unowned remaining user files must not be overwritten')
            finally:
                p.stdin.close(); self.assertEqual(p.wait(timeout=3), 0); p.stdout.close()

class BoundedNativeTransport(unittest.TestCase):
    def test_nonresponsive_subscription_does_not_accumulate_clients(self):
        self.exercise(False)

    def test_full_socket_send_stays_within_request_deadline(self):
        self.exercise(True)

    def test_queued_feedback_uses_original_request_deadline(self):
        self.exercise(True, queued=True)

    def exercise(self, acknowledge, queued=False):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary); directory = root/'feedback'; directory.mkdir(mode=0o700)
            socket_dir = Path('/tmp/char-pi-'+str(os.getuid())); socket_dir.mkdir(exist_ok=True, mode=0o700)
            path = socket_dir/('test-'+uuid.uuid4().hex[:12]+'.sock')
            server = socket.socket(socket.AF_UNIX); server.bind(str(path)); path.chmod(0o600); server.listen(8); server.settimeout(.1)
            token = uuid.uuid4().hex
            (directory/'native.sock.json').write_text(json.dumps({'version': 1, 'socketPath': str(path), 'token': token, 'nativeID': 'blocked-pi'})); (directory/'native.sock.json').chmod(0o600)
            active = set(); accepted = []; halt = threading.Event(); maximum = [0]
            def reader(connection):
                connection.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024)
                connection.settimeout(.1); buffer = b''
                try:
                    while not halt.is_set():
                        if acknowledge and buffer.endswith(b'\n'):
                            request = json.loads(buffer); connection.sendall((json.dumps({'id': request['id'], 'result': {}})+'\n').encode())
                            # Native event confirms the endpoint is connected;
                            # don't guess readiness with a startup sleep.
                            time.sleep(.05)
                            connection.sendall((json.dumps({'event': {'workEnd': 'pi', 'nativeID': 'blocked-pi', 'timestamp': '2026-10-13T00:00:00Z', 'state': 'running'}})+'\n').encode())
                            # Keep the socket open without reading any more bytes.
                            halt.wait(5); break
                        try: piece = connection.recv(8192)
                        except socket.timeout: continue
                        if not piece: break
                        buffer += piece
                finally: active.discard(connection); connection.close()
            def accept():
                while not halt.is_set():
                    try: connection, _ = server.accept()
                    except socket.timeout: continue
                    except OSError: break
                    active.add(connection); accepted.append(connection); maximum[0] = max(maximum[0], len(active))
                    threading.Thread(target=reader, args=(connection,), daemon=True).start()
            worker = threading.Thread(target=accept, daemon=True); worker.start()
            p = subprocess.Popen([sys.executable, '-B', str(PACKAGE/'adapter.py')], env={**os.environ, 'CHAR_HOOK_EVENTS': str(root/'events'), 'CHAR_PLUGIN_CONFIG': json.dumps({'feedbackDirectory': str(directory)})}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            def send(ident, method, params={}):
                p.stdin.write(json.dumps({'version': 1, 'id': ident, 'method': method, 'params': params})+'\n'); p.stdin.flush()
            try:
                send('start', 'start'); self.assertEqual(json.loads(p.stdout.readline())['id'], 'start')
                if acknowledge:
                    event = json.loads(p.stdout.readline()); self.assertEqual(event['event']['nativeID'], 'blocked-pi')
                    started = time.monotonic()
                    count = 5 if queued else 1
                    for index in range(count):
                        send('blocked-'+str(index), 'feedback.submit', {'nativeID': 'blocked-pi', 'requestID': 'question', 'revision': 'one', 'submissionID': str(index), 'answers': {'answer': {'text': 'x'*220000}}})
                    received = set()
                    for _ in range(count):
                        frame = json.loads(p.stdout.readline()); received.add(frame['id']); self.assertIn('error', frame)
                    self.assertEqual(received, {'blocked-'+str(index) for index in range(count)})
                    self.assertLess(time.monotonic()-started, 3.2)
                else:
                    time.sleep(1.8); self.assertGreaterEqual(len(accepted), 2); self.assertLessEqual(maximum[0], 1)
                send('stop', 'stop'); self.assertEqual(json.loads(p.stdout.readline())['id'], 'stop')
                p.stdin.close(); self.assertEqual(p.wait(timeout=3), 0)
            finally:
                if p.poll() is None: p.kill(); p.wait()
                p.stdout.close(); halt.set(); server.close(); worker.join(timeout=1)
                for connection in list(active): connection.close()
                path.unlink(missing_ok=True)

class HookFallback(unittest.TestCase):
    def test_first_event_split_utf8_truncate_and_rotate_reach_host_without_socket(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary); events = root/'events.jsonl'
            p = subprocess.Popen([sys.executable, '-B', str(PACKAGE/'adapter.py')],
                                 env={**os.environ, 'CHAR_HOOK_EVENTS': str(events)},
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            def receive():
                self.assertTrue(select.select([p.stdout], [], [], 1)[0], 'hook event was not delivered promptly')
                return json.loads(p.stdout.readline())
            def event(ident):
                return (json.dumps({'key': {'workEnd': 'pi', 'nativeID': ident},
                                    'timestamp': 813000000, 'state': {'running': {}},
                                    'target': {'sessionName': '中文'}}, ensure_ascii=False)+'\n').encode()
            try:
                p.stdin.write(b'{"version":1,"id":"start","method":"start"}\n'); p.stdin.flush()
                self.assertEqual(receive()['id'], 'start')
                events.write_bytes(event('first-'+('x'*400)))
                self.assertEqual(receive()['event']['nativeID'], 'first-'+('x'*400))
                data = event('split'); split = data.index('中'.encode())+1
                with events.open('ab') as f: f.write(data[:split])
                self.assertFalse(select.select([p.stdout], [], [], .08)[0], 'partial UTF-8 line published')
                with events.open('ab') as f: f.write(data[split:])
                self.assertEqual(receive()['event']['nativeID'], 'split')
                events.write_bytes(event('short'))
                self.assertEqual(receive()['event']['nativeID'], 'short')
                replacement = root/'replacement'; replacement.write_bytes(event('rotated')); replacement.replace(events)
                self.assertEqual(receive()['event']['nativeID'], 'rotated')
                for index in range(8):
                    p.stdin.write((json.dumps({'version': 1, 'id': 'stop', 'method': 'stop'})+'\n').encode()); p.stdin.flush()
                    self.assertEqual(receive()['id'], 'stop')
                    with events.open('ab') as f: f.write(event('inactive-'+str(index)))
                    p.stdin.write((json.dumps({'version': 1, 'id': 'start', 'method': 'start'})+'\n').encode()); p.stdin.flush()
                    self.assertEqual(receive()['id'], 'start')
                    with events.open('ab') as f: f.write(event('active-'+str(index)))
                    self.assertEqual(receive()['event']['nativeID'], 'active-'+str(index), 'reactivation replayed inactive history')
                p.stdin.close(); self.assertEqual(p.wait(timeout=3), 0)
            finally:
                if p.poll() is None: p.kill(); p.wait()
                p.stdout.close()

if __name__ == '__main__': unittest.main()
