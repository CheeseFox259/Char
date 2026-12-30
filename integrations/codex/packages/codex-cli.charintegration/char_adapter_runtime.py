"""Bounded Char adapter protocol runtime. Native request/receipt semantics stay in adapters.

Canonical source is copied into standalone packages; importing it starts no process or thread.
"""
import concurrent.futures
import json
import os
import signal
import select
import sys
import threading
import time


class ProtocolOutput:
    def __init__(self):
        self.lock = threading.Lock()
        self.state_lock = threading.Lock()
        self.descriptor = sys.stdout.fileno()
        self.closed = False
        os.set_blocking(self.descriptor, False)

    def abort(self):
        with self.state_lock:
            if self.closed: return
            self.closed = True
            try: os.close(self.descriptor)
            except OSError: pass

    def __call__(self, value):
        line = (json.dumps({**value, 'version': 1}, ensure_ascii=False, separators=(',', ':'))+'\n').encode()
        if len(line) > 1024*1024: raise ValueError('Adapter output frame exceeds limit')
        until = time.monotonic()+.2
        if not self.lock.acquire(timeout=.2):
            self.abort()
            raise TimeoutError('Adapter output busy')
        descriptor = None
        try:
            with self.state_lock:
                if self.closed: raise OSError('Adapter output closed')
                # An abort may close stdout concurrently. This writer owns its
                # duplicate until finally, so a reused fd cannot receive bytes.
                descriptor = os.dup(self.descriptor)
            remaining = memoryview(line)
            while remaining:
                if self.closed: raise OSError('Adapter output closed')
                seconds = until-time.monotonic()
                if seconds <= 0 or not select.select([], [descriptor], [], seconds)[1]:
                    raise OSError('Adapter output deadline')
                try: count = os.write(descriptor, remaining)
                except BlockingIOError: continue
                if count <= 0: raise OSError('Adapter output closed')
                remaining = remaining[count:]
        except OSError:
            # A partial JSON line must never be followed by another frame. EOF
            # makes the host discard the broken stream and recover the adapter.
            self.abort()
            raise
        finally:
            if descriptor is not None: os.close(descriptor)
            self.lock.release()


def serve(handle, close, emit, *, frame_limit=1024*1024, ordinary_seconds=2.7,
          maintenance_seconds=14.5, error='Adapter request unavailable'):
    """One process, four workers, sixteen admitted requests, admission-time deadlines.

    EOF drains admitted work within its original deadlines, then releases resources.
    SIGTERM wakes native waiters and immediately cleans up. Oversized/partial input ends the protocol stream.
    """
    executor = concurrent.futures.ThreadPoolExecutor(max_workers=4)
    capacity = threading.BoundedSemaphore(16)
    closed = False

    def finish():
        nonlocal closed
        if not closed:
            closed = True
            close()

    def terminate(_signal, _frame):
        try: finish()
        finally: os._exit(0)

    def respond(request, deadline):
        try:
            if request.get('version') != 1: raise ValueError('Unsupported protocol')
            if time.monotonic() >= deadline: raise TimeoutError('Request deadline')
            emit({'id': request['id'], 'result': handle(request, deadline)})
        except Exception:
            # Errors cannot expose native payloads, secrets or exception text.
            try: emit({'id': request.get('id', ''), 'error': error})
            except (OSError, ValueError): pass
        finally: capacity.release()

    previous = signal.signal(signal.SIGTERM, terminate)
    try:
        while True:
            line = sys.stdin.buffer.readline(frame_limit+1)
            if not line: break
            if len(line) > frame_limit or not line.endswith(b'\n'): break
            admitted_at = time.monotonic()
            deadline = admitted_at+ordinary_seconds
            try: request = json.loads(line)
            except (ValueError, UnicodeError): continue
            if not isinstance(request, dict): continue
            if request.get('method') in ('install', 'update', 'uninstall'):
                deadline = admitted_at+maintenance_seconds
            if not capacity.acquire(blocking=False):
                emit({'id': request.get('id', ''), 'error': 'Too many pending requests'}); continue
            try: executor.submit(respond, request, deadline)
            except Exception:
                capacity.release(); raise
    finally:
        try: executor.shutdown(wait=True, cancel_futures=False)
        finally:
            try: finish()
            finally: signal.signal(signal.SIGTERM, previous)
