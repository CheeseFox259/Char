"""Opt-in read-only Desktop observer sampling; never submits native answers."""
import argparse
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


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


def measure(mode, runtime=None, warmup=3, sample_count=21):
    timebase = Timebase()
    system = ctypes.CDLL(None)
    if system.mach_timebase_info(ctypes.byref(timebase)) or not timebase.denom:
        raise OSError("Mach timebase unavailable")
    seconds_per_tick = timebase.numer / timebase.denom / 1e9
    runtime = os.path.realpath(runtime or sys.executable)
    command = [runtime, "-B", "-u", str(ROOT / "packages/codex-desktop-feedback.charintegration/adapter.py")]
    if mode == "baseline": command = [runtime, "-B", "-u", "-c", "import sys; sys.stdin.read()"]
    if mode == "imports":
        package = str(ROOT / "packages/codex-desktop-feedback.charintegration")
        command = [runtime, "-B", "-u", "-c", f"import sys; sys.path.insert(0, {package!r}); import adapter; sys.stdin.read()"]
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
        if mode not in ("baseline", "imports"):
            for method in (["hello"] if mode == "protocol" else ["hello", "inspect", "start"]):
                process.stdin.write(json.dumps({"version": 1, "id": method, "method": method, "params": {}})+"\n"); process.stdin.flush()
                reply = responses.get(timeout=3)
                assert reply["id"] == method and "result" in reply, reply
                if method == "inspect": assert reply["result"]["status"] == "ready", reply
        startup = time.monotonic()-started
        time.sleep(warmup)
        samples = []
        for index in range(sample_count):
            usage = Usage()
            if lib.proc_pid_rusage(process.pid, 2, ctypes.byref(usage)): raise OSError("process usage unavailable")
            samples.append({"t": time.monotonic(), "cpu_ticks": usage.user+usage.system,
                            "rss_bytes": usage.resident, "physical_bytes": usage.physical})
            if index < sample_count - 1: time.sleep(1)
        seconds = samples[-1]["t"]-samples[0]["t"]
        result = {"mode": mode, "runtime": runtime, "pid": process.pid, "startup_seconds": startup,
                  "mach_timebase": {"numer": timebase.numer, "denom": timebase.denom}, "warmup_seconds": warmup, "interval_seconds": 1, "samples": samples,
                  "cpu_percent_one_core": (samples[-1]["cpu_ticks"]-samples[0]["cpu_ticks"])*seconds_per_tick/seconds*100,
                  "rss_mib_mean": sum(s["rss_bytes"] for s in samples)/len(samples)/1048576,
                  "rss_mib_max": max(s["rss_bytes"] for s in samples)/1048576,
                  "physical_mib_max": max(s["physical_bytes"] for s in samples)/1048576}
        process.stdin.close(); assert process.wait(timeout=3) == 0
        result["exit_code"] = process.returncode
        print(json.dumps(result, indent=2))
    finally:
        if process.poll() is None: process.kill(); process.wait()
        reader.join(timeout=2); process.stdout.close(); process.stderr.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["baseline", "imports", "protocol", "desktop"], nargs="?", default="desktop")
    parser.add_argument("--runtime", default=sys.executable, help="Use the SAME interpreter for every comparison stage")
    parser.add_argument("--warmup", type=float, default=3)
    parser.add_argument("--samples", type=int, default=21)
    args = parser.parse_args()
    if args.samples < 2 or args.warmup < 0: parser.error("samples >= 2 and warmup >= 0 required")
    measure(args.mode, args.runtime, args.warmup, args.samples)
