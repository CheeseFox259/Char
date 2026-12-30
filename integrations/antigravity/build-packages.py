import argparse
import json
from pathlib import Path
import re
import shutil


ROOT = Path(__file__).resolve().parent
CLI_ID = 'com.char.integration.antigravity-cli'
DESKTOP_ID = 'com.char.integration.antigravity-desktop'

parser = argparse.ArgumentParser(description='Build the standalone Antigravity CLI and Desktop integrations.')
parser.add_argument('--bundle', default='dev.warp.WarpOss', help='Bundle ID of the terminal used for agy')
parser.add_argument('--output', type=Path, default=ROOT / 'packages/antigravity-cli.charintegration')
parser.add_argument('--desktop-output', type=Path, default=ROOT / 'packages/antigravity-desktop.charintegration')
args = parser.parse_args()
if not re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+', args.bundle):
    parser.error('Expected a dot-delimited terminal bundle ID')


def build(package, identity, name, interface, bundle, summary, setup_hint):
    if package.suffix != '.charintegration':
        parser.error('Output must be a .charintegration directory')
    shutil.rmtree(package, ignore_errors=True)
    package.mkdir(parents=True, exist_ok=True)
    (package / 'icons').mkdir(exist_ok=True)
    shutil.copyfile(ROOT / 'adapter.py', package / 'adapter.py')
    shutil.copyfile(ROOT / 'client-extension/hook.py', package / 'hook.py')
    shutil.copyfile(ROOT.parent / 'native/char_adapter_runtime.py', package / 'char_adapter_runtime.py')
    shutil.copyfile(ROOT.parent / 'native/char_hook_feedback.py', package / 'char_hook_feedback.py')
    shutil.copyfile(ROOT / 'icons/antigravity.png', package / 'icons/client.png')
    manifest = {
        'schemaVersion': 3,
        'id': identity,
        'name': name,
        'version': '0.2.1',
        'summary': summary,
        'sharedGroup': 'com.google.antigravity',
        'setupHint': setup_hint,
        'bundleIdentifier': bundle,
        'clientInterface': interface,
        'workEnd': identity,
        'icon': 'icons/client.png',
        'returnAdapter': 'application',
        'adapter': {
            'protocolVersion': 1,
            'runtime': 'python3',
            'entrypoint': 'adapter.py',
            'capabilities': ['monitor', 'lifecycle'],
            'configuration': {},
        },
    }
    (package / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
    print(package)


build(
    args.output,
    CLI_ID,
    'Antigravity CLI',
    'cli',
    args.bundle,
    '监控终端 agy 会话（运行、结束、失败、提问提醒与 Warp 精准会话跳转）',
    '安装或更新后请新开 agy 会话，输入 /hooks 确认 com.char.integration.antigravity-cli 已加载。',
)
build(
    args.desktop_output,
    DESKTOP_ID,
    'Antigravity Desktop',
    'desktop',
    'com.google.antigravity',
    '监控 Antigravity Desktop 桌面会话（运行、结束、失败与提问提醒）',
    '安装或更新后请正常退出并重新打开 Antigravity Desktop 以加载最新 Hook。',
)
