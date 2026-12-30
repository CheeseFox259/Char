#!/usr/bin/env python3
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
package = ROOT / 'packages/deepseek-desktop.charintegration'
shutil.rmtree(package, ignore_errors=True)
package.mkdir(parents=True, exist_ok=True)
for name in ('adapter.py', 'index.js'):
    shutil.copyfile(ROOT / name, package / name)
shutil.copyfile(ROOT.parent / 'native/event-writer.mjs', package / 'event-writer.mjs')
shutil.copyfile(ROOT.parent / 'native/char_adapter_runtime.py', package / 'char_adapter_runtime.py')
manifest = {
    'schemaVersion': 3,
    'id': 'builtin.agent.deepseekDesktop',
    'name': 'DeepSeek Harness',
    'version': '1.1.0',
    'workEnd': 'deepseekDesktop',
    'clientInterface': 'desktop',
    'bundleIdentifier': 'com.deepseek.dsh',
    'summary': 'DeepSeek Harness 桌面端 Cordis 根会话监控与魔法气泡（工具审批、问卷、超时续答）。',
    'setupHint': '安装或更新配置后，请重载或重启 DeepSeek Harness Desktop 使扩展生效。',
    'adapter': {
        'runtime': 'python3',
        'entrypoint': 'adapter.py',
        'protocolVersion': 1,
        'capabilities': ['monitor', 'lifecycle', 'feedback', 'intervention'],
        'configuration': {},
        'configSchema': [{
            'key': 'profilePatch',
            'title': 'Cordis Desktop Patch 路径',
            'kind': 'path',
            'placeholder': '~/.dsh/profiles/desktop/cordis.patch.yml',
            'detail': '留空使用默认 ~/.dsh/profiles/desktop/cordis.patch.yml。',
        }],
    },
}
(package / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
print(package)
