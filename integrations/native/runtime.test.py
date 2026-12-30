"""Shared adapter checks cross its real stdin/stdout protocol seam."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

class RuntimeChecks(unittest.TestCase):
    def fixture(self, cleanup):
        return subprocess.Popen([sys.executable, '-B', __file__, '--fixture', str(cleanup)],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def test_queued_requests_share_admission_deadline_and_bounded_capacity(self):
        with tempfile.TemporaryDirectory() as root:
            marker = Path(root)/'closed'
            process = self.fixture(marker)
            try:
                frames = [{'version': 1, 'id': str(i), 'method': 'wait'} for i in range(17)]
                started = time.monotonic()
                process.stdin.write(b''.join((json.dumps(f)+'\n').encode() for f in frames)); process.stdin.flush()
                responses = [json.loads(process.stdout.readline()) for _ in frames]
                self.assertEqual({f['id'] for f in responses}, {str(i) for i in range(17)})
                self.assertTrue(any(f.get('error') == 'Too many pending requests' for f in responses))
                self.assertLess(time.monotonic()-started, 1.0, 'queued work must not get a new execution deadline')
                process.stdin.close(); self.assertEqual(process.wait(timeout=2), 0)
                self.assertEqual(marker.read_text(), 'closed')
            finally:
                if process.poll() is None: process.kill(); process.wait()
                process.stdout.close()

    def test_oversized_frame_cannot_be_reinterpreted_as_another_request(self):
        with tempfile.TemporaryDirectory() as root:
            marker = Path(root)/'closed'; process = self.fixture(marker)
            try:
                process.stdin.write(b' '*5000+b'\n'+b'{"version":1,"id":"late","method":"echo"}\n'); process.stdin.flush()
                self.assertEqual(process.wait(timeout=2), 0)
                self.assertEqual(process.stdout.read(), b'')
                self.assertEqual(marker.read_text(), 'closed')
            finally:
                if process.poll() is None: process.kill(); process.wait()
                process.stdin.close(); process.stdout.close()

    def test_host_that_stops_reading_cannot_block_eof_cleanup(self):
        with tempfile.TemporaryDirectory() as root:
            marker = Path(root)/'closed'; process = self.fixture(marker)
            try:
                process.stdin.write(b'{"version":1,"id":"flood","method":"flood"}\n'); process.stdin.flush()
                process.stdin.close()
                self.assertEqual(process.wait(timeout=2), 0, 'blocked stdout stalled cleanup')
                self.assertEqual(marker.read_text(), 'closed')
            finally:
                if process.poll() is None: process.kill(); process.wait()
                process.stdout.close()

    def test_concurrent_output_failure_closes_stream_before_input_eof(self):
        with tempfile.TemporaryDirectory() as root:
            marker = Path(root)/'closed'; process = self.fixture(marker)
            try:
                frames = [{'version': 1, 'id': str(i), 'method': 'flood'} for i in range(4)]
                process.stdin.write(b''.join((json.dumps(f)+'\n').encode() for f in frames)); process.stdin.flush()
                time.sleep(.5)  # Keep stdin open and let unread output exhaust its deadline.
                self.assertIsNone(process.poll())
                import select
                until = time.monotonic()+1
                while True:
                    self.assertGreater(until-time.monotonic(), 0, 'host cannot detect output failure')
                    self.assertTrue(select.select([process.stdout], [], [], until-time.monotonic())[0])
                    if not os.read(process.stdout.fileno(), 65536): break
                process.stdin.close(); self.assertEqual(process.wait(timeout=2), 0)
                self.assertEqual(marker.read_text(), 'closed')
            finally:
                if process.poll() is None: process.kill(); process.wait()
                if not process.stdin.closed: process.stdin.close()
                process.stdout.close()

    def test_hook_feedback_broker_flush_ack_handoff_and_disconnect(self):
        from char_hook_feedback import HookFeedbackBroker, hook_exchange
        emitted = []

        def fmt(record, answers):
            selected = (answers.get('decision') or {}).get('selected') or []
            if selected == ['allow']:
                return json.dumps({'decision': 'allow'})
            if selected == ['deny']:
                return json.dumps({'decision': 'deny', 'reason': 'Denied in Char'})
            raise ValueError('bad answer')

        with tempfile.TemporaryDirectory() as root:
            sock = Path(root) / 'priv' / 'feedback.sock'
            broker = HookFeedbackBroker('testEnd', sock, emitted.append, fmt, emit_intervention_on_accept=True)
            broker.start()
            try:
                helper = (
                    'import json, sys\n'
                    f'sys.path.insert(0, {json.dumps(str(Path(__file__).resolve().parent))})\n'
                    'from char_hook_feedback import hook_exchange\n'
                    'payload = json.loads(sys.stdin.read())\n'
                    'if not hook_exchange(sys.argv[1], payload, wait_seconds=5.0):\n'
                    '    print(\'{"decision":"ask"}\')\n'
                )
                ts = '2026-12-29T10:00:00.000Z'
                req_payload = {
                    'kind': 'feedback',
                    'event': {'workEnd': 'testEnd', 'nativeID': 's1', 'timestamp': ts, 'state': 'stopped', 'reason': 'approval'},
                    'feedback': {
                        'workEnd': 'testEnd', 'nativeID': 's1', 'requestID': 'req-1', 'revision': 'rev-1',
                        'stoppedAt': ts, 'kind': 'approval', 'title': 'Approve', 'detail': 'echo ok',
                        'questions': [{'id': 'decision', 'prompt': 'Allow?', 'options': [
                            {'id': 'allow', 'title': 'Allow', 'detail': ''},
                            {'id': 'deny', 'title': 'Deny', 'detail': ''},
                        ], 'multiple': False, 'required': True, 'allowsText': False, 'defaults': []}],
                    },
                }
                child = subprocess.Popen([sys.executable, '-B', '-c', helper, str(sock)],
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
                child.stdin.write(json.dumps(req_payload))
                child.stdin.close()
                until = time.monotonic() + 2.0
                while len(emitted) < 2 and time.monotonic() < until:
                    time.sleep(0.02)
                self.assertEqual(len(emitted), 2)
                chk = broker.handle_feedback('feedback.check', {'nativeID': 's1', 'requestID': 'req-1', 'revision': 'rev-1'}, time.monotonic() + 1)
                self.assertTrue(chk['valid'])
                bad = broker.handle_feedback('feedback.submit', {
                    'nativeID': 's1', 'requestID': 'req-1', 'revision': 'rev-1',
                    'submissionID': 'sub-bad', 'answers': {'decision': {'selected': ['invalid']}},
                }, time.monotonic() + 1)
                self.assertEqual(bad['status'], 'rejected')
                ok = broker.handle_feedback('feedback.submit', {
                    'nativeID': 's1', 'requestID': 'req-1', 'revision': 'rev-1',
                    'submissionID': 'sub-1', 'answers': {'decision': {'selected': ['allow']}},
                }, time.monotonic() + 2)
                self.assertEqual(ok['status'], 'accepted')
                dup = broker.handle_feedback('feedback.submit', {
                    'nativeID': 's1', 'requestID': 'req-1', 'revision': 'rev-1',
                    'submissionID': 'sub-1', 'answers': {'decision': {'selected': ['allow']}},
                }, time.monotonic() + 1)
                self.assertEqual(dup['status'], 'accepted')
                out = child.stdout.read().strip()
                self.assertEqual(child.wait(timeout=2), 0)
                child.stdout.close()
                self.assertEqual(json.loads(out), {'decision': 'allow'})
                self.assertEqual(emitted[-1]['event']['state'], 'running')
                self.assertEqual(emitted[-1]['event']['intervention'], 'userInput')

                # Handoff ("Open Agent") immediately releases blocking hook with passthrough fallback.
                req2 = {**req_payload, 'feedback': {**req_payload['feedback'], 'requestID': 'req-2'}}
                child2 = subprocess.Popen([sys.executable, '-B', '-c', helper, str(sock)],
                                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
                child2.stdin.write(json.dumps(req2))
                child2.stdin.close()
                until = time.monotonic() + 2.0
                while len(emitted) < 5 and time.monotonic() < until:
                    time.sleep(0.02)
                broker.handle_feedback('feedback.handoff', {'nativeID': 's1'}, time.monotonic() + 1)
                out2 = child2.stdout.read().strip()
                self.assertEqual(child2.wait(timeout=2), 0)
                child2.stdout.close()
                self.assertEqual(json.loads(out2), {'decision': 'ask'})
                chk2 = broker.handle_feedback('feedback.check', {'nativeID': 's1', 'requestID': 'req-2', 'revision': 'rev-1'}, time.monotonic() + 1)
                self.assertFalse(chk2['valid'])
            finally:
                broker.stop()

if __name__ == '__main__':
    if '--fixture' in sys.argv:
        from char_adapter_runtime import ProtocolOutput, serve
        def handle(request, deadline):
            if request['method'] == 'flood': emit({'event': {'payload': 'x'*500000}})
            if request['method'] == 'wait': time.sleep(max(0, deadline-time.monotonic()))
            return {'ok': True}
        emit = ProtocolOutput()
        serve(handle, lambda: Path(sys.argv[-1]).write_text('closed'), emit,
              frame_limit=4096, ordinary_seconds=.3)
    else: unittest.main()
