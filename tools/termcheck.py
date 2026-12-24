#!/usr/bin/env python3
"""Terminal check: size, scrolling, zoom and link losses, in the real interface,
through a simulated mobile network (tools/badnet.mjs).

Needs what tools/uicheck.py needs, the PC service on 8765, and no Paper Desk
relay already running.   python tools/termcheck.py [--orient portrait] [--out DIR]
It opens one cmd terminal on this PC and closes it at the end.
"""
import argparse, json, os, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import uicheck as U
from PySide6.QtCore import QPoint, Qt, QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQuick import QQuickView
from PySide6.QtTest import QTest

ap = argparse.ArgumentParser()
ap.add_argument("--orient", default="paysage", choices=list(U.SIZES))
ap.add_argument("--out", default=os.path.join(U.DATA, "out"))
a = ap.parse_args()
os.makedirs(a.out, exist_ok=True)
os.environ["QT_SCALE_FACTOR"] = "1"
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
# the tablet has no GPU either: same software renderer
os.environ.setdefault("QT_QUICK_BACKEND", "software")
qapp = QGuiApplication(sys.argv[:1])
warn = []
U.qInstallMessageHandler(lambda m, c, s: warn.append(s) if "7781/ui/" in s or "7781/ui/" in (c.file or "") else None)

net = subprocess.Popen(["node", os.path.join(U.ROOT, "tools", "badnet.mjs")], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
net.stdout.readline()
def line(s):
    net.stdin.write(s + "\n"); net.stdin.flush()
def traffic():
    line("bytes"); return int(net.stdout.readline().split()[1])

start = U.start_relay
def relay_through_badnet():
    r = start(); r.terminate(); r.wait()
    cfg = os.path.join(U.DATA, "config.json")
    c = json.load(open(cfg)); c["routes"] = [{"name": "tailscale", "addr": "127.0.0.1:8766"}]
    json.dump(c, open(cfg, "w"))
    env = dict(os.environ, PAPERDESK_CONFIG=cfg, PAPERDESK_CACHE=os.path.join(U.DATA, "cache"))
    return subprocess.Popen([r.args[0]], env=env)
relay = relay_through_badnet()
time.sleep(0.5)

W, H = U.SIZES[a.orient]
h = os.path.join(U.DATA, f"harness-{os.getpid()}.qml")
open(h, "w", encoding="utf-8").write(U.HARNESS)
view = QQuickView(); view.setResizeMode(QQuickView.SizeRootObjectToView); view.resize(W, H)
bad = 0
def ok(what, cond, extra=""):
    global bad
    bad += not cond
    print(("ok    " if cond else "ÉCHEC ") + what + (f"   [{extra}]" if extra != "" else ""), flush=True)
def until(f, limit=15):
    t = time.time()
    while time.time() - t < limit:
        if f(): return time.time() - t
        U.pump(30)
    return None
app = tv = None
def ev(js, ctx="tv"): return U.qml_eval(app if ctx == "app" else kid, js)
def do(js, ctx="TerminalView"):
    e = U.run_js(view, app, ctx, js)
    if e: ok("JS " + js[:60], False, e)
def shot(n): view.grabWindow().save(os.path.join(a.out, f"term-{a.orient}-{n}.png"))
def shown():
    """Texts of the rows on screen, top to bottom."""
    n = int(ev("list.height / tv.ch"))
    top = int(round(ev("(list.contentY - list.originY) / tv.ch")))
    return [ev(f"tv.rowTextAt({top + i})") for i in range(n)]
def drag(y0, y1, steps=14, x=None):
    x = x or W // 2; worst = 0; pos = []
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, QPoint(x, y0))
    for i in range(1, steps + 1):
        t = time.time()
        QTest.mouseMove(view, QPoint(x, int(y0 + (y1 - y0) * i / steps)), 16)
        view.grabWindow(); worst = max(worst, time.time() - t - 0.016); pos.append(ev("list.contentY"))
    U.pump(120)
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, QPoint(x, y1), 10)
    return worst, len(set(pos))
def numbers(rows): return [int(r.split()[1]) for r in rows if r.startswith("ligne ")]
sid = None
try:
    line("delay 150"); line("rate 60")
    t = time.time()
    view.setSource(QUrl.fromLocalFile(h)); view.show(); U.ENGINE = view.engine()
    until(lambda: view.rootObject() and view.rootObject().property("app"), 10)
    app = view.rootObject().property("app")
    ok("connexion par réseau lent", until(lambda: app.property("online"), 20) is not None, f"{time.time() - t:.1f} s")
    tv = U.find_type(app, "TerminalView"); kid = tv.childItems()[0]

    # ---- opening, size
    do("app.newTerminal({ shell: 'cmd', cwd: 'C:/' })", "app")
    if until(lambda: tv.property("opened"), 8) is None:
        ok("terminal ouvert", False, ev("JSON.stringify({ s: tv.sessionId, a: tv.attachedId, v: tv.visible, known: tv.sizeKnown(), w: grid.width, h: grid.height, cw: tv.cw, px: tv.fontPx, on: app.online, p: Object.keys(app.pending).length })"))
        shot("0-bloque")
        sys.exit(1)      # nothing below can pass
    ok("terminal ouvert", True)
    sid = app.property("openSession")
    ok("taille = écran", until(lambda: ev("tv.cols === tv.viewCols && tv.rows === tv.viewRows"), 6) is not None, f"{ev('tv.cols')}x{ev('tv.rows')}")
    U.pump(800); traffic()
    do("sendText('for /L %i in (1,1,600) do @echo ligne %i du terminal\\r')")
    ok("sortie affichée", until(lambda: any("ligne 600 " in x for x in shown())) is not None)
    U.pump(2500)
    ok("historique préchargé", ev("tv.histCount") >= 60, f"{ev('tv.histCount')} lignes, {traffic() // 1024} Ko reçus")
    ok("direct collé en bas", any("ligne 600 " in x for x in shown()))
    shot("1-direct")

    # ---- scrolling
    y0, y1 = int(H * 0.3), int(H * 0.75)
    before = numbers(shown())
    worst, moves = drag(y0, y1)
    after = numbers(shown())
    ok("le texte suit le doigt", moves >= 10, f"{moves} positions, image la plus lente {worst * 1000:.0f} ms")
    want = round((y1 - y0) / ev("tv.ch"))
    ok("on remonte dans l'historique, sans saut", after and abs(before[0] - after[0] - want) <= 12, f"{before[0]} -> {after[0] if after else '?'} pour {want} lignes de doigt")
    n = numbers(shown()); ok("lignes continues", n == list(range(n[0], n[0] + len(n))))
    U.pump(600)
    for _ in range(9):
        drag(y0, y1, 6); U.pump(200)
    U.pump(900); n = numbers(shown())
    ok("suite chargée en route, sans trou", n and n[0] < 480 and n == list(range(n[0], n[0] + len(n))), f"en haut : ligne {n[0] if n else '?'}, {ev('tv.histCount')} en mémoire")
    shot("2-historique")
    low = numbers(shown())[-1]
    line("delay 900")      # the PC answers late: the place must still be kept
    do("setFont(30)"); U.pump(5500); line("delay 150")
    n = numbers(shown())
    ok("changer la taille garde l'endroit lu", n and abs(n[-1] - low) <= 3, f"en bas : {low} -> {n[-1] if n else '?'}")
    do("setFont(26)"); U.pump(1500)
    keep = shown()[:5]
    subprocess.run(["node", os.path.join(U.ROOT, "pc", "test", "send.cjs"), "session.input", json.dumps({"id": sid, "data": "echo nouvelle sortie\r"})], capture_output=True)
    U.pump(2600)
    ok("une nouvelle sortie ne déplace pas la lecture", shown()[:5] == keep)
    do("sendText('rem')"); U.pump(700)
    ok("taper ramène au direct", ev("tv.follow") and any("nouvelle sortie" in x for x in shown()))

    # ---- floating keys
    pad = U.find_type(app, "KeyPad")
    def tap(label, ms=60):
        def walk(i):
            for c in i.childItems():
                yield c
                yield from walk(c)
        box = next(c for c in walk(pad) if c.property("text") == label and c.isVisible())
        p = box.mapToScene(box.boundingRect().center()).toPoint()
        QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, p); U.pump(ms); QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, p); U.pump(80)
    do("keyPad.open = true"); U.pump(200); shot("7-touches")
    U.pump(300); before = ev("tv.rowTextAt(tv.liveAt + tv.cursor[1])")
    tap("/"); tap("@"); U.pump(900)
    ok("clavier flottant : touche simple", ev("tv.rowTextAt(tv.liveAt + tv.cursor[1])").rstrip().endswith("/@"))
    do("sendText('abcdefghijklmnop')"); U.pump(900); x0 = ev("tv.cursor[0]")
    tap("←", 1300); U.pump(900); x1 = ev("tv.cursor[0]")
    ok("maintenir une flèche la répète", x0 - x1 >= 5, f"{x0 - x1} déplacements en 1,3 s")
    tap("Ctrl"); one = ev("keyPad.mod.ctrl"); tap("Ctrl"); tap("Ctrl", 700); two = ev("keyPad.mod.ctrl"); tap("Ctrl")
    ok("Ctrl : armé, puis verrouillé par appui long", one == 1 and two == 2 and ev("keyPad.mod.ctrl") == 0)
    tap("Ctrl"); QTest.keyClick(view, Qt.Key_C); U.pump(1200)
    ok("Ctrl du panneau + C du clavier = Ctrl+C", ev("tv.rowTextAt(tv.liveAt + tv.cursor[1])").strip().endswith(">") and ev("keyPad.mod.ctrl") == 0)
    inside = ev("keyPad.x >= 0 && keyPad.x + keyPad.width <= grid.width && keyPad.y >= 0 && keyPad.y + keyPad.height <= grid.height")
    ok("le panneau tient dans l'écran", inside)
    do("keyPad.open = false; sendText('rem')"); U.pump(700)

    # ---- zoom
    c0 = ev("tv.cols"); t = time.time()
    for _ in range(3): do("fontBigger()"); U.pump(60)
    local = (time.time() - t) * 1000
    d = until(lambda: ev("tv.cols === tv.viewCols && tv.rows === tv.viewRows && !tv.adapting"), 8)
    ok("zoom : le terminal se réadapte", d is not None and ev("tv.cols") < c0, f"{c0} -> {ev('tv.cols')} colonnes, texte grossi en {local:.0f} ms, adapté en {(d or 0):.1f} s")
    shot("3-zoom")
    for _ in range(3): do("fontSmaller()")
    until(lambda: ev("tv.cols") == c0, 8)

    # ---- link lost
    line("cut")
    ok("coupure annoncée", until(lambda: not app.property("online"), 5) is not None, "")
    U.pump(2500); shot("4-coupure"); line("ok")
    d = until(lambda: app.property("online"), 12)
    ok("aucun jeton affiché", json.load(open(os.path.join(U.DATA, "config.json")))["token"] not in str(app.property("linkError")))
    ok("reprise après coupure", d is not None, f"{(d or 0):.1f} s")
    U.pump(1200)
    do("sendText('\\recho apres coupure\\r')")
    ok("terminal vivant après coupure", until(lambda: any(x.startswith("apres coupure") for x in shown()), 6) is not None, "" if any(x.startswith("apres coupure") for x in shown()) else ev("JSON.stringify({ a: tv.attachedId, s: tv.sessionId, on: app.online, last: tv.rowTextAt(tv.liveAt + tv.cursor[1]), f: tv.follow, m: list.moving, stale: tv.stale })"))
    line("freeze")
    ok("gel signalé", until(lambda: app.property("linkSlow"), 14) is not None)
    shot("5-gel"); line("ok")
    ok("fin du gel sans reconnexion", until(lambda: app.property("online") and not app.property("linkSlow"), 8) is not None)

    # ---- a wide terminal opened on the PC (made up: 230 columns)
    rows = [[[0, "─" * 230, "", "", 0]], [[0, "Une phrase longue du PC. " * 9, "", "", 0]], [[0, "> ", "", "", 1]]]
    do("app.sessions = app.sessions.concat([{ id: 'pc-1', kind: 'pc', name: 'Claude du PC', shell: 'Windows Terminal', status: 'idle' }]); app.openSession = 'pc-1'", "app")
    do("applyScreen(" + json.dumps({"id": "pc-1", "cols": 230, "rows": 40, "full": True, "cur": [2, 2, 1], "lines": [[i, r] for i, r in enumerate(rows)]}) + ")")
    U.pump(300)
    ok("terminal large du PC : lignes repliées, texte lisible", ev("tv.folded") and ev("tv.fontPx") >= 20 and ev("tv.live.length") > 3, f"{ev('tv.fontPx')} px, {ev('tv.live.length')} lignes")
    shot("6-pc-large")

    # ---- one opened on the PC, taller than the tablet, whose history the PC cannot give
    do("app.openSession = ''", "app"); U.pump(900)
    line("freeze")      # the service does not know this made-up terminal: keep its refusal away
    do("app.sessions = app.sessions.concat([{ id: 'pc-2', kind: 'pc', name: 'Haut', shell: 'Windows Terminal', status: 'idle' }]); app.openSession = 'pc-2'", "app")
    do("applyScreen(" + json.dumps({"id": "pc-2", "cols": 102, "rows": 120, "full": True, "cur": [2, 119, 1], "lines": [[i, [[0, f"ligne {i}", "", "", 0]]] for i in range(120)]}) + ")")
    do("histAsked = true"); U.pump(400)
    y = H // 2; bottom = ev("list.contentY")
    worst, moves = drag(y, y + 500)
    ok("terminal du PC : l'écran reçu suit le doigt", moves >= 10 and ev("list.contentY") < bottom - 300, f"{moves} positions, {worst * 1000:.0f} ms au pire")
    U.pump(900)
    ok("terminal du PC : rien envoyé au PC pour cela", ev("tv.wheelLeft") == 0 and not ev("wheelTimer.running"))
    do("list.contentY = list.originY"); U.pump(100)
    drag(y - 300, y + 500)
    ok("terminal du PC : tirer au-delà du bord demande la suite", ev("tv.wheelLeft") != 0 or ev("wheelTimer.running"), ev("tv.wheelLeft"))
    U.pump(900); shot("8-pc-haut"); line("ok")
    for w in dict.fromkeys(warn): ok("avertissement Qt", False, w[-170:])
finally:
    if sid:
        subprocess.run(["node", os.path.join(U.ROOT, "pc", "test", "send.cjs"), "session.kill", json.dumps({"id": sid})], capture_output=True)
    relay.terminate(); net.terminate(); os.remove(h)
print(f"\n{bad} échec(s)")
sys.exit(1 if bad else 0)
