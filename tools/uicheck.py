#!/usr/bin/env python3
"""Paper Desk interface check, on the PC, without the tablet.

Runs the real interface (tablet/app/ui, served by the tablet's own Go relay
built for Windows) against the real PC service, in the tablet's two
orientations, walks through every page and sheet in several states, and:

  - saves a screenshot of each state (out/<orientation>/<state>.png)
  - reports what a person would see as broken:
      COUPÉ    a text or button partly hidden by a clipping container
      HORS     a text or button outside the screen (in a direction that does not scroll)
      DÉBORDE  a text or button sticking out of its frame (card, bar, sheet)
      SCROLL   a scrollable view that does not move when swiped
  - exits with status 1 if anything is reported.

Usage:   python tools/uicheck.py [--out DIR] [--only NAME,...] [--no-scroll]
Needs:   PySide6 + PySide6-Addons (pip), Go, and the PC service running.
Why:     tests made by hand on the tablet only covered the states we thought
         of, in one orientation. This walks all of them, every time.
"""
import argparse
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

from PySide6.QtCore import qInstallMessageHandler, QObject, QPoint, QPointF, QRectF, Qt, QTimer, QUrl
from PySide6.QtGui import QFont, QFontDatabase, QGuiApplication
from PySide6.QtQml import QQmlContext, QQmlEngine, QQmlExpression
from PySide6.QtQuick import QQuickItem, QQuickView
from PySide6.QtTest import QTest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(os.environ.get("LOCALAPPDATA", tempfile.gettempdir()), "PaperDesk", "uicheck")
HOME = os.path.expanduser("~").replace("\\", "/")
ROOT_SLASH = ROOT.replace("\\", "/")
UI = os.path.join(ROOT, "tablet", "app", "ui")
SIZES = {"paysage": (2160, 1620), "portrait": (1620, 2160)}

# ----------------------------------------------------------------- states
# Each state: (name, [(context, js), ...]). context "app" = Main.qml; any other
# name = the first object whose QML type starts with it (its ids are usable).
STATES = [
    ("terminaux", [("app", "app.go('sessions')")]),
    ("terminaux-menu", [("app", "app.go('sessions')"), ("SessionsPage", "menu.target = app.sessions[0] || {}; menu.open()")]),
    ("terminaux-fermer", [("app", "app.go('sessions')"), ("SessionsPage", "closeSheet.openFor(app.sessions[0] || {name:'Test', kind:'pc', shell:'Windows Terminal'})")]),
    ("nouveau-terminal", [("app", "app.go('sessions')"), ("SessionsPage", "newSheet.openIt('')")]),
    ("nouveau-terminal-dossier", [("app", "app.go('sessions')"), ("SessionsPage", f"newSheet.openIt('{HOME}')")]),
    ("projets", [("app", "app.go('projects')")]),
    ("choisir-dossier", [("app", "app.go('projects'); app.pickFolder('', \"C'est mon projet\", null)")]),
    ("choisir-dossier-perso", [("app", f"app.pickFolder('{HOME}', \"C'est mon projet\", null)")]),
    ("fichiers-perso", [("app", f"app.openFiles('{HOME}')")]),
    ("fichiers-selection-1", [("app", f"app.openFiles('{HOME}')"), ("FilesPage", "page.clearSel(); page.toggle(U.join(page.listing.path, page.listing.entries[0].n))")]),
    ("fichiers-selection-3", [("app", f"app.openFiles('{HOME}')"), ("FilesPage", "page.clearSel(); for (var i = 0; i < 3; i++) page.toggle(U.join(page.listing.path, page.listing.entries[i].n))")]),
    ("fichiers-presse-papiers", [("app", f"app.openFiles('{HOME}')"), ("FilesPage", "page.clearSel(); page.clipboard = { op: 'copy', paths: ['a', 'b'] }")]),
    ("fichiers-menu-dossier", [("app", f"app.openFiles('{HOME}')"), ("FilesPage", "page.clipboard = null; folderMenu.open()")]),
    ("recus", [("app", "app.go('inbox')")]),
    ("recus-pdf", [("app", "app.go('inbox')"), ("InboxPage", "var it = app.inbox.filter(function (x) { return x.kind === 'pdf' })[0]; if (it) page.openItem(it)")]),
    ("recus-image", [("app", "app.go('inbox')"), ("InboxPage", "var it = app.inbox.filter(function (x) { return x.kind === 'image' })[0]; if (it) page.openItem(it)")]),
    ("visionneuse-texte", [("app", f"app.openViewer({{ kind: 'markdown', path: '{ROOT_SLASH}/README.md', title: 'README.md' }})")]),
    ("visionneuse-vers-terminal", [("app", f"app.openViewer({{ kind: 'markdown', path: '{ROOT_SLASH}/README.md', title: 'README.md' }})"), ("Viewer", "toTerm.openIt('git status')")]),
    # Choosing a terminal from the viewer must show that terminal (it opened
    # hidden behind the viewer). Only opens it: nothing is pasted.
    ("visionneuse-puis-terminal", [("app", f"app.openViewer({{ kind: 'markdown', path: '{ROOT_SLASH}/README.md', title: 'README.md' }})"),
                                   ("app", "var s = app.sessions.filter(function (x) { return x.status !== 'exited' })[0]; if (!s) throw new Error('ouvrez un terminal avant ce test'); app.openTerminal(s.id); if (viewer.visible) throw new Error('la visionneuse cache le terminal ouvert')")]),
    ("presse-papiers-vers-terminal", [("app", "app.go('clip')"), ("ClipboardPage", "target.openIt('npm run dev')")]),
    ("git", [("app", f"app.openGit('{ROOT_SLASH}')")]),
    ("git-diff", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "if (page.st && page.st.files.length) page.show(page.st.files[0], '')")]),
    ("git-en-cours", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "page.shown = null; page.doing = 'push'; page.doingText = 'Writing objects: 42% (21/50)'; page.doingPct = 42")]),
    ("git-historique", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "page.doing = ''; page.shown = null; page.tab = 'history'; page.commit = null; page.loadHistory(true)")]),
    ("git-commit", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "page.tab = 'history'; page.openCommit('a07a5a6')")]),
    ("git-branches", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "page.tab = 'changes'; page.shown = null; branchSheet.openIt()")]),
    ("git-depots", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "repoSheet.openIt()")]),
    ("git-menu", [("app", f"app.openGit('{ROOT_SLASH}')"), ("GitPage", "moreSheet.open()")]),
    ("choisir-dossier-attente", [("app", "app.pickFolder('', 'Ouvrir ici', null)"), ("FolderPicker", "loading = true; error = ''")]),
    ("choisir-dossier-echec", [("app", "app.pickFolder('', 'Ouvrir ici', null)"), ("FolderPicker", "loading = false; error = 'délai dépassé'")]),
    ("presse-papiers", [("app", "app.go('clip')")]),
    ("pc", [("app", "app.go('pc')")]),
    ("pc-maj", [("app", "app.go('pc')"), ("PcPage", "updSheet.openIt(); updSheet.found = { news: ['Terminal fluide', 'Page Git'], changes: [], restart: true }")]),
    ("pc-maj-en-cours", [("app", "app.go('pc'); app.upd = { state: 'run', text: 'Compilation de l’assistant console…' }")]),
    ("terminal-pc", [("app", "var s = app.sessions.filter(function (x) { return x.kind === 'pc' })[0]; if (s) app.openTerminal(s.id)")]),
    ("terminal-pc-options", [("app", "var s = app.sessions.filter(function (x) { return x.kind === 'pc' })[0]; if (s) app.openTerminal(s.id)"), ("TerminalView", "menuSheet.open()")]),
]


def log(*a):
    print(*a, flush=True)


# ----------------------------------------------------------------- setup
def ensure_fonts():
    d = os.path.join(DATA, "fonts")
    os.makedirs(d, exist_ok=True)
    f = os.path.join(d, "NotoSans.ttf")
    if not os.path.exists(f):
        subprocess.run(["scp", "-q", "-o", "ConnectTimeout=3", "-o", "BatchMode=yes", "rmpp:/usr/share/fonts/ttf/noto/NotoSans-VariableFont_wdth,wght.ttf", f], check=False)
    return f if os.path.exists(f) else None


def start_relay():
    exe = os.path.join(ROOT, "tablet", "app", "backend", "uicheck-relay.exe")
    env = dict(os.environ, PATH=os.path.join(os.path.expanduser("~"), "tools", "go", "bin") + os.pathsep + os.environ["PATH"])
    go = shutil.which("go", path=env["PATH"])
    if not go:
        sys.exit("Go introuvable (winget install GoLang.Go)")
    subprocess.run([go, "build", "-o", exe, "."], cwd=os.path.join(ROOT, "tablet", "backend"), env=env, check=True)
    token = subprocess.run(["node", os.path.join(ROOT, "pc", "bin", "paper.js"), "token"], capture_output=True, text=True, check=True).stdout.strip()
    os.makedirs(DATA, exist_ok=True)
    cfg = os.path.join(DATA, "config.json")
    with open(cfg, "w") as fh:
        json.dump({"name": "uicheck", "token": token, "routes": [{"name": "local", "addr": "127.0.0.1:8765"}]}, fh)
    env.update(PAPERDESK_CONFIG=cfg, PAPERDESK_CACHE=os.path.join(DATA, "cache"))
    return subprocess.Popen([exe], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


HARNESS = """
import QtQuick
Item {
    id: root
    property alias app: loader.item
    Loader { id: loader; anchors.fill: parent; focus: true
             source: "http://127.0.0.1:7781/ui/" + Date.now() + "/Main.qml"
             onLoaded: item.forceActiveFocus() }
}
"""


# ----------------------------------------------------------------- helpers
def pump(ms):
    end = time.time() + ms / 1000
    while time.time() < end:
        QGuiApplication.processEvents()
        time.sleep(0.01)


def type_name(o):
    return o.metaObject().className()


def all_items(item):
    out = [item]
    for c in item.childItems():
        out += all_items(c)
    return out


def find_type(app, prefix):
    for it in all_items(app):
        if type_name(it).startswith(prefix + "_QMLTYPE") or type_name(it).startswith(prefix + "_QML_"):
            return it
    return None


def run_js(view, app, ctx_name, js):
    obj = app if ctx_name == "app" else find_type(app, ctx_name)
    if obj is None:
        return f"contexte {ctx_name} introuvable"
    # The root of a component declared inline (TerminalView in Main.qml) has
    # the outer file's context; its own ids live in its children's context.
    kids = obj.childItems() if ctx_name != "app" else []
    ctx = QQmlEngine.contextForObject(kids[0]) if kids else QQmlEngine.contextForObject(obj)
    e = QQmlExpression(ctx, obj, js)
    e.evaluate()
    if e.hasError():
        return e.error().toString()
    return None


def label(it):
    for p in ("text", "label", "title"):
        v = it.property(p)
        if isinstance(v, str) and v.strip():
            return v.strip().replace("\n", " ")[:50]
    return ""


def is_scroll(it):
    return it.inherits("QQuickFlickable")


def scroll_axes(fl):
    """Which axes a Flickable really scrolls: (horizontal, vertical)."""
    w, h = fl.width(), fl.height()
    cw, ch = fl.property("contentWidth"), fl.property("contentHeight")
    horiz = cw is not None and cw > w + 1
    vert = ch is not None and ch > h + 1 or fl.inherits("QQuickListView")
    return horiz, vert


def painted_rect(it):
    r = it.mapRectToScene(QRectF(0, 0, it.width(), it.height()))
    if it.inherits("QQuickText") and qml_eval(it, "elide") == 0:
        # A text draws past its own box when it cannot wrap: no wrap mode, or
        # a line that cannot be broken (a Markdown code block, a long word).
        cw = it.property("contentWidth") or 0
        if cw > it.width() + 1:
            r.setWidth(r.width() + cw - it.width())
    return r


ENGINE = None
WARNINGS = []


def qml_eval(obj, expr):
    """Read a QML expression on obj (for grouped properties PySide cannot convert)."""
    ctx = QQmlEngine.contextForObject(obj) or ENGINE.rootContext()
    e = QQmlExpression(ctx, obj, expr)
    v = e.evaluate()
    if isinstance(v, tuple):  # PySide returns (value, isUndefined)
        v = None if v[1] else v[0]
    return None if e.hasError() else v


def is_box(it):
    """A frame the eye sees: a filled or bordered rectangle smaller than the window."""
    if not it.inherits("QQuickRectangle"):
        return False
    bw = qml_eval(it, "border.width") or 0
    col = it.property("color")
    filled = col is not None and col.alpha() > 0 and col.name() != "#ffffff"
    return bool(bw and bw > 0) or filled


def check(app, W, H):
    """Walk the visible tree, return a list of problems (kind, where, label)."""
    problems = []
    leaves = []
    win = QRectF(0, 0, W, H)

    def visit(it, clip, free_x, free_y, box):
        if not it.isVisible() or it.opacity() == 0 or it.width() <= 0 or it.height() <= 0:
            return
        if it.objectName() == "clipped-by-design":  # e.g. a terminal taller than the screen shows its bottom
            return
        tn = type_name(it)
        leaf = it.inherits("QQuickText") and label(it) or tn.startswith("Btn_")
        if it.objectName() == "floating-ok":
            return  # a floating control whose overlap is accounted for (see Pager.qml)
        if leaf:
            r = painted_rect(it)
            name = label(it) or tn.split("_")[0]
            vis = r.intersected(clip)
            if vis.width() > 2 and vis.height() > 2:
                leaves.append((vis, it, name))
            # clipped or off screen, on an axis that does not scroll
            def out(a, b):  # how much of r goes beyond rect b (per side)
                return (b.left() - r.left(), r.right() - b.right(), b.top() - r.top(), r.bottom() - b.bottom())
            l, rr, t, bt = out(r, clip)
            hx = (l > 3 or rr > 3) and not free_x
            hy = (t > 3 or bt > 3) and not free_y
            fully_out = r.right() <= clip.left() or r.left() >= clip.right() or r.bottom() <= clip.top() or r.top() >= clip.bottom()
            if hx or hy:
                kind = "HORS" if (fully_out or clip == win) else "COUPÉ"
                problems.append((kind, f"{int(r.x())},{int(r.y())} {int(r.width())}x{int(r.height())}", name))
            elif box is not None and not fully_out:
                l, rr, t, bt = out(r, box)
                if l > 3 or rr > 3 or t > 3 or bt > 3:
                    problems.append(("DÉBORDE", f"{int(r.x())},{int(r.y())} {int(r.width())}x{int(r.height())}", name))
            if tn.startswith("Btn_"):
                return  # a button's inside is its own business
        nclip, nfx, nfy, nbox = clip, free_x, free_y, box
        if is_scroll(it):
            hx, vy = scroll_axes(it)
            nfx, nfy = free_x or hx, free_y or vy
        if it.clip() or is_scroll(it):
            nclip = clip.intersected(it.mapRectToScene(QRectF(0, 0, it.width(), it.height())))
        if is_box(it):
            br = it.mapRectToScene(QRectF(0, 0, it.width(), it.height()))
            if br.width() < W - 2 or br.height() < H - 2:
                nbox = br
            if is_scroll(it.parentItem()) if it.parentItem() else False:
                nbox = None
        for c in it.childItems():
            visit(c, nclip, nfx, nfy, None if is_scroll(it) else nbox)

    visit(app, win, False, False, None)
    # Two visible texts or buttons on top of each other. With a sheet open,
    # what is behind it is meant to be covered: only look inside the sheet.
    sheets = [x for x in all_items(app) if x.isVisible() and x.property("panelWidth") is not None]
    if os.environ.get("UICHECK_DEBUG"):
        log("   sheets:", [type_name(x) for x in sheets], "full:", [(type_name(c), c.z(), c.width(), c.height()) for c in app.childItems() if c.isVisible()])
    if sheets:
        top = sheets[-1]
        leaves = [l for l in leaves if top.isAncestorOf(l[1])]
    else:
        # A full-screen layer (viewer, open terminal) hides what is under it.
        full = [c for c in app.childItems() if c.isVisible() and c.width() >= W * 0.95 and c.height() >= H * 0.95]
        if app.width() != W or app.height() != H:
            problems.append(("BANC", "", f"l'interface fait {int(app.width())}x{int(app.height())} au lieu de {W}x{H}"))
        if full:
            top = sorted(enumerate(full), key=lambda x: (x[1].z(), x[0]))[-1][1]
            leaves = [l for l in leaves if top.isAncestorOf(l[1]) or l[1] is top]
    for i in range(len(leaves)):
        ri, a_, na = leaves[i]
        for j in range(i + 1, len(leaves)):
            rj, b_, nb = leaves[j]
            inter = ri.intersected(rj)
            if inter.width() > 6 and inter.height() > 6 and not a_.isAncestorOf(b_) and not b_.isAncestorOf(a_):
                problems.append(("CHEVAUCHE", f"{int(inter.x())},{int(inter.y())} {int(inter.width())}x{int(inter.height())}", f"{na} / {nb}"))
    # de-duplicate
    seen, out = set(), []
    for p in problems:
        if p not in seen:
            seen.add(p)
            out.append(p)
    return out


def scroll_test(view, app):
    """Swipe up on every visible view that has more to show; report those that do not move."""
    bad = []
    # With a sheet open, a swipe lands on the sheet: only test what is in it.
    sheets = [x for x in all_items(app) if x.isVisible() and x.property("panelWidth") is not None]
    scope = all_items(sheets[-1]) if sheets else all_items(app)
    for fl in [x for x in scope if is_scroll(x)]:
        try:
            r = scroll_one(view, fl)
        except RuntimeError:  # the view was rebuilt during the swipe
            continue
        if r:
            bad.append(r)
    return bad


def scroll_one(view, fl):
    if True:
        if not is_scroll(fl) or not fl.isVisible() or not fl.property("interactive"):
            return None
        _, vert = scroll_axes(fl)
        ch, h = fl.property("contentHeight"), fl.height()
        if not vert or ch is None or ch <= h + 20 or h < 200:
            return None
        r = fl.mapRectToScene(QRectF(0, 0, fl.width(), h))
        # skip views hidden behind a sheet: only test what is on top at the swipe point
        x, y0, y1 = int(r.center().x()), int(r.top() + h * 0.75), int(r.top() + h * 0.25)
        before = fl.property("contentY")
        if before >= (fl.property("originY") or 0) + ch - h - 5:   # already at the end, like a terminal
            y0, y1 = y1, y0
        QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, QPoint(x, y0))
        for i in range(1, 13):
            QTest.mouseMove(view, QPoint(x, int(y0 + (y1 - y0) * i / 12)), 15)
        QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, QPoint(x, y1), 15)
        pump(400)
        after = fl.property("contentY")
        if abs(after - before) < 5:
            return ("SCROLL", f"{int(r.x())},{int(r.y())} {int(r.width())}x{int(h)}", f"{type_name(fl).split('_')[0]} ne défile pas (contenu {int(ch)} px pour {int(h)})")
        fl.setProperty("contentY", before)
        return None


# ----------------------------------------------------------------- main
# Words older JavaScript reserved. The PC's Qt accepts some as names, the
# tablet's refused a Pager property called "long" and the whole page failed.
RESERVED = set("""abstract boolean byte char class const double enum export extends
final float goto implements import int interface let long native package private
protected public short static super synchronized throws transient volatile yield
await""".split())


def item_members():
    """Names every QML Item already has (properties, their change signals,
    methods), read from Qt itself rather than from a list kept by hand."""
    mo = QQuickItem.staticMetaObject
    names = set()
    for i in range(mo.propertyCount()):
        n = mo.property(i).name()
        names.update((n, n + "Changed"))
    for i in range(mo.methodCount()):
        names.add(bytes(mo.method(i).name()).decode())
    return names


def static_collisions():
    """A component that declares a property, signal or function named like a
    built-in Item member silently replaces it (a "data" property broke pages,
    a "clipChanged" signal another). Every file, every declaration."""
    import re
    taken = item_members()
    decl = re.compile(r"^\s*(?:readonly\s+|default\s+|required\s+)*(?:property\s+[\w<>.]+\s+(\w+)|signal\s+(\w+)|function\s+(\w+))")
    out = []
    for f in sorted(os.listdir(UI)):
        if not f.endswith(".qml"):
            continue
        for no, line in enumerate(io.open(os.path.join(UI, f), encoding="utf-8"), 1):
            m = decl.match(line)
            name = m and (m.group(1) or m.group(2) or m.group(3))
            if name and name in taken:
                out.append(("NOM", f"{f}:{no}", f"« {name} » existe déjà sur tout Item"))
            elif name and name in RESERVED:
                out.append(("NOM", f"{f}:{no}", f"« {name} » est un mot réservé : le Qt de la tablette refuse le fichier"))
    # The tablet's start-up self-check compiles the components listed in Main.qml.
    main = io.open(os.path.join(UI, "Main.qml"), encoding="utf-8").read()
    m = re.search(r"property var components: \[(.*?)\]", main, re.S)
    listed = set(re.findall(r'"([\w]+\.qml)"', m.group(1))) if m else set()
    present = set(f for f in os.listdir(UI) if f.endswith(".qml")) - {"Main.qml"}
    for f in sorted(present - listed):
        out.append(("LISTE", "Main.qml", f"{f} manque dans components (l'auto-contrôle de la tablette ne le compile pas)"))
    for f in sorted(listed - present):
        out.append(("LISTE", "Main.qml", f"{f} est dans components mais n'existe plus"))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(DATA, "out"))
    ap.add_argument("--only", default="")
    ap.add_argument("--no-scroll", action="store_true")
    ap.add_argument("--orient", choices=list(SIZES), help="one orientation only")
    ap.add_argument("--shared-relay", action="store_true", help="use the relay already running (several checks at once)")
    a = ap.parse_args()
    only = set(x for x in a.only.split(",") if x)

    QGuiApplication.setHighDpiScaleFactorRoundingPolicy(Qt.HighDpiScaleFactorRoundingPolicy.PassThrough)
    os.environ["QT_SCALE_FACTOR"] = "1"
    # Off screen: a real window is clamped to the PC's screen size, which
    # silently made the "tablet" shorter than 1620 px.
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    app_ = QGuiApplication(sys.argv)
    # Every Qt message from the interface (bad anchors, binding loops, errors).
    def on_msg(mode, ctx, msg):
        if os.environ.get("UICHECK_DEBUG"):
            print("QTMSG", ctx.file, msg[:200], flush=True)
        noise = ("QQuickPinchArea", "Cannot find font directory")
        if any(n in msg for n in noise):
            return
        if ("7781/ui/" in msg or (ctx.file and "7781/ui/" in ctx.file)
                or "overrides a member" in msg):
            WARNINGS.append(msg)
    qInstallMessageHandler(on_msg)
    f = ensure_fonts()
    if f:
        fid = QFontDatabase.addApplicationFont(f)
        fams = QFontDatabase.applicationFontFamilies(fid)
        if fams:
            QGuiApplication.setFont(QFont(fams[0]))
    relay = None if a.shared_relay else start_relay()
    total = 0
    names = static_collisions()
    log(f"[noms] {len(names)} problème(s)" if names else "[noms] ok")
    for kind, where, what in names:
        log(f"    {kind:<8} {where:<26} {what}")
    total += len(names)
    try:
        harness = os.path.join(DATA, f"harness-{os.getpid()}.qml")
        with open(harness, "w", encoding="utf-8") as fh:
            fh.write(HARNESS)
        for orient, (W, H) in SIZES.items():
            if a.orient and orient != a.orient:
                continue
            view = QQuickView()
            view.setResizeMode(QQuickView.SizeRootObjectToView)
            view.resize(W, H)
            view.setSource(QUrl.fromLocalFile(harness))
            view.show()
            global ENGINE
            ENGINE = view.engine()
            app = None
            for _ in range(200):
                pump(100)
                app = view.rootObject().property("app")
                if app is not None and app.property("online"):
                    break
            if app is None or not app.property("online"):
                log("ERREUR : l'interface ne se connecte pas au service du PC")
                return 2
            pump(1500)
            os.makedirs(os.path.join(a.out, orient), exist_ok=True)
            for name, steps in STATES:
                if only and name not in only:
                    continue
                # back to a clean state: close sheets, leave terminals
                run_js(view, app, "app", "app.openSession = ''; viewer.visible = false")
                for it in all_items(app):
                    if type_name(it).startswith(("Sheet_", "CloseSheet_", "NewTerminalSheet_", "FolderPicker_", "GitSheet_", "PasteSheet_", "ConversationsSheet_")) and it.isVisible():
                        it.setProperty("visible", False)
                err = None
                for ctx, js in steps:
                    pump(300)
                    err = run_js(view, app, ctx, js)
                    if err:
                        break
                pump(1800)
                view.grabWindow().save(os.path.join(a.out, orient, name + ".png"))
                probs = [("JS", "", err)] if err else []
                # Any QML warning (binding loop, bad anchors, failed component…)
                probs += [("QML", "", w[-160:]) for w in dict.fromkeys(WARNINGS)]
                WARNINGS.clear()
                probs += check(app, W, H)
                if not a.no_scroll:
                    probs += scroll_test(view, app)
                total += len(probs)
                log(f"[{orient}] {name}: " + ("ok" if not probs else f"{len(probs)} problème(s)"))
                for k, where, what in probs:
                    log(f"    {k:8} {where:24} {what}")
            view.close()
            view.deleteLater()
        log(f"\n{total} problème(s). Captures : {a.out}")
        return 1 if total else 0
    finally:
        if relay:
            relay.terminate()


if __name__ == "__main__":
    sys.exit(main())
