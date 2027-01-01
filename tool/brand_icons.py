#!/usr/bin/env python3
"""Writes the Android icons. The same shape as lib/widgets/brand.dart: change both together."""
import math
from pathlib import Path

RES = Path(__file__).parent.parent / 'android/app/src/main/res/drawable'
NOTE = '<!-- Written by tool/brand_icons.py -->\n'


def outline(cx, cy, radius, teeth=0, amp=0.0, steps=288):
    points = []
    for i in range(steps):
        a = 2 * math.pi * i / steps
        off = abs((math.degrees(a) - 45 + 180) % 360 - 180)
        r = radius * (1 + .34 * max(0, 1 - off / 62) ** 2.1
                      + amp * math.cos((a - math.pi / 4) * teeth) * (1 - math.exp(-(off / 5) ** 2)))
        points.append(f'{cx + r * math.cos(a):.2f},{cy - r * math.sin(a):.2f}')
    return 'M' + 'L'.join(points) + 'Z'


def veins(cx, cy, radius):
    def at(along, side=0.0):
        k = radius * math.sqrt(.5)
        return f'{cx + (along + side) * k:.2f},{cy + (side - along) * k:.2f}'
    d = f'M{at(-.86)}L{at(.98)}'
    for t, l in ((-.48, .46), (-.06, .5), (.36, .36)):
        for side in (1, -1):
            d += f'M{at(t)}Q{at(t + l * .42, side * l * .45)} {at(t + l * .98, side * l * .92)}'
    return d


def fill(color, path):
    return f'    <path android:fillColor="{color}" android:pathData="{path}" />\n'


def line(color, width, path):
    return (f'    <path android:strokeColor="{color}" android:strokeWidth="{width:.2f}" android:strokeLineCap="round"'
            f' android:strokeLineJoin="round" android:pathData="{path}" />\n')


def coin(cx, cy, r):
    return (fill('#D8A548', outline(cx, cy, r, 36, .035)) + fill('#F0CF87', outline(cx, cy, r * .885))
            + fill('#3C7D67', outline(cx, cy, r * .84)))


def colored(cx, cy, r):
    return coin(cx, cy, r) + line('#F3F7F1', r * .085, veins(cx, cy, r * .76))


def plus(cx, cy, r):
    return coin(cx, cy, r) + line('#F3F7F1', r * .185, f'M{cx - r * .426:.2f},{cy}H{cx + r * .426:.2f}M{cx},{cy - r * .426:.2f}V{cy + r * .426:.2f}')


def lines(cx, cy, r):
    return line('#FFFFFF', r * .17, outline(cx, cy, r)) + line('#FFFFFF', r * .14, veins(cx, cy, r * .66))


def write(name, size, view, body, tint=''):
    (RES / f'{name}.xml').write_text(
        f'<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="{size}dp"'
        f' android:height="{size}dp"\n    {tint}android:viewportWidth="{view}" android:viewportHeight="{view}">\n'
        f'    {NOTE}{body}</vector>\n')


# The tip reaches further than the coin, so the coin sits a little down and left of the middle.
write('ic_launcher_foreground', 108, 108, colored(50.5, 57.5, 27))
write('ic_launcher_mono', 108, 108, lines(50.5, 57.5, 26))
write('ic_mark', 18, 24, colored(11.6, 12.4, 10.8))
write('ic_add', 64, 24, plus(11.6, 12.4, 10.8))
write('ic_notification', 24, 24, lines(11.6, 12.4, 10), 'android:tint="#3C7D67" ')
