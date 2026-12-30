#!/usr/bin/env python3
"""Char Kimi Code (Desktop & CLI) capability adapter: wire/hook monitoring + KAP 1.0.0 Magic Bubble."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent
if not (ROOT / 'char_adapter_runtime.py').is_file():
    sys.path.insert(0, str(ROOT.parent / 'native'))

from char_adapter_runtime import ProtocolOutput, serve

WORK_END = os.environ.get('CHAR_WORK_END', 'kimiDesktop')
CONFIG = json.loads(os.environ.get('CHAR_PLUGIN_CONFIG', '{}'))
HOME = Path(os.environ.get('HOME', str(Path.home())))
KIMI_HOME = Path(CONFIG.get('kimiHome') or os.environ.get('KIMI_CODE_HOME') or str(HOME / '.kimi-code')).expanduser().resolve()
SETTINGS_FILE = Path(CONFIG.get('settingsFile') or str(KIMI_HOME / 'config.toml')).expanduser()
SUPPORT = Path(os.environ.get('CHAR_SUPPORT_DIRECTORY', str(HOME / 'Library/Application Support/Char'))).resolve()
EVENTS_FILE = Path(os.environ.get('CHAR_HOOK_EVENTS', str(SUPPORT / 'harness-hooks.jsonl'))).resolve()
HOOK_BINARY = os.environ.get('CHAR_HOOK_BINARY', '/Applications/Char.app/Contents/MacOS/char-hook')
NATIVE_ROOT = Path(os.environ.get('CHAR_NATIVE_ROOT', str(ROOT.parent))).resolve()
INSTALLER = (ROOT / 'install.py') if (ROOT / 'install.py').is_file() else (NATIVE_ROOT / 'kimi/install.py')
LIMIT = 256 * 1024

output = ProtocolOutput()
STOPPING = threading.Event()
LOCK = threading.RLock()
MAINTENANCE = threading.Lock()
ACTIVE = False
GENERATION = 0

SESSIONS = {}
RECORDS = {}
RECEIPTS = {}


def now_iso():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')


def canonical_json(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':'))


def private_regular_file(path, max_size=65536):
    try:
        info = path.lstat()
        return (
            stat.S_ISREG(info.st_mode)
            and info.st_uid == os.getuid()
            and not (info.st_mode & 0o077)
            and info.st_size <= max_size
        )
    except OSError:
        return False


def owned_discovery_file(path, max_size=16384):
    """Validate non-secret KAP discovery JSON (real Kimi writes 0o644 under 0o700 ~/.kimi-code)."""
    try:
        info = path.lstat()
        return (
            stat.S_ISREG(info.st_mode)
            and info.st_uid == os.getuid()
            and not (info.st_mode & 0o022)
            and info.st_size <= max_size
        )
    except OSError:
        return False


_SESSION_NON_WORKSPACE_DIRS = frozenset({'agents', 'logs', 'media', 'notify', 'presence'})


def discover_wire_files(kimi_home=None):
    """Discover main agent wire.jsonl across Kimi 2-level sessions/<wd>/<sid>/ and 1-level sessions/<sid>/."""
    sessions_dir = (kimi_home or KIMI_HOME) / 'sessions'
    if not sessions_dir.is_dir():
        return []
    found = []

    def walk_dir(directory, depth):
        try:
            with os.scandir(directory) as entries:
                items = sorted(entries, key=lambda e: e.name)
        except OSError:
            return
        for entry in items:
            if entry.name.startswith('.') or entry.name in _SESSION_NON_WORKSPACE_DIRS:
                continue
            try:
                if not entry.is_dir(follow_symlinks=False):
                    continue
            except OSError:
                continue
            entry_path = Path(entry.path)
            wire = entry_path / 'agents/main/wire.jsonl'
            try:
                winfo = wire.lstat()
                if stat.S_ISREG(winfo.st_mode) and winfo.st_uid == os.getuid():
                    found.append((entry.name, wire))
                    continue
            except OSError:
                pass
            if depth < 3:
                walk_dir(entry_path, depth + 1)

    walk_dir(sessions_dir, 0)
    return found


def pid_alive(pid):
    if not isinstance(pid, int) or pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def normalize_loopback_host(host):
    if host in ('127.0.0.1', '0.0.0.0', 'localhost'):
        return '127.0.0.1'
    if host in ('::1', '::', '[::1]'):
        return '[::1]'
    return None


def discover_kap_servers():
    """Discover local running Kimi Agent Protocol (KAP 1.0.0) servers owned by the current user."""
    token_path = KIMI_HOME / 'server.token'
    instances_dir = KIMI_HOME / 'server/instances'
    if not private_regular_file(token_path, 4096) or not instances_dir.is_dir():
        return None, []
    try:
        token = token_path.read_text(encoding='utf-8').strip()
    except OSError:
        return None, []
    if not token:
        return None, []
    candidates = []
    for item in instances_dir.glob('*.json'):
        if not owned_discovery_file(item, 16384):
            continue
        try:
            meta = json.loads(item.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        if not isinstance(meta, dict):
            continue
        pid = meta.get('pid')
        port = meta.get('port')
        host = normalize_loopback_host(str(meta.get('host') or '127.0.0.1'))
        if not host or not isinstance(port, int) or not (1 <= port <= 65535) or not pid_alive(pid):
            continue
        product = str(meta.get('product') or '')
        started_at = meta.get('started_at') if isinstance(meta.get('started_at'), (int, float)) else 0
        prefer_desktop = 0 if (WORK_END == 'kimiDesktop' and product == 'kimi-code-desktop') else 1
        candidates.append((prefer_desktop, -started_at, f'http://{host}:{port}'))
    candidates.sort()
    seen = []
    for _, _, origin in candidates:
        if origin not in seen:
            seen.append(origin)
    return token, seen


def kap_request(origin, token, method, path, body=None, timeout=0.8):
    url = f'{origin}/api/v1{path}'
    headers = {'Authorization': f'Bearer {token}', 'Accept': 'application/json'}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False).encode('utf-8')
        headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read(LIMIT + 1)
            if len(raw) > LIMIT:
                raise ValueError('KAP response exceeds limit')
            return resp.status, json.loads(raw.decode('utf-8'))
    except urllib.error.HTTPError as err:
        try:
            raw = err.read(65536)
            parsed = json.loads(raw.decode('utf-8')) if raw else None
        except (OSError, ValueError):
            parsed = None
        return err.code, parsed


def format_tool_display(display, approval_detail):
    parts = []
    if isinstance(display, dict):
        summary = display.get('summary') or display.get('command') or display.get('path')
        if isinstance(summary, str) and summary.strip():
            parts.append(summary.strip())
        detail = display.get('detail')
        if isinstance(detail, str) and detail.strip() and detail.strip() not in parts:
            parts.append(detail.strip())
        elif isinstance(detail, (dict, list)):
            parts.append(json.dumps(detail, ensure_ascii=False, indent=2))
    elif isinstance(display, str) and display.strip():
        parts.append(display.strip())
    if isinstance(approval_detail, dict):
        reason = approval_detail.get('reason')
        risk = approval_detail.get('risk')
        note = ' · '.join(str(x) for x in (risk, reason) if isinstance(x, str) and x.strip())
        if note:
            parts.append(note)
    return '\n'.join(parts)[:3500]


def build_kap_feedback(native_id, stopped_at, origin, item):
    interaction_id = item.get('interaction_id')
    kind = item.get('kind')
    agent_id = item.get('agent_id') or 'main'
    request = item.get('request')
    if (agent_id != 'main' or not isinstance(interaction_id, str) or not interaction_id
            or not isinstance(request, dict)):
        return None

    client_title = 'Kimi Code' if WORK_END == 'kimiDesktop' else 'Kimi CLI'
    revision = str(uuid.uuid4())

    if kind == 'approval':
        tool_name = str(request.get('tool_name') or '工具操作')
        action = str(request.get('action') or f'允许执行 {tool_name}？')
        detail = format_tool_display(request.get('tool_input_display'), request.get('approval_detail'))
        feedback = {
            'workEnd': WORK_END,
            'nativeID': native_id,
            'requestID': interaction_id,
            'revision': revision,
            'stoppedAt': stopped_at,
            'kind': 'approval',
            'title': f'{client_title} · {tool_name}',
            'detail': detail,
            'questions': [{
                'id': 'decision',
                'prompt': action,
                'options': [
                    {'id': 'allow', 'title': '允许本次执行', 'detail': '通过 KAP 1.0.0 提交 decision="approved"'},
                    {'id': 'deny', 'title': '拒绝', 'detail': '通过 KAP 1.0.0 提交 decision="rejected"'},
                ],
                'multiple': False,
                'required': True,
                'allowsText': False,
                'defaults': [],
            }],
        }
        return {
            'requestID': interaction_id,
            'nativeID': native_id,
            'revision': revision,
            'origin': origin,
            'kapKind': 'approval',
            'specs': [],
            'status': 'pending',
            'feedback': feedback,
        }

    if kind == 'question':
        raw_questions = request.get('questions')
        if not isinstance(raw_questions, list) or not (1 <= len(raw_questions) <= 16):
            return None
        if len(raw_questions) == 1 and not (raw_questions[0].get('options') or []) and raw_questions[0].get('allow_other', True):
            q0 = raw_questions[0]
            qid = str(q0.get('id') or 'q_0')
            qtext = str(q0.get('question') or '').strip()
            if not qtext:
                return None
            header = str(q0.get('header') or '').strip()
            prompt = f'[{header}] {qtext}' if header else qtext
            feedback = {
                'workEnd': WORK_END,
                'nativeID': native_id,
                'requestID': interaction_id,
                'revision': revision,
                'stoppedAt': stopped_at,
                'kind': 'shortReply',
                'title': f'{client_title} 提问',
                'detail': '',
                'questions': [{
                    'id': qid,
                    'prompt': prompt,
                    'options': [],
                    'multiple': False,
                    'required': True,
                    'allowsText': True,
                    'defaults': [],
                }],
            }
            return {
                'requestID': interaction_id,
                'nativeID': native_id,
                'revision': revision,
                'origin': origin,
                'kapKind': 'question',
                'specs': [{'id': qid, 'multiple': False, 'allowOther': True, 'optionIDs': set()}],
                'status': 'pending',
                'feedback': feedback,
            }

        questions = []
        specs = []
        for idx, q in enumerate(raw_questions):
            if not isinstance(q, dict):
                return None
            qid = str(q.get('id') or f'q_{idx}')
            qtext = str(q.get('question') or '').strip()
            if not qtext:
                return None
            header = str(q.get('header') or '').strip()
            prompt = f'[{header}] {qtext}' if header else qtext
            raw_opts = q.get('options') if isinstance(q.get('options'), list) else []
            allow_other = bool(q.get('allow_other', True))
            multiple = bool(q.get('multi_select', False))
            options = []
            opt_ids = set()
            for oidx, opt in enumerate(raw_opts):
                if not isinstance(opt, dict) or not isinstance(opt.get('label'), str) or not opt['label'].strip():
                    return None
                oid = str(opt.get('id') or f'opt_{idx}_{oidx}')
                options.append({
                    'id': oid,
                    'title': opt['label'].strip(),
                    'detail': str(opt.get('description') or ''),
                })
                opt_ids.add(oid)
            if not options and not allow_other:
                return None
            questions.append({
                'id': qid,
                'prompt': prompt,
                'options': options,
                'multiple': multiple,
                'required': True,
                'allowsText': allow_other,
                'defaults': [],
            })
            specs.append({'id': qid, 'multiple': multiple, 'allowOther': allow_other, 'optionIDs': opt_ids})

        feedback = {
            'workEnd': WORK_END,
            'nativeID': native_id,
            'requestID': interaction_id,
            'revision': revision,
            'stoppedAt': stopped_at,
            'kind': 'questionnaire',
            'title': f'{client_title} 提问',
            'detail': '',
            'questions': questions,
        }
        return {
            'requestID': interaction_id,
            'nativeID': native_id,
            'revision': revision,
            'origin': origin,
            'kapKind': 'question',
            'specs': specs,
            'status': 'pending',
            'feedback': feedback,
        }

    return None


def encode_kap_submission(record, answers):
    if record['kapKind'] == 'approval':
        dec = answers.get('decision')
        if not isinstance(dec, dict) or len(answers) != 1:
            raise ValueError('Invalid approval answer')
        selected = dec.get('selected') or []
        if dec.get('text') or not isinstance(selected, list) or len(selected) != 1:
            raise ValueError('Single approval choice required')
        if selected[0] == 'allow':
            return {'kind': 'approval', 'decision': 'approved'}
        if selected[0] == 'deny':
            return {'kind': 'approval', 'decision': 'rejected'}
        raise ValueError('Unknown approval option')

    specs = record['specs']
    if not isinstance(answers, dict) or set(answers.keys()) - {s['id'] for s in specs}:
        raise ValueError('Invalid question keys')
    kap_answers = {}
    for spec in specs:
        ans = answers.get(spec['id'])
        if not isinstance(ans, dict):
            raise ValueError('Missing question answer')
        selected = ans.get('selected') or []
        text = (ans.get('text') or '').strip() if ans.get('text') is not None else ''
        if not isinstance(selected, list) or len(text.encode('utf-8')) > 32768:
            raise ValueError('Malformed question answer')
        for oid in selected:
            if oid not in spec['optionIDs']:
                raise ValueError('Unknown option ID')
        if text and not spec['allowOther']:
            raise ValueError('Custom text not allowed')
        if spec['multiple']:
            if selected and text:
                kap_answers[spec['id']] = {'kind': 'multi_with_other', 'option_ids': selected, 'other_text': text}
            elif selected:
                kap_answers[spec['id']] = {'kind': 'multi', 'option_ids': selected}
            elif text:
                kap_answers[spec['id']] = {'kind': 'other', 'text': text}
            else:
                raise ValueError('Empty multi answer')
        else:
            if selected and text:
                raise ValueError('Single choice mutex violation')
            if len(selected) == 1:
                kap_answers[spec['id']] = {'kind': 'single', 'option_id': selected[0]}
            elif text:
                kap_answers[spec['id']] = {'kind': 'other', 'text': text}
            else:
                raise ValueError('Empty single answer')
    return {'kind': 'question', 'answers': kap_answers}


def fetch_and_emit_kap_feedback(native_id, stopped_at, expected_kind, expected_generation):
    expected_kap_kind = 'approval' if expected_kind == 'approval' else 'question'
    for attempt in range(2):
        token, origins = discover_kap_servers()
        if not token or not origins:
            return
        quoted_sid = urllib.parse.quote(native_id, safe='')
        for origin in origins:
            try:
                _, body = kap_request(origin, token, 'GET', f'/sessions/{quoted_sid}/interactions', timeout=0.6)
            except (OSError, ValueError):
                continue
            if not isinstance(body, dict) or body.get('code') != 0:
                continue
            items = (body.get('data') or {}).get('items')
            if not isinstance(items, list):
                continue
            matching = [
                it for it in items
                if isinstance(it, dict) and it.get('kind') == expected_kap_kind and (it.get('agent_id') in (None, 'main'))
            ]
            if matching:
                rec = build_kap_feedback(native_id, stopped_at, origin, matching[-1])
                if rec:
                    with LOCK:
                        if not ACTIVE or GENERATION != expected_generation:
                            return
                        current_stop = (SESSIONS.get(native_id) or {}).get('stoppedAt')
                        if not current_stop:
                            return
                        rec['feedback'] = {**rec['feedback'], 'stoppedAt': current_stop}
                        existing = RECORDS.get(rec['requestID'])
                        if existing and existing['status'] == 'pending' and existing['feedback']['stoppedAt'] == current_stop:
                            return
                        RECORDS[rec['requestID']] = rec
                        while len(RECORDS) > 64:
                            RECORDS.pop(next(iter(RECORDS)))
                        output({'feedback': rec['feedback']})
                    return
        if attempt == 0:
            time.sleep(0.08)


def publish_event(event, expected_generation=None):
    ident = event['nativeID']
    observed = datetime.datetime.fromisoformat(event['timestamp'].replace('Z', '+00:00'))
    stopped_reason = None
    stopped_at = None
    with LOCK:
        if not ACTIVE or (expected_generation is not None and expected_generation != GENERATION):
            return
        previous = SESSIONS.get(ident)
        if previous and observed < previous['observed'] and not event.get('liveSnapshot'):
            return
        if event['state'] == 'closed':
            stopped_at = None
        elif previous and previous['state'] == 'stopped' and event['state'] == 'stopped':
            stopped_at = previous['stoppedAt']
        elif event['state'] == 'stopped':
            stopped_at = event['timestamp']
        else:
            stopped_at = None
        if event['state'] in ('running', 'closed'):
            for r in RECORDS.values():
                if r['nativeID'] == ident and r['status'] == 'pending':
                    r['status'] = 'expired'
        SESSIONS[ident] = {
            'state': event['state'],
            'observed': observed,
            'stoppedAt': stopped_at,
            'target': event.get('target') or (previous or {}).get('target'),
        }
        if len(SESSIONS) > 128:
            SESSIONS.pop(next(iter(SESSIONS)))
        output({'event': event})
        if event['state'] == 'stopped' and event.get('reason') in ('approval', 'question'):
            stopped_reason = event['reason']
        gen_now = GENERATION
    if stopped_reason and stopped_at:
        fetch_and_emit_kap_feedback(ident, stopped_at, stopped_reason, gen_now)


def foundation_date_to_dt(raw_ts):
    if isinstance(raw_ts, (int, float)):
        return datetime.datetime.fromtimestamp(raw_ts + 978307200, datetime.timezone.utc)
    if isinstance(raw_ts, str):
        return datetime.datetime.fromisoformat(raw_ts.replace('Z', '+00:00'))
    return None


def default_target(binding_target=None, source_path=None):
    if WORK_END == 'kimiDesktop':
        target = {'bundleIdentifier': 'com.kimi.code.desktop'}
    else:
        target = dict(binding_target) if isinstance(binding_target, dict) else {'bundleIdentifier': 'dev.warp.Warp-Stable'}
    if source_path:
        target['sourcePath'] = source_path
    return target


def sync_live_kap_desktop_sessions(expected_generation):
    if WORK_END != 'kimiDesktop':
        return {}
    token, origins = discover_kap_servers()
    if not token or not origins:
        return {}
    synced_bindings = {}
    for origin in origins:
        try:
            _, body = kap_request(origin, token, 'GET', '/sessions?page_size=50&archived=false&sort=updated_at_desc', timeout=0.8)
        except (OSError, ValueError):
            continue
        if not isinstance(body, dict) or body.get('code') != 0:
            continue
        items = (body.get('data') or {}).get('items')
        if not isinstance(items, list):
            continue
        for sess in items:
            if not isinstance(sess, dict) or not isinstance(sess.get('id'), str):
                continue
            vis = sess.get('visibility')
            ckind = str(sess.get('client_kind') or '')
            if isinstance(vis, list) and 'desktop' not in vis and not ckind.startswith('desktop'):
                continue
            sid = sess['id']
            synced_bindings[sid] = {
                'workEnd': 'kimiDesktop',
                'phase': 'SessionStart',
                'timestamp': datetime.datetime.now(datetime.timezone.utc),
                'target': {'bundleIdentifier': 'com.kimi.code.desktop'},
            }
            pending_kind = sess.get('pending_interaction')
            if pending_kind in ('approval', 'question'):
                ts = now_iso()
                evt = {
                    'workEnd': 'kimiDesktop',
                    'nativeID': sid,
                    'timestamp': ts,
                    'state': 'stopped',
                    'reason': pending_kind,
                    'target': {'bundleIdentifier': 'com.kimi.code.desktop'},
                    'liveSnapshot': True,
                }
                publish_event(evt, expected_generation=expected_generation)
        break
    return synced_bindings


def monitor_loop():
    generation = -1
    hook_cursor = (None, 0)
    wire_cursors = {}
    bindings = {}
    closed_at = {}
    ended_turns = {}
    resolved_approvals = {}
    pending_questions = {}

    def read_lines(path, cursor):
        try:
            info = path.lstat()
        except OSError:
            return cursor, []
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            return cursor, []
        ident = (info.st_dev, info.st_ino)
        old_ident, offset = cursor
        if old_ident is None:
            old_ident = ident
        elif old_ident != ident or info.st_size < offset:
            old_ident = ident
            offset = 0
        if info.st_size <= offset:
            return (old_ident, offset), []
        try:
            with path.open('rb') as stream:
                stream.seek(offset)
                raw = stream.read(512 * 1024)
        except OSError:
            return (old_ident, offset), []
        last_nl = raw.rfind(b'\n')
        if last_nl < 0:
            return (old_ident, offset), []
        complete = raw[:last_nl + 1]
        lines = [ln for ln in complete.split(b'\n') if ln and len(ln) <= LIMIT]
        return (old_ident, offset + len(complete)), lines

    def decode_hook(raw_line):
        try:
            rec = json.loads(raw_line)
        except ValueError:
            return None
        if not isinstance(rec, dict) or rec.get('schema') != 'char.kimi-hook.v1':
            return None
        if rec.get('workEnd') not in ('kimiCLI', 'kimiDesktop') or not isinstance(rec.get('sessionID'), str) or not rec['sessionID']:
            return None
        dt = foundation_date_to_dt(rec.get('timestamp'))
        if dt is None:
            return None
        return {**rec, 'dt': dt}

    def consume_bindings(records):
        for rec in records:
            if rec.get('phase') not in ('SessionStart', 'SessionEnd'):
                continue
            sid = rec['sessionID']
            prev = bindings.get(sid)
            if prev and prev['dt'] > rec['dt']:
                continue
            if not prev or prev['dt'] != rec['dt']:
                pending_questions[sid] = set()
                resolved_approvals.pop(sid, None)
            if rec['phase'] == 'SessionEnd':
                closed_at[sid] = rec['dt']
            bindings[sid] = rec

    def wire_files():
        return discover_wire_files()

    while not STOPPING.wait(0.25):
        with LOCK:
            active, current_gen = ACTIVE, GENERATION
        if not active:
            continue
        if current_gen != generation:
            generation = current_gen
            bindings.clear()
            closed_at.clear()
            ended_turns.clear()
            resolved_approvals.clear()
            pending_questions.clear()
            wire_cursors.clear()
            hook_cursor = (None, 0)
            hook_cursor, initial_lines = read_lines(EVENTS_FILE, (None, 0))
            consume_bindings([r for r in (decode_hook(l) for l in initial_lines) if r])
            for sid, live_b in sync_live_kap_desktop_sessions(generation).items():
                if sid not in bindings:
                    bindings[sid] = {
                        'sessionID': sid,
                        'workEnd': 'kimiDesktop',
                        'phase': 'SessionStart',
                        'dt': live_b['timestamp'],
                        'target': live_b['target'],
                    }
            for sid, wf in wire_files():
                try:
                    info = wf.lstat()
                    if sid in bindings:
                        _, wlines = read_lines(wf, (None, 0))
                        for wl in wlines:
                            try:
                                obj = json.loads(wl)
                            except ValueError:
                                continue
                            if isinstance(obj, dict) and obj.get('agentId') == 'main' and obj.get('type') == 'turn.ended' and isinstance(obj.get('turnId'), int):
                                ended_turns[sid] = max(ended_turns.get(sid, -1), obj['turnId'])
                    wire_cursors[str(wf)] = ((info.st_dev, info.st_ino), info.st_size)
                except OSError:
                    pass
            continue

        hook_cursor, new_hook_lines = read_lines(EVENTS_FILE, hook_cursor)
        hook_records = [r for r in (decode_hook(l) for l in new_hook_lines) if r]
        consume_bindings(hook_records)

        for rec in hook_records:
            if rec.get('phase') == 'SessionEnd' and rec.get('workEnd') == WORK_END:
                iso = rec['dt'].isoformat(timespec='milliseconds').replace('+00:00', 'Z')
                publish_event({
                    'workEnd': WORK_END,
                    'nativeID': rec['sessionID'],
                    'timestamp': iso,
                    'state': 'closed',
                    'target': default_target(rec.get('target')),
                }, expected_generation=generation)

        for sid, wf in wire_files():
            binding = bindings.get(sid)
            if not binding or binding.get('phase') == 'SessionEnd' or binding.get('workEnd') != WORK_END:
                continue
            key = str(wf)
            wire_cursors[key], wlines = read_lines(wf, wire_cursors.get(key, (None, 0)))
            for wl in wlines:
                try:
                    record = json.loads(wl)
                except ValueError:
                    continue
                if not isinstance(record, dict) or record.get('agentId') != 'main':
                    continue
                t_ms = record.get('time')
                if not isinstance(t_ms, (int, float)) or t_ms < 0:
                    continue
                dt = datetime.datetime.fromtimestamp(t_ms / 1000.0, datetime.timezone.utc)
                if sid in closed_at and dt <= closed_at[sid]:
                    continue
                iso = dt.isoformat(timespec='milliseconds').replace('+00:00', 'Z')
                rtype = record.get('type')
                state = None
                reason = None
                if rtype in ('turn.prompt', 'turn.steer'):
                    state = 'running'
                elif rtype == 'turn.ended':
                    turn_id = record.get('turnId')
                    if not isinstance(turn_id, int):
                        continue
                    ended_turns[sid] = max(ended_turns.get(sid, -1), turn_id)
                    if sid in resolved_approvals:
                        resolved_approvals[sid] = {k: v for k, v in resolved_approvals[sid].items() if v > turn_id}
                    end_reason = record.get('reason')
                    if end_reason == 'completed':
                        if pending_questions.get(sid):
                            continue
                        state, reason = 'stopped', 'turnEnded'
                    elif end_reason == 'failed':
                        err_code = (record.get('error') or {}).get('code') if isinstance(record.get('error'), dict) else None
                        if err_code == 'provider.rate_limit':
                            state, reason = 'stopped', 'rateLimit'
                        elif err_code == 'context.overflow':
                            state, reason = 'stopped', 'contextExhausted'
                        else:
                            state, reason = 'stopped', 'failure'
                    elif end_reason in ('cancelled', 'blocked'):
                        state, reason = 'stopped', 'unclassified'
                    else:
                        continue
                elif rtype == 'context.append_loop_event':
                    ev = record.get('event')
                    if not isinstance(ev, dict):
                        continue
                    if ev.get('type') == 'step.begin':
                        state = 'running'
                    else:
                        call_id = ev.get('toolCallId')
                        if not isinstance(call_id, str) or not call_id:
                            continue
                        if ev.get('type') == 'tool.call' and ev.get('name') == 'AskUserQuestion':
                            args = ev.get('args') if isinstance(ev.get('args'), dict) else {}
                            if args.get('background') is True:
                                continue
                            pending_questions.setdefault(sid, set()).add(call_id)
                            state, reason = 'stopped', 'question'
                        elif ev.get('type') == 'tool.result' and call_id in pending_questions.get(sid, set()):
                            pending_questions[sid].discard(call_id)
                            state = 'running'
                        else:
                            continue
                else:
                    continue
                evt = {
                    'workEnd': WORK_END,
                    'nativeID': sid,
                    'timestamp': iso,
                    'state': state,
                    'target': default_target(binding.get('target'), str(wf)),
                }
                if reason:
                    evt['reason'] = reason
                publish_event(evt, expected_generation=generation)

        approvals = [r for r in hook_records if r.get('approvalID')]
        for rec in approvals:
            if rec.get('phase') == 'PermissionResult':
                sid = rec['sessionID']
                binding = bindings.get(sid)
                turn_id = rec.get('turnID')
                if not binding or binding.get('phase') == 'SessionEnd' or rec['dt'] < binding['dt']:
                    continue
                if not isinstance(turn_id, int) or turn_id <= ended_turns.get(sid, -1):
                    continue
                resolved_approvals.setdefault(sid, {})[rec['approvalID']] = turn_id

        for rec in approvals:
            sid = rec['sessionID']
            turn_id = rec.get('turnID')
            approval_id = rec.get('approvalID')
            binding = bindings.get(sid)
            if (not binding or binding.get('workEnd') != WORK_END or rec.get('workEnd') != WORK_END
                    or binding.get('phase') == 'SessionEnd' or rec['dt'] < binding['dt']
                    or not isinstance(turn_id, int) or turn_id <= ended_turns.get(sid, -1)):
                continue
            if rec.get('phase') == 'PermissionRequest' and approval_id in resolved_approvals.get(sid, {}):
                continue
            iso = rec['dt'].isoformat(timespec='milliseconds').replace('+00:00', 'Z')
            is_req = rec.get('phase') == 'PermissionRequest'
            evt = {
                'workEnd': WORK_END,
                'nativeID': sid,
                'timestamp': iso,
                'state': 'stopped' if is_req else 'running',
                'target': default_target(rec.get('target') or binding.get('target')),
            }
            if is_req:
                evt['reason'] = 'approval'
            publish_event(evt, expected_generation=generation)


def run_installer(action):
    binary = Path(HOOK_BINARY)
    if not binary.is_file() or not os.access(binary, os.X_OK):
        if action == 'inspect':
            return {'status': 'notInstalled', 'detail': '等待 Char 提供有效的 char-hook 可执行路径。'}
        raise ValueError('char-hook binary is unavailable')
    proc = subprocess.run(
        [
            sys.executable, '-B', str(INSTALLER),
            '--action', action,
            '--settings', str(SETTINGS_FILE),
            '--hook-binary', str(binary),
            '--events-file', str(EVENTS_FILE),
        ],
        capture_output=True, text=True, timeout=10, check=True,
    )
    if action == 'inspect':
        return json.loads(proc.stdout)
    return {
        'status': 'notInstalled' if action == 'uninstall' else 'reloadRequired',
        'detail': '已移除 Kimi Hook 配置。' if action == 'uninstall' else '已更新 Kimi Hook 配置（魔法气泡通过本地 KAP 1.0.0 实时接入）；请新开或继续会话。',
    }


def maintain_kimi(method, params):
    if method == 'uninstall' and params.get('retainSharedIntegration'):
        return {'status': 'ready', 'detail': '已保留供另一已启用 Kimi 工作端共享的 Hook 配置。'}
    if SETTINGS_FILE.exists():
        backup_dir = SUPPORT / 'integration-backups'
        backup_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        bak = backup_dir / f'kimi-config-{time.time_ns()}.toml.bak'
        bak.write_bytes(SETTINGS_FILE.read_bytes())
        bak.chmod(0o600)
    return run_installer('uninstall' if method == 'uninstall' else 'install')


def handle_feedback(method, params, deadline):
    if method == 'feedback.handoff':
        return {}
    req_id = params.get('requestID')
    revision = params.get('revision')
    native_id = params.get('nativeID')
    submission_id = params.get('submissionID')
    base = {
        'requestID': req_id,
        'revision': revision,
        **({'submissionID': submission_id} if submission_id is not None else {}),
    }

    if method == 'feedback.check':
        with LOCK:
            rec = RECORDS.get(req_id)
            if not ACTIVE or not rec or rec['nativeID'] != native_id or rec['revision'] != revision or rec['status'] != 'pending':
                return {**base, 'valid': False}
            origin = rec['origin']
        token, _ = discover_kap_servers()
        if not token:
            return {**base, 'valid': False}
        quoted_sid = urllib.parse.quote(str(native_id), safe='')
        try:
            _, body = kap_request(origin, token, 'GET', f'/sessions/{quoted_sid}/interactions', timeout=max(0.15, min(0.8, deadline - time.monotonic())))
            items = (body or {}).get('data', {}).get('items') if isinstance(body, dict) and body.get('code') == 0 else []
            live = any(isinstance(it, dict) and it.get('interaction_id') == req_id for it in (items or []))
            if not live:
                with LOCK:
                    if rec['status'] == 'pending':
                        rec['status'] = 'expired'
            return {**base, 'valid': bool(live)}
        except (OSError, ValueError):
            return {**base, 'valid': False}

    identity = f'{native_id}/{req_id}/{revision}'
    signature = hashlib.sha256(canonical_json(params).encode()).hexdigest()

    if method == 'feedback.result':
        with LOCK:
            prior = RECEIPTS.get(submission_id)
        return {**base, 'status': prior['status'] if prior and prior['identity'] == identity else 'unknown'}

    if method != 'feedback.submit':
        raise ValueError('Unsupported Kimi feedback method')
    if not isinstance(submission_id, str) or not submission_id or len(submission_id) > 1024:
        return {**base, 'status': 'rejected'}

    with LOCK:
        prior = RECEIPTS.get(submission_id)
        if prior:
            return {**base, 'status': prior['status'] if prior['signature'] == signature else 'rejected'}
        rec = RECORDS.get(req_id)
        if not ACTIVE or not rec or rec['nativeID'] != native_id or rec['revision'] != revision:
            return {**base, 'status': 'expired'}
        if rec['status'] != 'pending':
            return {**base, 'status': 'expired' if rec['status'] == 'accepted' else rec['status']}
        try:
            kap_body = encode_kap_submission(rec, params.get('answers') or {})
        except ValueError:
            return {**base, 'status': 'rejected'}
        rec['status'] = 'submitting'
        origin = rec['origin']
        receipt = {'identity': identity, 'signature': signature, 'status': 'unknown'}
        RECEIPTS[submission_id] = receipt
        while len(RECEIPTS) > 64:
            RECEIPTS.pop(next(iter(RECEIPTS)))

    token, _ = discover_kap_servers()
    if not token:
        with LOCK:
            rec['status'] = 'expired'
            receipt['status'] = 'expired'
        return {**base, 'status': 'expired'}

    quoted_sid = urllib.parse.quote(str(native_id), safe='')
    quoted_iid = urllib.parse.quote(str(req_id), safe='')
    status = 'unknown'
    try:
        http_code, resp = kap_request(
            origin, token, 'POST',
            f'/sessions/{quoted_sid}/interactions/{quoted_iid}',
            body=kap_body,
            timeout=max(0.2, min(1.8, deadline - time.monotonic())),
        )
        code = resp.get('code') if isinstance(resp, dict) else None
        if code == 0:
            status = 'accepted'
        elif code in (40401, 40404, 40902, 41001, 41002) or http_code in (404, 409, 410):
            status = 'expired'
        elif code == 40001 or http_code == 400:
            status = 'rejected'
        else:
            status = 'unknown'
    except (OSError, ValueError):
        status = 'unknown'

    with LOCK:
        rec['status'] = status
        receipt['status'] = status
        active_now = ACTIVE
        prev_session = SESSIONS.get(native_id) or {}
        sess_target = prev_session.get('target')
        now_dt = datetime.datetime.now(datetime.timezone.utc)
        prev_obs = prev_session.get('observed')
        if isinstance(prev_obs, datetime.datetime) and now_dt <= prev_obs:
            now_dt = prev_obs + datetime.timedelta(milliseconds=1)
        resumed_ts = now_dt.isoformat(timespec='milliseconds').replace('+00:00', 'Z')

    if status == 'accepted' and active_now:
        publish_event({
            'workEnd': WORK_END,
            'nativeID': native_id,
            'timestamp': resumed_ts,
            'state': 'running',
            'target': default_target(sess_target),
            'intervention': 'userInput',
        })

    return {**base, 'status': status}


def handle(request, deadline):
    global ACTIVE, GENERATION
    if time.monotonic() >= deadline:
        raise TimeoutError('Kimi request deadline')
    method = request['method']
    params = request.get('params') or {}
    if method == 'hello':
        return {
            'protocolVersion': 1,
            'extensions': ['interaction-v1'],
            'feedbackKinds': ['approval', 'questionnaire', 'shortReply'],
        }
    if method == 'inspect':
        try:
            return run_installer('inspect')
        except (OSError, ValueError, subprocess.SubprocessError):
            return {'status': 'unavailable', 'detail': '无法检查 Kimi config.toml。'}
    if method in ('install', 'update', 'uninstall'):
        if not MAINTENANCE.acquire(blocking=False):
            raise OSError('Kimi maintenance busy')
        try:
            return maintain_kimi(method, params)
        finally:
            MAINTENANCE.release()
    if method == 'start':
        with LOCK:
            if not ACTIVE:
                GENERATION += 1
                ACTIVE = True
        return {}
    if method == 'stop':
        with LOCK:
            ACTIVE = False
            GENERATION += 1
            SESSIONS.clear()
            RECORDS.clear()
            RECEIPTS.clear()
        return {}
    if method.startswith('feedback.'):
        return handle_feedback(method, params, deadline)
    raise ValueError('Unsupported Kimi adapter method')


def close():
    global ACTIVE
    ACTIVE = False
    STOPPING.set()
    with LOCK:
        SESSIONS.clear()
        RECORDS.clear()
        RECEIPTS.clear()


if __name__ == '__main__':
    os.umask(0o077)
    t_mon = threading.Thread(target=monitor_loop, daemon=True)
    t_mon.start()
    try:
        serve(handle, close, output, frame_limit=LIMIT, error='Kimi Code 操作不可用')
    finally:
        t_mon.join(timeout=1)
