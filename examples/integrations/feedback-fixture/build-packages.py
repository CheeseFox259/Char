#!/usr/bin/env python3
"""Build clearly labelled manual Char UI fixtures, never native Agent integrations."""
import json
from pathlib import Path
import struct
import zlib

root = Path(__file__).resolve().parent
source = (root / 'adapter.py').read_bytes()
# Original test symbol: a white pixel T on a blue square, not a client logo.
rows = []
for y in range(64):
    row = bytearray([0])
    for x in range(64):
        letter = (14 <= x < 50 and 14 <= y < 23) or (27 <= x < 37 and 23 <= y < 51)
        row.extend((255, 255, 255, 255) if letter else (42, 91, 171, 255))
    rows.append(row)
def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
icon = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 64, 64, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(b''.join(rows))) + chunk(b'IEND', b'')
for slug, name, kind, result in [
    ('approval', 'Char 测试·审批', 'approval', 'accepted'),
    ('questionnaire', 'Char 测试·问卷', 'questionnaire', 'accepted'),
    ('short-reply', 'Char 测试·短回复', 'shortReply', 'accepted'),
    ('unknown', 'Char 测试·结果未知', 'approval', 'unknown'),
    ('expired', 'Char 测试·提交过期', 'approval', 'expired'),
]:
    package = root / 'packages' / (slug + '.charintegration')
    package.mkdir(parents=True, exist_ok=True)
    identity = 'char.feedback.test.' + slug
    manifest = dict(schemaVersion=3, id=identity, name=name, bundleIdentifier='dev.warp.WarpOss', version='1.0.0',
        clientInterface='application', workEnd=identity, icon='icon.png',
        adapter=dict(protocolVersion=1, runtime='python3', entrypoint='adapter.py', capabilities=['monitor', 'feedback'],
                     configuration=dict(kind=kind, result=result)))
    (package / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
    (package / 'adapter.py').write_bytes(source)
    (package / 'icon.png').write_bytes(icon)
    print(package)
