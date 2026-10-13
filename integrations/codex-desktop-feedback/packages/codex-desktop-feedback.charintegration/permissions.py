"""Request-scoped Desktop permission grants, with native decision receipts.

File approvals remain native-only. Unknown permission fields also stay native.
"""
import json

METHOD = "item/permissions/requestApproval"
SUBMIT_METHOD = "thread-follower-permissions-request-approval-response"


def verification_threads(configuration):
    # Keep production approvals native until actual receive acceptance exists.
    # The harness must restrict discovery to its own synthetic conversations.
    if configuration.get("permissionVerification") != "true": return set()
    return {value.strip() for value in configuration.get("conversationIDs", "").split(",") if value.strip()}


def supported(params):
    profile = params.get("permissions")
    if params.get("environmentId") or not isinstance(params.get("cwd"), str) or not params["cwd"].startswith("/"):
        return False
    if params.get("reason") is not None and not isinstance(params["reason"], str): return False
    if not isinstance(profile, dict) or not profile or set(profile) - {"network", "fileSystem"}:
        return False
    network = profile.get("network")
    if network is not None and (not isinstance(network, dict) or set(network) != {"enabled"} or network["enabled"] is not True):
        return False
    files = profile.get("fileSystem")
    if files is not None:
        if not isinstance(files, dict) or set(files) - {"read", "write", "entries", "globScanMaxDepth"}: return False
        for key in ("read", "write"):
            paths = files.get(key)
            if paths is not None and (not isinstance(paths, list) or any(not isinstance(p, str) or not p.startswith("/") for p in paths)):
                return False
        depth = files.get("globScanMaxDepth")
        if depth is not None and (type(depth) is not int or depth < 1): return False
        entries = files.get("entries")
        if entries is not None:
            if not isinstance(entries, list): return False
            for entry in entries:
                if not isinstance(entry, dict) or set(entry) != {"access", "path"} or entry["access"] not in {"read", "write", "deny"}: return False
                path = entry["path"]
                # Special roots are resolved by Desktop's feature-dependent UI;
                # Char must not guess what paths those aliases currently grant.
                if not isinstance(path, dict): return False
                key = {"path": "path", "glob_pattern": "pattern"}.get(path.get("type"))
                if not key or set(path) != {"type", key} or not isinstance(path[key], str) or not path[key].startswith("/"): return False
    return bool(network or files and any(files.get(k) for k in ("read", "write", "entries")))


def describe(profile):
    lines = []
    if profile.get("network"): lines.append("网络：允许访问网络（未限定主机）")
    files = profile.get("fileSystem") or {}
    for key, label in [("read", "读取"), ("write", "写入")]:
        lines.extend(label+"："+json.dumps(path, ensure_ascii=False) for path in files.get(key) or [])
    for entry in files.get("entries") or []:
        path = entry["path"]; glob = path["type"] == "glob_pattern"
        lines.append({"read": "读取", "write": "写入", "deny": "禁止访问"}[entry["access"]]+
                     ("（通配符）" if glob else "")+"："+json.dumps(path["pattern" if glob else "path"], ensure_ascii=False))
    if files.get("globScanMaxDepth") is not None: lines.append("通配符扫描最大深度："+str(files["globScanMaxDepth"]))
    return "\n".join(lines)


def form(native):
    params = native["params"]
    if not supported(params): return None
    prompt = "\n\n".join(part for part in [params.get("reason") or "", "工作目录："+params["cwd"],
        describe(params["permissions"])] if part)
    review = "；后续命令仍逐条复核" if params["permissions"].get("network") else ""
    return {"kind": "approval", "title": "Codex 权限申请", "detail": "", "questions": [{
        "id": "decision", "prompt": prompt, "multiple": False, "required": True, "allowsText": False, "defaults": [],
        "options": [{"id": "turn", "title": "允许（仅本轮）", "detail": "授予上列原始权限，仅当前轮次有效"+review},
                    {"id": "deny", "title": "拒绝", "detail": "不授予额外权限，Agent 可继续处理"}]}]}


def response(record, supplied):
    answer = supplied["decision"]
    if answer.get("text"): raise ValueError("Approval cannot include text")
    choice = answer["selected"][0]
    if choice == "deny": return {"permissions": {}, "scope": "turn"}
    if choice != "turn": raise ValueError("Unsupported approval scope")
    result = {"permissions": record["native"]["params"]["permissions"], "scope": choice}
    # The native permission UI can require strict review for network grants.
    # Preserve that protection even when its feature flags cannot be inspected.
    if result["permissions"].get("network"): result["strictAutoReview"] = True
    return result


def receipt_matches(state, native, expected=None):
    def visit(value):
        if isinstance(value, dict):
            if value.get("type") == "permissionRequest" and value.get("requestId") == native["id"] and value.get("turnId") == native["params"]["turnId"]:
                return value.get("completed") is True and (expected is None or value.get("response") == expected)
            return any(visit(child) for child in value.values())
        return isinstance(value, list) and any(visit(child) for child in value)
    return visit(state.get("turns", {})) or visit(state.get("turnHistory", {}))
