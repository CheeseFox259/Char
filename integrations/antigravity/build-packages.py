import argparse
import json
from pathlib import Path
import re
import shutil


ROOT = Path(__file__).resolve().parent
PLUGIN_ID = 'com.char.integration.antigravity-cli'

parser = argparse.ArgumentParser(description='Build the standalone Antigravity CLI integration.')
parser.add_argument('--bundle', default='dev.warp.WarpOss', help='Bundle ID of the terminal used for agy')
parser.add_argument('--output', type=Path, default=ROOT / 'packages/antigravity-cli.charintegration')
args = parser.parse_args()
if not re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+', args.bundle):
    parser.error('Expected a dot-delimited terminal bundle ID')
package = args.output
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
    'id': PLUGIN_ID,
    'name': 'Antigravity CLI',
    'version': '0.2.1',
    'bundleIdentifier': args.bundle,
    'clientInterface': 'cli',
    'workEnd': PLUGIN_ID,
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
