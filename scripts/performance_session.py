"""Read-only desktop conditions for local macOS performance tools; no user identity is retained."""
import ctypes
import plistlib
import time

_cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
_cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
_cg.CGSessionCopyCurrentDictionary.restype = ctypes.c_void_p
_cf.CFPropertyListCreateData.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_long, ctypes.c_ulong, ctypes.c_void_p]
_cf.CFPropertyListCreateData.restype = ctypes.c_void_p
_cf.CFDataGetLength.argtypes = [ctypes.c_void_p]
_cf.CFDataGetLength.restype = ctypes.c_long
_cf.CFDataGetBytePtr.argtypes = [ctypes.c_void_p]
_cf.CFDataGetBytePtr.restype = ctypes.c_void_p
_cf.CFRelease.argtypes = [ctypes.c_void_p]
_cf.CFRelease.restype = None


def session_state():
    session = _cg.CGSessionCopyCurrentDictionary()
    data = None
    try:
        if not session: raise OSError("Desktop session unavailable")
        data = _cf.CFPropertyListCreateData(None, session, 200, 0, None)
        if not data: raise OSError("Desktop session unreadable")
        raw = plistlib.loads(ctypes.string_at(_cf.CFDataGetBytePtr(data), _cf.CFDataGetLength(data)))
        console, logged_in = raw.get("kCGSSessionOnConsoleKey"), raw.get("kCGSessionLoginDoneKey")
        # The lock flag is an observed, undocumented dictionary key. Preserve
        # its presence; this guard supplements a native UI preflight and cannot
        # establish visibility/occlusion or guarantee future macOS key behavior.
        locked = raw.get("CGSSessionScreenIsLocked", False)
        if any(type(value) is not bool for value in (console, logged_in, locked)):
            raise OSError("Desktop session status unavailable")
        return {"monotonic_seconds": time.monotonic(), "on_console": console, "login_done": logged_in,
                "locked": locked, "lock_flag_present": "CGSSessionScreenIsLocked" in raw}
    finally:
        if data: _cf.CFRelease(data)
        if session: _cf.CFRelease(session)


def require_visible_session(state):
    if not state["on_console"] or not state["login_done"] or state["locked"]:
        raise RuntimeError("Performance run stopped: unlock the Mac and verify the native app is visible before repeating")
