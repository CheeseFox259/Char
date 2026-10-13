"""Opt-in read-only Desktop observer sampling; never submits native answers."""
import ctypes
import json
import os
from pathlib import Path
import queue
import subprocess
import sys
import threading
import time

ROOT = Path(__file__).resolve().parents[1]


class Usage(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        "user", "system", "idle_wakeups", "interrupt_wakeups", "pageins", "wired", "resident", "physical",
        "start", "exit", "child_user", "child_system", "child_idle", "child_interrupt", "child_pageins",
        "child_elapsed", "disk_read", "disk_write")]


def measure(mode):
    runtime = "/usr/bin/python3"
    command = [runtime, "-u", str(ROOT / "packages/codex-desktop-feedback.charintegration/adapter.py")]
    if mode == "baseline": command = [runtime, "-u", "-c", "import sys; sys.stdin.read()"]
    env = dict(os.environ, CHAR_WORK_END="codexDesktop", CHAR_PLUGIN_CONFIG="{}")
    process = subprocess.Popen(command, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    responses = queue.Queue()
    def drain():
        for line in process.stdout:
            frame = json.loads(line)
            if "id" in frame: responses.put(frame)
    reader = threading.Thread(target=drain, daemon=True); reader.start()
    started = time.monotonic()
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    lib.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.POINTER(Usage)]
    try:
        if mode != "baseline":
            for method in ["hello", "inspect", "start"]:
                process.stdin.write(json.dumps({"version": 1, "id": method, "method": method, "params": {}})+"\n"); process.stdin.flush()
                reply = responses.get(timeout=3)
                assert reply["id"] == method and "result" in reply, reply
                if method == "inspect": assert reply["result"]["status"] == "ready", reply
        startup = time.monotonic()-started
        time.sleep(3)
        samples = []
        for index in range(21):
            usage = Usage()
            if lib.proc_pid_rusage(process.pid, 2, ctypes.byref(usage)): raise OSError("process usage unavailable")
            samples.append({"t": time.monotonic(), "cpu_ns": usage.user+usage.system,
                            "rss_bytes": usage.resident, "physical_bytes": usage.physical})
            if index < 20: time.sleep(1)
        seconds = samples[-1]["t"]-samples[0]["t"]
        result = {"mode": mode, "runtime": runtime, "pid": process.pid, "startup_seconds": startup,
                  "warmup_seconds": 3, "interval_seconds": 1, "samples": samples,
                  "cpu_percent_one_core": (samples[-1]["cpu_ns"]-samples[0]["cpu_ns"])/1e9/seconds*100,
                  "rss_mib_mean": sum(s["rss_bytes"] for s in samples)/len(samples)/1048576,
                  "rss_mib_max": max(s["rss_bytes"] for s in samples)/1048576,
                  "physical_mib_max": max(s["physical_bytes"] for s in samples)/1048576}
        process.stdin.close(); assert process.wait(timeout=3) == 0
        result["exit_code"] = process.returncode
        print(json.dumps(result, indent=2))
    finally:
        if process.poll() is None: process.kill(); process.wait()
        reader.join(timeout=2); process.stdout.close(); process.stderr.close()


if __name__ == "__main__": measure(sys.argv[1] if len(sys.argv) > 1 else "desktop")
