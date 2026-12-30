#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
python3 integrations/native/runtime.test.py
python3 integrations/pi/build-packages.py
swift run char-package-check integration integrations/pi/packages/pi.charintegration
node integrations/pi/feedback.test.mjs
node integrations/pi/custom-requests.test.mjs
python3 integrations/pi/adapter.test.py
python3 integrations/codex-desktop-feedback/build-packages.py
swift run char-package-check integration integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration
python3 -m unittest discover -s integrations/codex-desktop-feedback/tests
python3 integrations/claude/build-packages.py
swift run char-package-check integration integrations/claude/packages/claude-code.charintegration
python3 -m unittest discover -s integrations/claude/tests
python3 integrations/codex/build-packages.py
swift run char-package-check integration integrations/codex/packages/codex-cli.charintegration
python3 -m unittest discover -s integrations/codex/tests
python3 integrations/deepseek/build-packages.py
swift run char-package-check integration integrations/deepseek/packages/deepseek-desktop.charintegration
python3 -m unittest discover -s integrations/deepseek/tests
python3 integrations/kimi/build-packages.py
swift run char-package-check integration integrations/kimi/packages/kimi-desktop.charintegration
swift run char-package-check integration integrations/kimi/packages/kimi-cli.charintegration
python3 -m unittest discover -s integrations/kimi/tests
python3 integrations/antigravity/build-packages.py
swift run char-package-check integration integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-package-check integration integrations/antigravity/packages/antigravity-desktop.charintegration
python3 -m unittest discover -s integrations/antigravity/tests
swift run char-plugin-checks
swift run char-core-checks
swift run char-observation-checks
swift run char-platform-checks
swift build --product char-hook
python3 Tests/check_hook_contracts.py "$(swift build --show-bin-path)/char-hook"
if [[ -f "$repo_root/integrations/vscode/package.json" ]]; then
    npm --prefix "$repo_root/integrations/vscode" test
fi
node "$repo_root/integrations/pi/observer.test.mjs"
python3 Tests/check_new_agent_hooks.py "$(swift build --show-bin-path)/char-hook"
node --test integrations/deepseek/index.test.js

node integrations/native/event-writer.test.mjs "$(swift build --show-bin-path)/char-hook"
node integrations/native/adapter.test.mjs "$(swift build --show-bin-path)/char-hook"

swift build --product char-appearance-script
python3 Tests/check_appearance_script.py "$(swift build --show-bin-path)/char-appearance-script"

# Shipped customization examples: mechanism once, identities/formats per package.
node --test examples/integrations/minimax-code/tests/adapter.test.mjs
swift run char-package-check integration examples/integrations/minimax-code/packages/minimax-code-cli.charintegration
swift run char-package-check integration examples/integrations/minimax-code/packages/minimax-code-desktop.charintegration
swift run char-package-check skin examples/appearance/feibi/packages/feibi.charpet
python3 scripts/check-public-docs.py
