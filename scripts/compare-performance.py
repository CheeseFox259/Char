#!/usr/bin/env python3
"""Sequential isolated A/A or alternating A/B replay. Never installs or changes user settings."""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import platform
import signal
import subprocess
import plistlib
import time
from performance_session import require_visible_session, session_state


class WorkloadChildren:
    """Remember observed descendants, including helpers with their own process group."""
    class Usage(ctypes.Structure):
        # rusage_info_v0, sys/resource.h. Birth time guards against PID reuse.
        _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
            "user", "system", "idle", "interrupt", "pageins", "wired", "resident", "physical", "start", "exit")]

    def __init__(self, pid):
        self.root = pid
        self.known = {}
        self.lib = ctypes.CDLL("/usr/lib/libproc.dylib")
        self.lib.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
        self.lib.proc_listchildpids.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_int]
        self.root_birth = self.birth(pid)
        self.capture()

    def birth(self, pid):
        value = self.Usage()
        return value.start if self.lib.proc_pid_rusage(pid, 0, ctypes.byref(value)) == 0 else None

    def capture(self):
        pending, visited = [self.root, *self.known], set()
        while pending:
            parent = pending.pop()
            if parent in visited: continue
            visited.add(parent)
            expected = self.root_birth if parent == self.root else self.known[parent]
            if expected is None or self.birth(parent) != expected: continue
            capacity = 32
            while True:
                children = (ctypes.c_int * capacity)()
                size = self.lib.proc_listchildpids(parent, children, ctypes.sizeof(children))
                if size < capacity: break
                capacity *= 2
            for pid in children[:max(0, size)]:
                birth = self.birth(pid)
                if birth is not None:
                    self.known[pid] = birth
                    pending.append(pid)

    def signal(self, sig):
        for pid, birth in self.known.items():
            if self.birth(pid) == birth:
                try: os.kill(pid, sig)
                except ProcessLookupError: pass

    def wait(self, seconds=5):
        deadline = time.monotonic() + seconds
        while any(self.birth(pid) == birth for pid, birth in self.known.items()):
            if time.monotonic() >= deadline:
                raise TimeoutError("Observed workload helper did not exit; refusing next replay")
            time.sleep(0.05)


def stop_workload(process, children=None):
    """Clean up this replay's private group and birth-checked observed descendants."""
    if children: children.capture()
    def send(sig):
        try: os.killpg(process.pid, sig)
        except ProcessLookupError: pass
    try:
        # Signal the private group only while its unreaped leader is still ours.
        # A vanished group need not permit killpg(..., 0) on macOS, and its
        # numeric ID must not be trusted after the leader has been reaped.
        if process.poll() is None: send(signal.SIGTERM)
        if children: children.signal(signal.SIGTERM)
        try: process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            send(signal.SIGKILL)
            process.wait()
    finally:
        if children:
            children.signal(signal.SIGKILL)
            children.wait()


def record_failure(destination, error, stage):
    path = destination / "condition-failure.json"
    previous = json.loads(path.read_text()) if path.exists() else {}
    failures = previous.get("failures", [])
    if previous.get("error") and not failures:
        failures.append({"stage": "previous", "error": previous["error"]})
    failures.append({"stage": stage, "error": str(error), "type": type(error).__name__})
    path.write_text(json.dumps({"error": str(error), "failures": failures}, indent=2))


def check_stopped_bundle(app, destination, stage):
    try: require_stopped_bundle(app)
    except Exception as error:
        record_failure(destination, error, stage)
        raise


def identity(app):
    binary = app / "Contents/MacOS/Char"
    return {"app": str(app), "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "info": plistlib.loads((app / "Contents/Info.plist").read_bytes()),
            "uuid": subprocess.check_output(["dwarfdump", "--uuid", str(binary)], text=True).strip()}


def require_stopped_bundle(app):
    """Reject overlap, including bundle helpers missed between descendant samples."""
    prefix = str(app / "Contents/MacOS") + "/"
    rows = subprocess.check_output(["ps", "-A", "-o", "pid=,comm="], text=True).splitlines()
    remaining = []
    for row in rows:
        columns = row.strip().split(None, 1)
        if len(columns) == 2 and columns[1].startswith(prefix): remaining.append(int(columns[0]))
    if remaining:
        raise RuntimeError(f"Bundle still running ({remaining}); refusing replay overlap: {app}")


def system_sample():
    """Ambient compositor cost; includes every desktop app, not just Char."""
    result = {"time": time.monotonic(), "load_average": os.getloadavg()}
    rows = subprocess.check_output(["ps", "-A", "-o", "pid=,comm="], text=True).splitlines()
    for row in rows:
        columns = row.strip().split(None, 1)
        if len(columns) == 2 and Path(columns[1]).name == "WindowServer":
            values = subprocess.check_output(["ps", "-p", columns[0], "-o", "time=,rss="], text=True).split()
            if len(values) == 2:
                seconds = 0.0
                for part in values[0].split(":"): seconds = seconds * 60 + float(part)
                result["window_server"] = {"pid": int(columns[0]), "cpu_seconds": seconds, "rss_kib": int(values[1])}
            break
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--pairs", type=int, default=5)
    parser.add_argument("--start-pair", type=int, default=1, help="First pair number in a separately archived continuation")
    parser.add_argument("--warmup", type=float, default=30)
    parser.add_argument("--samples", type=int, default=60)
    parser.add_argument("--phases", default="idle,settings,actions,gaze")
    parser.add_argument("--legacy", action="store_true", help="Use the old raster adapter in both builds")
    parser.add_argument("--before-legacy", action="store_true", help="Use the old raster adapter only for the before label (same-binary renderer comparison)")
    args = parser.parse_args()
    if args.pairs < 1 or args.start_pair < 1 or args.samples < 2 or args.warmup < 0:
        parser.error("pairs >= 1, start-pair >= 1, samples >= 2, warmup >= 0 required")
    if any(phase not in {"idle", "settings", "actions", "gaze", "badge"} for phase in args.phases.split(",")):
        parser.error("phases must contain only idle, settings, actions, gaze or badge")
    root = Path(__file__).resolve().parents[1]
    output = args.output.resolve(); output.mkdir(parents=True)
    try:
        initial_session = session_state()
        (output / "session-preflight.json").write_text(json.dumps(initial_session, indent=2))
        require_visible_session(initial_session)
    except Exception as error:
        (output / "condition-failure.json").write_text(json.dumps({"error": str(error)}, indent=2))
        raise
    apps = {"before": args.before.resolve(), "after": args.after.resolve()}
    manifest = {"platform": platform.platform(), "builds": {k: identity(v) for k, v in apps.items()},
                "warmup": args.warmup, "samples": args.samples, "interval_seconds": 1, "phases": args.phases,
                "pairs": args.pairs, "start_pair": args.start_pair, "legacy_renderer": args.legacy, "before_legacy_renderer": args.before_legacy,
                "asset_manifest_sha256": hashlib.sha256((root / "examples/appearance/feibi/packages/feibi.charpet/manifest.json").read_bytes()).hexdigest(),
                "source_head": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()}
    assets = root / "examples/appearance/feibi/packages/feibi.charpet"
    manifest["asset_files_sha256"] = {str(path.relative_to(assets)): hashlib.sha256(path.read_bytes()).hexdigest()
                                      for path in sorted(assets.rglob("*")) if path.is_file()}
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2))
    for pair in range(args.start_pair - 1, args.start_pair - 1 + args.pairs):
        # Counterbalance order; all builds/tests must finish before this command.
        for label in (["before", "after"] if pair % 2 == 0 else ["after", "before"]):
            destination = output / f"{pair+1:02d}-{label}"
            destination.mkdir()
            check_stopped_bundle(apps[label], destination, "before_workload")
            env = dict(os.environ, CHAR_APPEARANCE_CHECK_PACKAGE=str(root / "examples/appearance/feibi/packages/feibi.charpet"),
                       CHAR_APPEARANCE_CHECK_OUTPUT=str(destination), CHAR_APPEARANCE_CHECK_SIZE="88",
                       CHAR_APPEARANCE_CHECK_PLACEMENT="right", CHAR_PERFORMANCE_WORK="1",
                       CHAR_PERF_WARMUP=str(args.warmup), CHAR_PERF_SAMPLES=str(args.samples),
                       CHAR_PERF_INTERVAL="1", CHAR_PERF_PHASES=args.phases)
            env.pop("CHAR_LEGACY_PET_RENDERER", None)
            if args.legacy or label == "before" and args.before_legacy: env["CHAR_LEGACY_PET_RENDERER"] = "1"
            system_before = system_sample()
            with (destination / "run.log").open("w") as log:
                process = subprocess.Popen([str(apps[label] / "Contents/MacOS/Char"), "--smoke", "--memory-check"],
                                           env=env, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
                children = None
                deadline = time.monotonic() + (args.warmup + args.samples + 10) * len(args.phases.split(",")) + 120
                try:
                    children = WorkloadChildren(process.pid)
                    with (destination / "session.jsonl").open("w") as conditions:
                        while process.poll() is None:
                            children.capture()
                            state = session_state()
                            conditions.write(json.dumps(state) + "\n"); conditions.flush()
                            require_visible_session(state)
                            if time.monotonic() >= deadline: raise TimeoutError("Performance workload timed out")
                            time.sleep(1)
                        state = session_state()
                        conditions.write(json.dumps(state) + "\n"); conditions.flush()
                        require_visible_session(state)
                    if process.wait() != 0: raise subprocess.CalledProcessError(process.returncode, process.args)
                except Exception as error:
                    record_failure(destination, error, "measurement")
                    raise
                finally:
                    try: stop_workload(process, children)
                    except Exception as error:
                        record_failure(destination, error, "cleanup")
                        raise
            check_stopped_bundle(apps[label], destination, "after_workload")
            system_after = system_sample()
            system = {"before": system_before, "after": system_after,
                      "scope": "Ambient desktop, all apps; cannot attribute WindowServer or GPU cost to Char"}
            a, b = system_before.get("window_server"), system_after.get("window_server")
            if a and b and a["pid"] == b["pid"]:
                system["window_server_cpu_percent_one_core"] = (b["cpu_seconds"] - a["cpu_seconds"]) / (system_after["time"] - system_before["time"]) * 100
            (destination / "system.json").write_text(json.dumps(system, indent=2))
            report = json.loads((destination / "memory-check.json").read_text())
            print(pair + 1, label, {p["phase"]: round(p["cpu_percent"], 3) for p in report["phases"]}, flush=True)


if __name__ == "__main__":
    main()
