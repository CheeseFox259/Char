#!/usr/bin/env python3
"""Read-only macOS Char resource sampling, with samples retained outside Char's heap."""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import time
from performance_session import require_visible_session, session_state


class Usage(ctypes.Structure):
    # rusage_info_v4, from the macOS SDK sys/resource.h.
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        "user", "system", "idle_wakeups", "interrupt_wakeups", "pageins", "wired", "resident", "physical",
        "start", "exit", "child_user", "child_system", "child_idle", "child_interrupt", "child_pageins",
        "child_elapsed", "disk_read", "disk_write", "qos_default", "qos_maintenance", "qos_background",
        "qos_utility", "qos_legacy", "qos_user_initiated", "qos_user_interactive", "billed_system",
        "serviced_system", "logical_writes", "lifetime_peak", "instructions", "cycles", "billed_energy",
        "serviced_energy", "interval_peak", "runnable")]


class TaskInfo(ctypes.Structure):
    _fields_ = [(name, ctypes.c_uint64) for name in (
        "virtual", "resident", "user", "system", "threads_user", "threads_system")] + [
        (name, ctypes.c_int32) for name in ("policy", "faults", "pageins", "cow_faults", "messages_sent",
        "messages_received", "syscalls_mach", "syscalls_unix", "switches", "threads", "running", "priority")]


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pid", type=int)
    parser.add_argument("output", type=Path)
    parser.add_argument("--seconds", type=float, default=1800)
    parser.add_argument("--interval", type=float, default=5)
    args = parser.parse_args()
    if args.pid <= 0 or args.seconds <= 0 or args.interval <= 0:
        parser.error("pid, seconds and interval must be positive")
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    lib.proc_pidpath.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
    path = ctypes.create_string_buffer(4096)
    if lib.proc_pidpath(args.pid, path, len(path)) <= 0:
        raise OSError("Process executable path unavailable")
    command = os.fsdecode(path.value)
    binary = Path(command)
    if binary.name != "Char" or ".app/Contents/MacOS/" not in command:
        parser.error("Choose the running Char app PID")
    lib.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
    lib.proc_pidinfo.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_int]
    base = Timebase()
    if ctypes.CDLL(None).mach_timebase_info(ctypes.byref(base)) or not base.denom:
        raise OSError("Mach timebase unavailable")
    seconds_per_tick = base.numer / base.denom / 1e9
    epoch = time.monotonic()
    identity = None
    with args.output.open("x") as output:
        def emit(value):
            output.write(json.dumps(value) + "\n"); output.flush()
        emit({"type": "conditions", "pid": args.pid, "binary": command,
              "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(), "seconds": args.seconds,
              "interval": args.interval, "mach_timebase": {"numer": base.numer, "denom": base.denom},
              "scope": "One existing process; no workload injection, cache or user setting changes"})
        while True:
            try:
                state = session_state()
                emit({"type": "desktop_session", **state})
                require_visible_session(state)
            except Exception as error:
                emit({"type": "condition_failure", "error": str(error)})
                raise
            usage, task = Usage(), TaskInfo()
            if lib.proc_pid_rusage(args.pid, 4, ctypes.byref(usage)):
                raise OSError("Process resource sample unavailable")
            if identity is None: identity = usage.start
            if usage.start != identity: raise RuntimeError("PID was reused")
            if lib.proc_pidinfo(args.pid, 4, 0, ctypes.byref(task), ctypes.sizeof(task)) != ctypes.sizeof(task):
                raise OSError("Process task sample unavailable")
            capacity = 4096
            while True:
                fds = ctypes.create_string_buffer(capacity)
                size = lib.proc_pidinfo(args.pid, 1, 0, fds, capacity)
                if size <= 0: raise OSError("Process descriptor sample unavailable")
                if size < capacity: break
                capacity *= 2
            elapsed = time.monotonic() - epoch
            emit({"type": "sample", "elapsed_seconds": elapsed, "cpu_seconds": (usage.user + usage.system) * seconds_per_tick,
                  "rss_bytes": usage.resident, "physical_bytes": usage.physical, "lifetime_peak_bytes": usage.lifetime_peak,
                  "idle_wakeups": usage.idle_wakeups, "fds": size // 8, "threads": task.threads})
            if elapsed >= args.seconds: break
            time.sleep(min(args.interval, args.seconds - elapsed))


if __name__ == "__main__":
    main()
