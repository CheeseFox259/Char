#!/usr/bin/env python3
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
package = ROOT / 'packages/claude-code.charintegration'
shutil.rmtree(package, ignore_errors=True)
package.mkdir(parents=True, exist_ok=True)
for name in ('adapter.py', 'hook.py'):
    shutil.copyfile(ROOT / name, package / name)
shutil.copyfile(ROOT.parent / 'native/char_adapter_runtime.py', package / 'char_adapter_runtime.py')
shutil.copyfile(ROOT.parent / 'native/char_hook_feedback.py', package / 'char_hook_feedback.py')
manifest = {
    'schemaVersion': 3,
    'id': 'builtin.agent.claudeCode',
    'name': 'Claude Code',
    'version': '0.2.0',
    'workEnd': 'claudeCode',
    'clientInterface': 'cli',
    'bundleIdentifier': 'dev.warp.Warp-Stable',
    'summary': 'Claude Code CLI 监控、Warp 精准终端定位及 PermissionRequest / AskUserQuestion 魔法气泡。',
    'adapter': {
        'runtime': 'python3',
        'entrypoint': 'adapter.py',
        'protocolVersion': 1,
        'capabilities': ['monitor', 'lifecycle', 'feedback', 'intervention'],
        'configuration': {},
        'configSchema': [{
            'key': 'settingsFile',
            'title': 'Claude Code 配置文件路径',
            'kind': 'path',
            'placeholder': '~/.claude/settings.json',
            'detail': '留空使用默认 ~/.claude/settings.json；更改后点击安装或更新集成。',
        }],
    },
}
(package / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
print(package)
