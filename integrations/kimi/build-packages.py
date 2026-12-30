#!/usr/bin/env python3
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
VARIANTS = [
    {
        'dir': 'kimi-desktop.charintegration',
        'id': 'builtin.agent.kimiDesktop',
        'name': 'Kimi Code',
        'workEnd': 'kimiDesktop',
        'clientInterface': 'desktop',
        'bundleIdentifier': 'com.kimi.code.desktop',
    },
    {
        'dir': 'kimi-cli.charintegration',
        'id': 'builtin.agent.kimiCLI',
        'name': 'Kimi CLI',
        'workEnd': 'kimiCLI',
        'clientInterface': 'cli',
        'bundleIdentifier': 'dev.warp.Warp-Stable',
    },
]

for variant in VARIANTS:
    package = ROOT / 'packages' / variant['dir']
    shutil.rmtree(package, ignore_errors=True)
    package.mkdir(parents=True, exist_ok=True)
    for name in ('adapter.py', 'install.py'):
        shutil.copyfile(ROOT / name, package / name)
    shutil.copyfile(ROOT.parent / 'native/char_adapter_runtime.py', package / 'char_adapter_runtime.py')
    manifest = {
        'schemaVersion': 3,
        'id': variant['id'],
        'name': variant['name'],
        'version': '0.3.0',
        'workEnd': variant['workEnd'],
        'clientInterface': variant['clientInterface'],
        'bundleIdentifier': variant['bundleIdentifier'],
        'sharedGroup': 'com.kimi.code',
        'summary': 'Kimi Code 实时会话监控与本地 KAP 1.0.0 魔法气泡（审批、问卷、短回复）。',
        'adapter': {
            'runtime': 'python3',
            'entrypoint': 'adapter.py',
            'protocolVersion': 1,
            'capabilities': ['monitor', 'lifecycle', 'feedback', 'intervention'],
            'configuration': {},
            'configSchema': [{
                'key': 'settingsFile',
                'title': 'Kimi config.toml 路径',
                'kind': 'path',
                'placeholder': '~/.kimi-code/config.toml',
                'detail': '留空使用 $KIMI_CODE_HOME/config.toml（默认 ~/.kimi-code/config.toml）。',
            }],
        },
    }
    (package / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
    print(package)
