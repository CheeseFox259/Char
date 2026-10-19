"""Single-request file approvals; expose only a complete, bounded native diff."""
import json

METHOD = 'item/fileChange/requestApproval'
SUBMIT_METHOD = 'thread-follower-file-approval-decision'
CHOICES = {'accept': ('允许本次', '仅批准上列变更，不保存授权规则'),
           'decline': ('拒绝', '拒绝此次变更，Agent 可调整方案'),
           'cancel': ('取消', '取消当前任务')}


def form(native, state):
    p = native['params']
    if set(p)-{'threadId', 'turnId', 'itemId', 'startedAtMs', 'reason', 'grantRoot'}: return None
    if p.get('grantRoot') or type(native.get('id')) is not int or type(p.get('startedAtMs')) is not int: return None
    if p.get('reason') is not None and not isinstance(p['reason'], str): return None
    cwd = state.get('cwd')
    if not isinstance(cwd, str) or not cwd.startswith('/'): return None
    entities = ((state.get('turnHistory') or {}).get('history') or {}).get('entitiesByKey', {})
    matches = []
    for turn in entities.values():
        if turn.get('turnId') != p['turnId'] or turn.get('status') != 'inProgress': continue
        items = turn.get('items', {})
        for item in items.values() if isinstance(items, dict) else items:
            if item.get('type') == 'fileChange' and item.get('id') == p['itemId'] and item.get('status') == 'inProgress': matches.append(item)
    if len(matches) != 1: return None
    changes = matches[0].get('changes')
    if not isinstance(changes, list) or not changes: return None
    lines = [p.get('reason') or '', '工作目录：'+cwd]
    for change in changes:
        if not isinstance(change, dict) or set(change) != {'path', 'kind', 'diff'}: return None
        if not isinstance(change['path'], str) or not change['path'] or not isinstance(change['diff'], str) or not change['diff']: return None
        kind = change['kind']
        if not isinstance(kind, dict) or kind.get('type') not in {'add', 'delete', 'update'} or set(kind)-{'type', 'move_path'}: return None
        move = kind.get('move_path')
        if move is not None and (kind['type'] != 'update' or not isinstance(move, str) or not move): return None
        lines.append({'add': '新增', 'delete': '删除', 'update': '修改'}[kind['type']]+'：'+json.dumps(change['path'], ensure_ascii=False)+((' → '+json.dumps(move, ensure_ascii=False)) if move else ''))
        lines.append(change['diff'])
    prompt = '\n\n'.join(v for v in lines if v)
    if len(prompt) > 1200 or len(prompt.splitlines()) > 14: return None
    return {'kind': 'approval', 'title': 'Codex 文件变更审批', 'detail': '', 'questions': [{
        'id': 'decision', 'prompt': prompt, 'multiple': False, 'required': True, 'allowsText': False, 'defaults': [],
        'options': [{'id': k, 'title': v[0], 'detail': v[1]} for k, v in CHOICES.items()]}]}


def decision(record, answers):
    answer = answers['decision']; choice = answer['selected'][0]
    if answer.get('text') or choice not in CHOICES: raise ValueError('Unsupported file decision')
    return choice
