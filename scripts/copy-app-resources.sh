#!/bin/bash
# Copy only runtime resources and ready-to-import examples, never development workspaces.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
destination="$1"
mkdir -p "$destination"
copy_resource() {
    local source="$1" target="$2"
    if [[ -d "$source" ]]; then
        mkdir -p "$target"
        # Finder metadata is not runtime content, and some system-generated
        # .DS_Store files cannot be copied by a sandboxed release build.
        rsync -a --extended-attributes --exclude='.DS_Store' "$source/" "$target/"
    else
        cp "$source" "$target"
    fi
}
for asset in Char.icns Icons Integrations; do
    copy_resource "$repo_root/Resources/$asset" "$destination/$asset"
done
mkdir -p "$destination/Skins"
for skin in "$repo_root"/Resources/Skins/*.charpet; do
    copy_resource "$skin" "$destination/Skins/$(basename "$skin")"
done
copy_resource "$repo_root/examples/appearance/feibi/packages/feibi.charpet" "$destination/Skins/feibi.charpet"
python3 "$repo_root/integrations/claude/build-packages.py"
copy_resource "$repo_root/integrations/claude/packages/claude-code.charintegration" "$destination/Integrations/claude-code.charintegration"
python3 "$repo_root/integrations/codex/build-packages.py"
copy_resource "$repo_root/integrations/codex/packages/codex-cli.charintegration" "$destination/Integrations/codex-cli.charintegration"
python3 "$repo_root/integrations/codex-desktop-feedback/build-packages.py"
copy_resource "$repo_root/integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration" "$destination/Integrations/codex-desktop-feedback.charintegration"
python3 "$repo_root/integrations/deepseek/build-packages.py"
copy_resource "$repo_root/integrations/deepseek/packages/deepseek-desktop.charintegration" "$destination/Integrations/deepseek-desktop.charintegration"
python3 "$repo_root/integrations/kimi/build-packages.py"
copy_resource "$repo_root/integrations/kimi/packages/kimi-cli.charintegration" "$destination/Integrations/kimi-cli.charintegration"
copy_resource "$repo_root/integrations/kimi/packages/kimi-desktop.charintegration" "$destination/Integrations/kimi-desktop.charintegration"
python3 "$repo_root/integrations/pi/build-packages.py"
copy_resource "$repo_root/integrations/pi/packages/pi.charintegration" "$destination/Integrations/pi.charintegration"
python3 "$repo_root/integrations/antigravity/build-packages.py"
mkdir -p "$destination/Examples"
copy_resource "$repo_root/examples/integrations/minimax-code/packages/minimax-code-cli.charintegration" "$destination/Examples/minimax-code-cli.charintegration"
copy_resource "$repo_root/examples/integrations/minimax-code/packages/minimax-code-desktop.charintegration" "$destination/Examples/minimax-code-desktop.charintegration"
copy_resource "$repo_root/integrations/antigravity/packages/antigravity-cli.charintegration" "$destination/Examples/antigravity-cli.charintegration"
copy_resource "$repo_root/integrations/antigravity/packages/antigravity-desktop.charintegration" "$destination/Examples/antigravity-desktop.charintegration"
cp "$repo_root/examples/appearance/feibi/ASSET-NOTICES.md" "$destination/Examples/FEIBI-ASSET-NOTICES.md"
cp "$repo_root/examples/appearance/feibi/audio/LICENSE-CC-BY-NC-SA-4.0.txt" "$destination/Examples/FEIBI-AUDIO-LICENSE.txt"
find "$destination" -name AGENTS.md -delete
bash "$repo_root/scripts/copy-native-integrations.sh" "$destination/NativeIntegrations"
