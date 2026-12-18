#!/usr/bin/env python3
"""Tap in LANDSCAPE coordinates (2160 x 1620, as tools/lshot.sh shows the screen
when the Type Folio holds the tablet sideways).   tools/ltap.py X Y  |  X1 Y1 X2 Y2 [ms]"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rminput import TOUCH_DEV, send, touch_frames  # noqa: E402

def raw(x, y):  # landscape (rotated CCW) -> raw portrait screenshot pixels
    return 1619 - y, x

n = [int(a) for a in sys.argv[1:]]
if len(n) == 2:
    p = raw(*n); pts, ms = [p, p], 60
else:
    a, b = raw(n[0], n[1]), raw(n[2], n[3]); ms = n[4] if len(n) > 4 else 300
    pts = [(a[0] + (b[0] - a[0]) * i / 12, a[1] + (b[1] - a[1]) * i / 12) for i in range(13)]
send(TOUCH_DEV, touch_frames(pts), ms / 1000 / len(pts))
