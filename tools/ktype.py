#!/usr/bin/env python3
"""Type on the tablet as if on the Type Folio (writes key events to the
keyboard input device).   tools/ktype.py "git status" [--enter]   |  --key UP"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rminput import ev, SYN, send, EV_KEY  # noqa: E402
KB = "/dev/input/event4"
CODES = {c: k for k, c in enumerate("1234567890", 2)}
CODES.update({c: k for c, k in zip("qwertyuiop", range(16, 26))})
CODES.update({c: k for c, k in zip("asdfghjkl", range(30, 39))})
CODES.update({c: k for c, k in zip("zxcvbnm", range(44, 51))})
CODES.update({" ": 57, "-": 12, "=": 13, ".": 52, "/": 53, ",": 51, ";": 39, "'": 40, "\n": 28})
SHIFTED = {"_": 12, "+": 13, ">": 52, "?": 53, "!": 2, "@": 3, "#": 4, "$": 5, "%": 6, ":": 39, '"': 40}
NAMED = {"UP": 103, "DOWN": 108, "LEFT": 105, "RIGHT": 106, "ENTER": 28, "TAB": 15, "ESC": 1, "BACKSPACE": 14}
SHIFT, CTRL = 42, 29
# the reMarkable Type Folio sold in France is AZERTY (xochitl maps keycodes)
if os.environ.get("RM_LAYOUT", "azerty") == "azerty":
    CODES.update({"a": 16, "q": 30, "z": 17, "w": 44, "m": 39, " ": 57,
                  "é": 3, "è": 8, "ç": 10, "à": 11})   # unshifted number row

def press(code, mods=()):
    f = []
    for m in mods: f.append(ev(EV_KEY, m, 1) + SYN)
    f.append(ev(EV_KEY, code, 1) + SYN)
    f.append(ev(EV_KEY, code, 0) + SYN)
    for m in mods: f.append(ev(EV_KEY, m, 0) + SYN)
    return f

frames = []
args = sys.argv[1:]
if args and args[0] == "--key":
    for k in args[1:]:
        if k.startswith("CTRL+"): frames += press(CODES[k[5:].lower()], (CTRL,))
        else: frames += press(NAMED[k])
else:
    for ch in args[0]:
        if ch in CODES: frames += press(CODES[ch])
        elif ch.lower() in CODES: frames += press(CODES[ch.lower()], (SHIFT,))
        elif ch in SHIFTED: frames += press(SHIFTED[ch], (SHIFT,))
    if "--enter" in args: frames += press(28)
send(KB, frames, 0.01)
