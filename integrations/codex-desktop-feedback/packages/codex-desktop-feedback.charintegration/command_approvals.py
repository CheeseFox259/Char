"""Local, single-command approvals with a correlated Desktop dispatch receipt.

The follower RPC's ok alone also succeeds for missing requests. A receipt must
therefore match an owner-bound live probe in the same renderer/log file,
then appear after our submission watermark and before the owner's log fence.
Missing-request no-op evidence vetoes success, including an external same-choice
answer racing our submission. No background log polling is used.
"""
import datetime
import json
import os
from pathlib import Path
import re
import stat
import time

METHOD = "item/commandExecution/requestApproval"
SUBMIT_METHOD = "thread-follower-command-approval-decision"
TAIL_LIMIT = 2 * 1024 * 1024
APPEND_LIMIT = 256 * 1024
CHOICES = {"accept": ("允许本次", "仅执行上列命令，不保存授权规则"),
           "decline": ("拒绝", "不执行此次命令，Agent 可调整方案"),
           "cancel": ("取消", "不执行此次命令，取消当前任务")}


def form(native):
    p = native["params"]
    known = {"threadId", "turnId", "itemId", "kind", "environmentId", "cwd", "startedAtMs", "reason", "command",
             "commandActions", "availableDecisions", "proposedExecpolicyAmendment", "approvalId", "additionalPermissions", "networkApprovalContext"}
    if set(p) - known: return None
    if p.get("environmentId") not in (None, "local") or p.get("kind", "command") != "command": return None
    if any(p.get(key) for key in ("approvalId", "additionalPermissions", "networkApprovalContext")): return None
    if not isinstance(p.get("command"), str) or not p["command"] or not isinstance(p.get("cwd"), str) or not p["cwd"].startswith("/"): return None
    if p.get("reason") is not None and not isinstance(p["reason"], str): return None
    if type(native.get("id")) is not int or type(p.get("startedAtMs")) is not int: return None
    decisions = p.get("availableDecisions")
    if not isinstance(decisions, list) or not decisions: return None
    choices = [d for d in decisions if isinstance(d, str) and d in CHOICES]
    if "accept" not in choices or not any(d in choices for d in ("decline", "cancel")): return None
    if len(choices) != len(set(choices)): return None
    prompt = "\n\n".join(v for v in [p.get("reason") or "", "命令：\n"+p["command"], "工作目录："+p["cwd"],
        "仅审批本次命令；其他授权范围请进入 Agent。"] if v)
    # Full command/context must fit the one-page bubble; never truncate it.
    if len(prompt) > 1400 or len(prompt.splitlines()) > 14: return None
    return {"kind": "approval", "title": "Codex 命令审批", "detail": "", "questions": [{
        "id": "decision", "prompt": prompt, "multiple": False, "required": True, "allowsText": False, "defaults": [],
        "options": [{"id": d, "title": CHOICES[d][0], "detail": CHOICES[d][1]} for d in choices]}]}


def decision(record, answers):
    answer = answers["decision"]
    choice = answer["selected"][0]
    if answer.get("text") or choice not in CHOICES or choice not in record["native"]["params"]["availableDecisions"]:
        raise ValueError("Unsupported command decision")
    return choice


def fields(line):
    return dict(re.findall(r'(\w+)=([^\s]+)', line))


def opened(path):
    fd = os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    stream = os.fdopen(fd, "rb")
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
        stream.close(); raise ValueError("Untrusted Desktop log")
    return stream, info


def prepare(native, configuration, deadline, marker):
    """Bind this live owner's unique nonexistent-request probe to its logger.

    A nonce sent only to the verified owner removes any dependence on Desktop
    notification preferences or the active conversation's foreground status.
    """
    if native.get("method") not in {METHOD, "item/fileChange/requestApproval"} or type(native.get("id")) is not int: return None
    root = Path(configuration.get("desktopLogRoot", str(Path.home()/"Library/Logs/com.openai.codex")))
    p = native["params"]; instant = datetime.datetime.fromtimestamp(p["startedAtMs"]/1000, datetime.timezone.utc)
    days = {instant.strftime("%Y/%m/%d"), datetime.datetime.now().strftime("%Y/%m/%d"),
            datetime.datetime.now(datetime.timezone.utc).strftime("%Y/%m/%d")}
    candidates = []
    try:
        for day in days:
            for path in (root/day).glob("codex-desktop-*-t0-*.log"):
                if time.monotonic() >= deadline: return None
                try: candidates.append((path.stat().st_mtime, path))
                except OSError: continue
                if len(candidates) > 128: return None
    except OSError: return None
    candidates = [path for _, path in sorted(candidates, reverse=True)[:8]]
    anchors = []
    for path in candidates:
        if time.monotonic() >= deadline: return None
        try:
            stream, info = opened(path)
            with stream:
                start = max(0, info.st_size-TAIL_LIMIT); stream.seek(start)
                data = stream.read(TAIL_LIMIT)
            if start: data = data.partition(b"\n")[2]
            found = []
            for line in data.decode("utf-8", "replace").splitlines():
                if time.monotonic() >= deadline: return None
                if len(line) > 8192: continue
                if "[electron-message-handler]" not in line: continue
                f = fields(line)
                if "Request not found" in line and f.get("requestId") == marker:
                    renderer = (f.get("rendererWebContentsId"), f.get("rendererWindowId"))
                    if not all(v and v.isdigit() for v in renderer): return None
                    found.append(renderer)
            if found:
                if len(found) != 1: return None
                anchors.append({"path": path, "inode": (info.st_dev, info.st_ino), "offset": info.st_size, "renderer": found[0]})
        except (OSError, ValueError): continue
    return anchors[0] if len(anchors) == 1 else None


def received(watermark, native, expected, deadline):
    if time.monotonic() >= deadline: return False
    try:
        stream, info = opened(watermark["path"])
        with stream:
            if (info.st_dev, info.st_ino) != watermark["inode"] or not watermark["offset"] <= info.st_size <= watermark["offset"]+APPEND_LIMIT: return False
            stream.seek(watermark["offset"]); data = stream.read(APPEND_LIMIT)
        decisions = []; fenced = False
        for raw in data.splitlines(keepends=True):
            if time.monotonic() >= deadline: return False
            if len(raw) > 8192: continue
            if not raw.endswith(b"\n"): continue
            line = raw.decode("utf-8", "replace"); f = fields(line)
            if "[electron-message-handler]" not in line: continue
            renderer = (f.get("rendererWebContentsId"), f.get("rendererWindowId"))
            if "Request not found" in line:
                if f.get("requestId") == str(native["id"]): return False
                if f.get("requestId") == watermark.get("fence"):
                    if renderer != watermark["renderer"] or fenced: return False
                    fenced = True
                continue
            if renderer == watermark["renderer"] and ("Unexpected approval request method" in line or
                    "Conversation state not found" in line and f.get("conversationId") == native["params"]["threadId"]): return False
            if "Sending server response" not in line or f.get("id") != str(native["id"]) or f.get("method") != native["method"]: continue
            if fenced: return False
            if (f.get("rendererWebContentsId"), f.get("rendererWindowId")) != watermark["renderer"]: return False
            result, _ = json.JSONDecoder().raw_decode(line.split(" response=", 1)[1])
            decisions.append(result)
        return fenced and decisions == [{"decision": expected}]
    except (OSError, ValueError, IndexError): return False
