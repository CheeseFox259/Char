import json
import platform
import socket
import statistics
import subprocess
import sys
import time

from test_integration import FIXTURE, IntegrationTest


def sample(pid):
    cpu, rss = subprocess.check_output(['ps', '-p', str(pid), '-o', 'time=', '-o', 'rss='], text=True).split()
    seconds = 0.0
    for component in cpu.replace('-', ':').split(':'):
        seconds = seconds * 60 + float(component)
    return {'at_s': time.monotonic(), 'cpu_s': seconds, 'rss_KiB': int(rss)}


def measure(case):
    host = subprocess.run(['pgrep', '-x', 'Char'], capture_output=True, text=True).stdout.splitlines()
    host_pid = int(host[0]) if len(host) == 1 else None
    host_samples = []
    case.ask('install')
    path = case.socket_path()
    case.addCleanup(case.clear_socket_directory, path)
    start = time.monotonic()
    case.ask('start')
    start_ms = (time.monotonic() - start) * 1000
    case.hook('PreInvocation')
    event = case.frame()['event']
    event.pop('workEnd')
    packet = json.dumps(event).encode()

    hook_ms = []
    for _ in range(15):
        start = time.monotonic()
        case.hook('PreInvocation')
        hook_ms.append((time.monotonic() - start) * 1000)
        case.event('running')

    push_ms = []
    wire_msg = (json.dumps({'kind': 'event', 'event': {'workEnd': case.env['CHAR_WORK_END'], **event}}, separators=(',', ':')) + '\n').encode()
    for _ in range(30):
        start = time.monotonic()
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(str(path))
            client.sendall(wire_msg)
            client.recv(1024)
        case.event('running')
        push_ms.append((time.monotonic() - start) * 1000)

    time.sleep(1)
    idle = []
    for index in range(11):
        idle.append(sample(case.adapter.pid))
        if host_pid:
            host_samples.append(sample(host_pid))
        if index < 10:
            time.sleep(2)
    footprint = subprocess.run(['/usr/bin/footprint', '-p', str(case.adapter.pid)], capture_output=True, text=True)
    return {'macOS': platform.mac_ver()[0], 'arch': platform.machine(), 'python': sys.version.split()[0],
            'adapter_pid': case.adapter.pid, 'start_request_ms': start_ms, 'idle_samples': idle,
            'adapter_footprint_summary': [line.strip() for line in footprint.stdout.splitlines()
                                          if 'footprint' in line.lower() and 'peak' not in line.lower()],
            'existing_Char_pid': host_pid, 'existing_Char_idle_context': host_samples,
            'hook_fixture_bytes': len(json.dumps(FIXTURE).encode()), 'event_bytes': len(packet),
            'hook_start_to_exit_ms': hook_ms, 'hook_median_ms': statistics.median(hook_ms),
            'socket_send_to_stdout_ms': push_ms, 'socket_p95_ms': sorted(push_ms)[28]}


if __name__ == '__main__':
    case = IntegrationTest()
    try:
        case.setUp()
        result = measure(case)
    finally:
        case.doCleanups()
    print(json.dumps(result, indent=2))
