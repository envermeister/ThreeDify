#!/usr/bin/env python3
"""Builds the app icons of every platform from threedify-logo.png.

Run in the project root: python3 tool/make_icons.py
Requires rsvg-convert (macOS: brew install librsvg)
"""
import base64
import json
import pathlib
import struct
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOGO = base64.b64encode((ROOT / 'threedify-logo.png').read_bytes()).decode()


def render(size, *, tile=1.0, radius=0.0, logo=0.84, shadow=False, background=True):
    """`tile`: background to canvas ratio, `logo`: logo to background ratio."""
    side = 1024 * tile
    start = (1024 - side) / 2
    drawn = side * logo
    offset = (1024 - drawn) / 2
    rect = (f'<rect x="{start}" y="{start}" width="{side}" height="{side}" '
            f'rx="{side * radius}" fill="url(#g)"'
            + (' filter="url(#s)"' if shadow else '') + '/>') if background else ''
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<defs>
<linearGradient id="g" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E6EBF1"/></linearGradient>
<filter id="s" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="10" stdDeviation="10" flood-opacity="0.3"/></filter>
</defs>
{rect}
<image x="{offset}" y="{offset}" width="{drawn}" height="{drawn}" href="data:image/png;base64,{LOGO}"/>
</svg>'''
    return subprocess.run(
        ['rsvg-convert', '--unlimited', '-w', str(size), '-h', str(size)],
        input=svg.encode(), stdout=subprocess.PIPE, check=True).stdout


def write(path, data):
    path = ROOT / path
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def main():
    # macOS: a rounded square of 824 on a canvas of 1024, as in Apple's template
    for size in (16, 32, 64, 128, 256, 512, 1024):
        write(f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png',
              render(size, tile=824 / 1024, radius=0.2237, shadow=True,
                     logo=0.94 if size <= 32 else 0.88))

    # iOS: the system cuts the corners; there must be no transparency
    icons = pathlib.Path('ios/Runner/Assets.xcassets/AppIcon.appiconset')
    for image in json.loads((ROOT / icons / 'Contents.json').read_text())['images']:
        points = float(image['size'].split('x')[0])
        size = round(points * int(image['scale'][0]))
        write(icons / image['filename'], render(size))

    # Android: a ready-made icon for old versions, a layered one for new versions
    res = 'android/app/src/main/res'
    for name, scale in {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}.items():
        write(f'{res}/mipmap-{name}/ic_launcher.png',
              render(round(48 * scale), tile=0.92, radius=0.2))
        write(f'{res}/mipmap-{name}/ic_launcher_foreground.png',
              render(round(108 * scale), logo=0.62, background=False))
    write(f'{res}/mipmap-anydpi-v26/ic_launcher.xml', b'''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
''')
    write(f'{res}/values/colors.xml', b'''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#F3F5F8</color>
</resources>
''')

    # Windows: several sizes in one file
    sizes = (16, 24, 32, 48, 64, 128, 256)
    images = [render(s, tile=0.96, radius=0.2, logo=0.9) for s in sizes]
    ico = struct.pack('<HHH', 0, 1, len(sizes))
    offset = 6 + 16 * len(sizes)
    for size, data in zip(sizes, images):
        ico += struct.pack('<BBBBHHII', size % 256, size % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    write('windows/runner/resources/app_icon.ico', ico + b''.join(images))


if __name__ == '__main__':
    main()
