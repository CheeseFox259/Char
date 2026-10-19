#!/usr/bin/env python3
import json
from pathlib import Path
import shutil
root = Path(__file__).resolve().parent
package = root/'packages/pi.charintegration'
shutil.rmtree(package, ignore_errors=True)
package.mkdir(parents=True)
shutil.copyfile(root.parent/'native/char_adapter_runtime.py', package/'char_adapter_runtime.py')
for name in ['adapter.py', 'observer.mjs', 'feedback-bridge.mjs', 'custom-requests.mjs', 'install.py']:
    shutil.copyfile(root/name, package/name)
shutil.copyfile(root.parent/'native/event-writer.mjs', package/'event-writer.mjs')
(package/'icons').mkdir()
shutil.copyfile(root.parent.parent/'Resources/Icons/pi.png', package/'icons/client.png')
(package/'manifest.json').write_text(json.dumps({
    'schemaVersion': 3, 'id': 'builtin.agent.pi', 'name': 'pi', 'version': '0.3.3',
    'workEnd': 'pi', 'clientInterface': 'cli', 'bundleIdentifier': 'dev.warp.Warp-Stable',
    'icon': 'icons/client.png',
    'adapter': {'runtime': 'python3', 'entrypoint': 'adapter.py', 'protocolVersion': 1,
                'capabilities': ['monitor', 'feedback', 'intervention', 'lifecycle'], 'configuration': {}}
}, ensure_ascii=False, indent=2)+'\n')
print(package)
