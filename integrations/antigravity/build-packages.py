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


def build(package, identity, name, interface, bundle):
    if package.suffix != '.charintegration':
        parser.error('Output must be a .charintegration directory')
    if package.exists():
        shutil.rmtree(package)
    package.mkdir(parents=True)
    (package / 'icons').mkdir()
    shutil.copyfile(ROOT / 'adapter.py', package / 'adapter.py')
    shutil.copyfile(ROOT / 'client-extension/hook.py', package / 'hook.py')
    shutil.copyfile(ROOT.parent / 'native/char_adapter_runtime.py', package / 'char_adapter_runtime.py')
    shutil.copyfile(ROOT / 'icons/antigravity.png', package / 'icons/client.png')
    manifest = {'schemaVersion': 3, 'id': identity, 'name': name, 'version': '0.1.0',
                'bundleIdentifier': bundle, 'clientInterface': interface, 'workEnd': identity,
                'icon': 'icons/client.png', 'returnAdapter': 'application',
                'adapter': {'protocolVersion': 1, 'runtime': 'python3', 'entrypoint': 'adapter.py',
                            'capabilities': ['monitor', 'lifecycle'], 'configuration': {}}}
    (package / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(package)


build(args.output, CLI_ID, 'Antigravity CLI', 'cli', args.bundle)
build(args.desktop_output, DESKTOP_ID, 'Antigravity Desktop', 'desktop', 'com.google.antigravity')
