"""Owned protocol fixture; no Warp instance or user terminal is controlled."""
import json
import os
from pathlib import Path
import socket
import sys
import threading
import time

root, mode = Path(sys.argv[1]), sys.argv[2]
os.umask(0o077)
identity = 'inst_' + 'f' * 32
broker = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
broker.bind(str(root / (identity + '.broker.sock')))
broker.listen()
http = socket.socket()
http.bind(('127.0.0.1', 0))
http.listen()
(root / (identity + '.json')).write_text(json.dumps({
    'protocol_version': 1, 'instance_id': identity, 'pid': os.getpid(),
    'channel': 'warp-oss', 'app_id': 'dev.warp.WarpOss',
    'endpoint': {'host': '127.0.0.1', 'port': http.getsockname()[1]},
    'credential_broker': {'socket_path': identity + '.broker.sock'},
}))

def grant():
    while True:
        conn, _ = broker.accept()
        with conn:
            body = b''
            while chunk := conn.recv(4096):
                body += chunk
            request = json.loads(body)
            try:
                if mode == 'broker-trickle':
                    for _ in range(40):
                        conn.sendall(b' ')
                        time.sleep(.05)
                else:
                    conn.sendall(json.dumps({'grant': {'instance_id': identity,
                        'action': request['action']}, 'bearer_token': 'owned-test-credential'}).encode())
            except BrokenPipeError:
                pass

threading.Thread(target=grant, daemon=True).start()
print('ready', flush=True)
while True:
    conn, _ = http.accept()
    with conn:
        body = b''
        while b'\r\n\r\n' not in body:
            body += conn.recv(4096)
        header, body = body.split(b'\r\n\r\n', 1)
        length = next(int(line.split(b':', 1)[1]) for line in header.split(b'\r\n') if line.lower().startswith(b'content-length:'))
        while len(body) < length:
            body += conn.recv(4096)
        request = json.loads(body)
        result = json.dumps({'protocol_version': 1, 'request_id': request['request_id'],
            'response': {'status': 'ok', 'data': {'panes': [{'pane_id': 'pane', 'tab_id': 'tab',
                'window_id': 'window', 'session_uuid': 'a' * 32, 'has_keyboard_focus': True}]}}}).encode()
        sent = 0
        try:
            conn.sendall(b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n')
            chunks = [result] + [b' ' * (65536 if mode == 'oversize' else 1)] * 40
            for chunk in chunks:
                conn.sendall(f'{len(chunk):x}\r\n'.encode() + chunk + b'\r\n')
                sent += 1
                time.sleep(.02 if mode == 'oversize' else .05)
            conn.sendall(b'0\r\n\r\n')
        except (BrokenPipeError, ConnectionResetError):
            pass
        (root / 'summary.json').write_text(json.dumps({'chunksSent': sent}))
