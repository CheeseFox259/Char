#!/usr/bin/env python3
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
package = ROOT / 'packages/codex-cli.charintegration'
shutil.rmtree(package, ignore_errors=True)
package.mkdir(parents=True, exist_ok=True)
for name in ('adapter.py', 'hook.py'):
    shutil.copyfile(ROOT / name, package / name)
shutil.copyfile(ROOT.parent / 'native/char_adapter_runtime.py', package / 'char_adapter_runtime.py')
shutil.copyfile(ROOT.parent / 'native/char_hook_feedback.py', package / 'char_hook_feedback.py')
manifest = {
    'schemaVersion': 3,
    'id': 'builtin.agent.codexCLI',
    'name': 'Codex CLI',
    'version': '0.2.0',
    'workEnd': 'codexCLI',
    'clientInterface': 'cli',
    'bundleIdentifier': 'dev.warp.Warp-Stable',
    'summary': '本地 Codex CLI 根会话监控、Warp 精准会话绑定与 PermissionRequest 魔法气泡审批。',
    'setupHint': '安装或更新后，首次在交互式 codex 终端出现 Hooks need review 时请选择 Trust all and continue。',
    'adapter': {
        'runtime': 'python3',
        'entrypoint': 'adapter.py',
        'protocolVersion': 1,
        'capabilities': ['monitor', 'lifecycle', 'feedback'],
        'configuration': {},
        'configSchema': [{
            'key': 'hooksFile',
            'title': 'Codex Hooks 配置文件路径',
            'kind': 'path',
            'placeholder': '~/.codex/hooks.json',
            'detail': '留空使用 $CODEX_HOME/hooks.json（默认 ~/.codex/hooks.json）。',
        }],
    },
}
(package / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
print(package)
