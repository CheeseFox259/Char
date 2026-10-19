#!/usr/bin/env python3
"""Explicitly install Char's passive Pi extension in a selected directory."""
import argparse
import json
import os
from pathlib import Path

VERSION = '0.3.2'
MODULES = ('observer', 'feedback-bridge', 'custom-requests', 'event-writer')
FILES = ('index.ts', 'package.json', *(name+'.ts' for name in MODULES))
LEGACY_FILES = ('index.js', *(name+'.mjs' for name in MODULES))
OWNED_FILES = (*FILES, *LEGACY_FILES)

def installed_sources(root):
    """Use Pi's uncached TS loader for the entire local import graph."""
    sources = {}
    for name in MODULES:
        source = root/(name+'.mjs')
        if name == 'event-writer' and (root.parent/'native/event-writer.mjs').exists():
            source = root.parent/'native/event-writer.mjs'
        sources[name+'.ts'] = source.read_text().replace('.mjs', '.ts')
    return sources


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--extension-dir', type=Path, required=True)
    parser.add_argument('--hook-binary', type=Path, required=True)
    parser.add_argument('--events-file', type=Path, required=True)
    parser.add_argument('--feedback-directory', type=Path)
    args = parser.parse_args()
    if not args.hook_binary.is_file() or not os.access(args.hook_binary, os.X_OK):
        parser.error('--hook-binary must be an executable file')
    if args.extension_dir.is_symlink(): parser.error('--extension-dir must not be a symlink')
    for name in OWNED_FILES:
        if (args.extension_dir/name).is_symlink(): parser.error('Refusing linked extension files')
    marker = args.extension_dir / 'package.json'
    if args.extension_dir.exists() and any(args.extension_dir.iterdir()):
        try:
            owned = json.loads(marker.read_text()).get('name') == 'char-pi-observer'
        except (OSError, ValueError, AttributeError):
            owned = False
        if not owned:
            parser.error('--extension-dir must be empty or contain a Char Pi installation')
    args.extension_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    for name, source in installed_sources(Path(__file__).parent).items():
        (args.extension_dir/name).write_text(source)
    (args.extension_dir / 'index.ts').write_text(
        'import { createCharExtension } from "./observer.ts";\nexport default createCharExtension(' +
        json.dumps({'hookBinary': str(args.hook_binary.resolve()),
                    'eventsFile': str(args.events_file.resolve()),
                    'feedbackDirectory': str((args.feedback_directory or args.events_file.parent / 'pi-feedback').resolve())}, ensure_ascii=False) + ');\n')
    (args.extension_dir / 'package.json').write_text(json.dumps({'name':'char-pi-observer','type':'module','version':VERSION})+'\n')
    for name in LEGACY_FILES:
        (args.extension_dir/name).unlink(missing_ok=True)
    for name in FILES:
        (args.extension_dir / name).chmod(0o600)


if __name__ == '__main__':
    main()
