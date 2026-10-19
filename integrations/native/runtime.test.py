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
