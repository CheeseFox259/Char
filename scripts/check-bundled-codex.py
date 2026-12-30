#!/usr/bin/env python3
"""Verify the downloaded app ships the exact generated default runtime."""
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parent.parent
expected = root / 'integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration'
actual = Path(sys.argv[1]) / 'Contents/Resources/Integrations/codex-desktop-feedback.charintegration'
files = {'manifest.json', 'adapter.py', 'transport.py', 'char_adapter_runtime.py', 'async_questions.py',
         'permissions.py', 'command_approvals.py', 'file_approvals.py', 'icons/client.png'}
for package in (expected, actual):
    found = {str(p.relative_to(package)) for p in package.rglob('*') if p.is_file()}
    if found != files or any(p.is_symlink() for p in package.rglob('*')):
        raise SystemExit(f'Unexpected bundled runtime content: {package}')
for name in files:
    if (expected / name).read_bytes() != (actual / name).read_bytes():
        raise SystemExit(f'Bundled runtime differs: {name}')
manifest = json.loads((actual / 'manifest.json').read_text())
if (manifest['id'], manifest['workEnd'], manifest['version']) != ('builtin.agent.codexDesktop', 'codexDesktop', '0.7.1'):
    raise SystemExit('Incorrect default Codex identity/version')
if set(manifest['adapter']['capabilities']) != {'monitor', 'feedback', 'visit'} or manifest['adapter']['configuration'] != {}:
    raise SystemExit('Unexpected default feedback capabilities/configuration')
print('Bundled Codex: canonical 0.7.1, exact runtime bytes, empty production configuration passed')

pi_expected = root / 'integrations/pi/packages/pi.charintegration'
pi_actual = Path(sys.argv[1]) / 'Contents/Resources/Integrations/pi.charintegration'
pi_files = {'manifest.json', 'adapter.py', 'observer.mjs', 'feedback-bridge.mjs', 'custom-requests.mjs', 'install.py', 'char_adapter_runtime.py', 'event-writer.mjs', 'icons/client.png'}
for package in (pi_expected, pi_actual):
    found = {str(p.relative_to(package)) for p in package.rglob('*') if p.is_file()}
    if found != pi_files or any(p.is_symlink() for p in package.rglob('*')):
        raise SystemExit(f'Unexpected pi runtime content: {package}')
for name in pi_files:
    if (pi_expected / name).read_bytes() != (pi_actual / name).read_bytes():
        raise SystemExit(f'Bundled pi runtime differs: {name}')
manifest = json.loads((pi_actual / 'manifest.json').read_text())
if (manifest['id'], manifest['workEnd'], manifest['version']) != ('builtin.agent.pi', 'pi', '0.3.3'):
    raise SystemExit('Incorrect default pi identity/version')
if set(manifest['adapter']['capabilities']) != {'monitor', 'feedback', 'intervention', 'lifecycle'} or manifest['adapter']['configuration'] != {}:
    raise SystemExit('Unexpected pi capabilities/configuration')
print('Bundled pi: canonical 0.3.3, exact runtime bytes, empty production configuration passed')

extra_packages = [
    ('integrations/claude/packages/claude-code.charintegration', 'claude-code.charintegration', 'builtin.agent.claudeCode', 'claudeCode', '0.2.0'),
    ('integrations/codex/packages/codex-cli.charintegration', 'codex-cli.charintegration', 'builtin.agent.codexCLI', 'codexCLI', '0.2.0'),
    ('integrations/deepseek/packages/deepseek-desktop.charintegration', 'deepseek-desktop.charintegration', 'builtin.agent.deepseekDesktop', 'deepseekDesktop', '1.1.0'),
    ('integrations/kimi/packages/kimi-cli.charintegration', 'kimi-cli.charintegration', 'builtin.agent.kimiCLI', 'kimiCLI', '0.3.0'),
    ('integrations/kimi/packages/kimi-desktop.charintegration', 'kimi-desktop.charintegration', 'builtin.agent.kimiDesktop', 'kimiDesktop', '0.3.0'),
]
for rel_src, bundle_name, plugin_id, work_end, version in extra_packages:
    exp = root / rel_src
    act = Path(sys.argv[1]) / 'Contents/Resources/Integrations' / bundle_name
    exp_files = {str(p.relative_to(exp)) for p in exp.rglob('*') if p.is_file()}
    act_files = {str(p.relative_to(act)) for p in act.rglob('*') if p.is_file()}
    if exp_files != act_files or any(p.is_symlink() for p in act.rglob('*')):
        raise SystemExit(f'Unexpected bundled runtime content: {act}')
    for name in exp_files:
        if (exp / name).read_bytes() != (act / name).read_bytes():
            raise SystemExit(f'Bundled runtime differs ({bundle_name}): {name}')
    m = json.loads((act / 'manifest.json').read_text())
    if (m['id'], m['workEnd'], m['version']) != (plugin_id, work_end, version):
        raise SystemExit(f'Incorrect identity/version for {bundle_name}')
    if 'feedback' not in m['adapter']['capabilities'] or m['adapter']['configuration'] != {}:
        raise SystemExit(f'Missing feedback capability or unexpected config for {bundle_name}')
print('Bundled Claude/CodexCLI/DeepSeek/Kimi packages: exact runtime bytes and feedback capabilities passed')
