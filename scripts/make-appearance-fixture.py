#!/usr/bin/env python3
"""Small deterministic SDK capability fixture; defaults to schemaVersion 3 (supports --schema-version 2 for migration tests)."""
import argparse, json, math, struct, sys, wave, zlib
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("output")
parser.add_argument("--schema-version", type=int, choices=[2, 3], default=3)
args = parser.parse_args()

root = Path(args.output).resolve()
root.mkdir(parents=True, exist_ok=True)

def png(name, size, pixel):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    rows = b''.join(b'\0' + bytes(channel for x in range(size) for channel in pixel(x, y)) for y in range(size))
    data = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b'')
    (root / name).write_bytes(data)

for name, color in [('body.png', (250, 218, 130, 255)), ('alternate.png', (128, 201, 239, 255))]:
    png(name, 128, lambda x, y, c=color: c if 20 < x < 108 and 18 < y < 118 else (0, 0, 0, 0))
png('eyes.png', 32, lambda x, y: (35, 40, 70, 255) if (7 < x < 12 or 20 < x < 25) and 8 < y < 24 else (0, 0, 0, 0))
png('head.png', 32, lambda x, y: (230, 105, 142, 255) if (x - 16) ** 2 + (y - 16) ** 2 < 100 else (0, 0, 0, 0))
png('shell.png', 64, lambda x, y: (90, 166, 210, 90) if 26 < math.hypot(x - 32, y - 32) < 31 else (0, 0, 0, 0))
png('cli.png', 32, lambda x, y: (80, 40, 125, 255) if 2 < x < 30 and 2 < y < 30 else (0, 0, 0, 0))
png('icon.png', 128, lambda x, y: (250, 218, 130, 255) if 10 < x < 100 and 20 < y < 110 else (0, 0, 0, 0))

with wave.open(str(root / 'tone.wav'), 'wb') as audio:
    audio.setparams((1, 2, 8000, 0, 'NONE', 'not compressed'))
    audio.writeframes(b''.join(struct.pack('<h', int(1000 * math.sin(i * math.pi / 12))) for i in range(800)))

(root / 'behavior.js').write_text('let visits = 0; function onEvent(event) { visits++; return event.name === "attention" ? [{type:"playClip",value:"celebrate"}] : []; }\n')

clip = lambda file: {'frames': [file, file], 'fps': 12}
clips = {name: clip('body.png') for name in ['idle', 'press', 'return', 'depart', 'arrive', 'edgePeek', 'edgeHide', 'celebrate']}
clips['press']['trackingFrames'] = [{'transform': [1, 0, 0, 1, 0, 0], 'opacity': 1}, {'transform': [1.03, 0, 0, 0.97, -0.015, 0.015], 'opacity': 0.8, 'state': 'blink'}]
region = {'x': 0.2, 'y': 0.2, 'width': 0.6, 'height': 0.6, 'shape': 'rect'}
tracking = {
    'eyes': [{'image': 'eyes.png', 'rect': {'x': 0.25, 'y': 0.35, 'width': 0.5, 'height': 0.2}, 'travelX': 0.06, 'travelY': 0.04, 'clipRegion': {'x': 0.2, 'y': 0.3, 'width': 0.6, 'height': 0.3, 'shape': 'ellipse'}}],
    'head': {'rect': {'x': 0.4, 'y': 0.15, 'width': 0.2, 'height': 0.2}, 'poses': {'center': 'head.png', 'e': 'cli.png'}},
    'states': {'blink': {'head': {'rect': {'x': 0.4, 'y': 0.15, 'width': 0.2, 'height': 0.2}, 'poses': {'center': 'head.png'}}, 'eyes': []}}
}
variants = {'top': {'rotation': 0, 'anchor': {'x': 0.5, 'y': 0.3}, 'clips': {'idle': clip('alternate.png')}}, 'left': {'mirrorX': True}}
behavior_pref = {'click': 'settings', 'bubbleClick': 'visit', 'followFocus': True, 'returnPolicy': 'user', 'collision': 'clamp', 'bubbleDistance': 24, 'edgeInset': 0.2, 'edgeSnapDistance': 50, 'bubbleCapacity': 4, 'bubbleArcDegrees': 120, 'bubbleStartDegrees': 70, 'bubbleClockwise': True}
sounds = {'click': {'files': ['tone.wav'], 'volume': 0.3, 'cooldown': 0}, 'notice': {'file': 'tone.wav'}}
sound_bindings = {'interaction': 'notice', 'issue': 'notice', 'ended': 'notice', 'petClick': 'click'}

if args.schema_version == 2:
    features = {
        'edgeBoundary': {'width': 1.25, 'thickness': 1.2, 'opacity': 0.55, 'glowOpacity': 0.12, 'glowRadius': 4},
        'variants': variants,
        'tracking': tracking,
        'bubbles': {'shell': 'shell.png', 'cliBadge': 'cli.png', 'statusColors': {'running': '#7354AA', 'ended': '#2A8760'}, 'fontName': 'Menlo', 'fontSize': 11, 'hoverColor': '#778899', 'hoverGlow': 0.12, 'hoverAmplitude': 0.12, 'hoverDuration': 1.4, 'shatterDivisions': 4, 'shatterDuration': 0.55, 'shatterTravel': 22, 'orbitDuration': 0.4, 'orbitCurve': 'smooth'},
        'themes': {'day': {'name': 'Day'}, 'night': {'name': 'Night', 'clips': {'idle': clip('alternate.png')}, 'appIcon': 'alternate.png', 'bubbles': {'shell': 'shell.png', 'orbitDuration': 0.35, 'orbitCurve': 'spring'}}},
        'defaultTheme': 'day',
        'sounds': sounds,
        'soundBindings': sound_bindings,
        'bindings': {'hoverEnter': [{'type': 'playClip', 'value': 'celebrate'}]},
        'behavior': behavior_pref,
        'hitRegions': [region],
        'script': 'behavior.js',
        'loopingClips': ['idle']
    }
    manifest = {'schemaVersion': 2, 'id': 'char.sdk-capabilities', 'name': 'SDK capabilities', 'canvasSize': {'width': 128, 'height': 128}, 'anchor': {'x': 0.5, 'y': 0.5}, 'clips': clips, 'appIcon': 'icon.png', 'features': features}
else:
    png('spark.png', 32, lambda x, y: (255, 240, 150, 220) if math.hypot(x - 16, y - 16) < 9 else (0, 0, 0, 0))
    manifest = {
        'schemaVersion': 3,
        'id': 'char.sdk-capabilities',
        'name': 'SDK capabilities',
        'modules': {
            'pet': {
                'canvasSize': {'width': 128, 'height': 128},
                'anchor': {'x': 0.5, 'y': 0.5},
                'clips': clips,
                'loopingClips': ['idle'],
                'variants': variants,
                'tracking': tracking,
                'hitRegions': [region]
            },
            'bubbles': {
                'shell': 'shell.png',
                'overflowShell': 'shell.png',
                'cliBadge': 'cli.png',
                'statusColors': {'running': '#7354AA', 'ended': '#2A8760'},
                'fontName': 'Menlo',
                'fontSize': 11,
                'aging': {'enabled': True, 'maxScale': 1.6, 'duration': 240, 'curve': 'easeOut'}
            },
            'effects': {
                'hoverColor': '#778899',
                'hoverGlow': 0.12,
                'hoverAmplitude': 0.12,
                'hoverDuration': 1.4,
                'shatterDivisions': 4,
                'shatterDuration': 0.55,
                'shatterTravel': 22,
                'orbitDuration': 0.4,
                'orbitCurve': 'smooth',
                'hostIdleMotion': True,
                'edgeBoundary': {'color': '#DDF4FF', 'width': 1.25, 'thickness': 1.2, 'opacity': 0.55, 'glowOpacity': 0.12, 'glowRadius': 4},
                'particles': {
                    'petClick': {'image': 'spark.png', 'mode': 'burst', 'count': 12, 'lifetime': 0.7, 'speed': 55, 'color': '#FFE885'},
                    'edgeAmbient': {'shape': 'spark', 'mode': 'continuous', 'birthRate': 4.0, 'lifetime': 1.0, 'color': '#B8ECFF'}
                }
            },
            'sounds': {
                'sounds': sounds,
                'soundBindings': sound_bindings
            },
            'behavior': {
                'behavior': behavior_pref,
                'bindings': {'hoverEnter': [{'type': 'playClip', 'value': 'celebrate'}]},
                'script': 'behavior.js'
            },
            'icon': {
                'appIcon': 'icon.png'
            }
        },
        'themes': {
            'day': {'name': 'Day'},
            'night': {
                'name': 'Night',
                'pet': {'clips': {'idle': clip('alternate.png')}},
                'bubbles': {'shell': 'shell.png'},
                'effects': {'orbitDuration': 0.35, 'orbitCurve': 'spring'},
                'icon': {'appIcon': 'alternate.png'}
            }
        },
        'defaultTheme': 'day'
    }

(root / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(root)
