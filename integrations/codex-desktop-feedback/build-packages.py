#!/usr/bin/env python3
import json
from pathlib import Path
import shutil

root = Path(__file__).resolve().parent
package = root / "packages/codex-desktop-feedback.charintegration"
shutil.rmtree(package, ignore_errors=True)
package.mkdir(parents=True, exist_ok=True)
shutil.copyfile(root.parent/'native/char_adapter_runtime.py', package/'char_adapter_runtime.py')
for name in ["adapter.py", "transport.py", "async_questions.py", "permissions.py", "command_approvals.py", "file_approvals.py"]:
    shutil.copyfile(root / "adapter" / name, package / name)
(package / "icons").mkdir(exist_ok=True)
shutil.copyfile(root / "icons/client.png", package / "icons/client.png")
manifest = {
    "schemaVersion": 3, "id": "builtin.agent.codexDesktop", "name": "Codex",
    "bundleIdentifier": "com.openai.codex", "version": "0.7.1", "clientInterface": "desktop",
    "workEnd": "codexDesktop",
    "adapter": {"runtime": "python3", "entrypoint": "adapter.py", "protocolVersion": 1,
                "capabilities": ["monitor", "feedback", "visit"], "configuration": {}}
}
(package / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+"\n")
obsolete = package / "adapter.mjs"
if obsolete.exists(): obsolete.unlink()
print(package)
