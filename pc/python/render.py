"""Render helper for the Paper Desk daemon (PyMuPDF).

Reads one JSON request per line on stdin, answers one JSON line on stdout:
  {"op": "info", "path": ...}                                   -> {"pages", "w", "h"}
  {"op": "render", "path", "page", "width", "out", "fmt"}       -> {"out", "w", "h"}
  {"op": "image", "path", "width", "out", "fmt"}                -> {"out", "w", "h"}
  {"op": "text", "path", "page"}                                -> {"text"}
"""
import json
import sys

import fitz  # PyMuPDF

_docs = {}


def doc(path):
    d = _docs.get(path)
    if d is None:
        if len(_docs) > 8:
            for k in list(_docs)[:4]:
                _docs.pop(k).close()
        d = fitz.open(path)
        _docs[path] = d
    return d


def handle(req):
    op = req.get("op")
    if op == "info":
        d = doc(req["path"])
        r = d[0].rect if d.page_count else fitz.Rect(0, 0, 1, 1)
        return {"pages": d.page_count, "w": r.width, "h": r.height}
    if op == "render":
        d = doc(req["path"])
        page = d[int(req.get("page", 0))]
        width = float(req.get("width", 1620))
        zoom = width / max(page.rect.width, 1)
        pix = page.get_pixmap(matrix=fitz.Matrix(zoom, zoom), alpha=False)
        save(pix, req["out"], req.get("fmt", "png"))
        return {"out": req["out"], "w": pix.width, "h": pix.height}
    if op == "image":
        pix = fitz.Pixmap(req["path"])
        if pix.alpha:
            pix = fitz.Pixmap(pix, 0)
        if pix.n - (1 if pix.alpha else 0) > 3:
            pix = fitz.Pixmap(fitz.csRGB, pix)
        width = int(req.get("width", 1620))
        if pix.width > width:
            factor = pix.width / width
            shrink = 0
            while factor >= 2 and shrink < 6:
                factor /= 2
                shrink += 1
            if shrink:
                pix.shrink(shrink)
        save(pix, req["out"], req.get("fmt", "png"))
        return {"out": req["out"], "w": pix.width, "h": pix.height}
    if op == "text":
        d = doc(req["path"])
        return {"text": d[int(req.get("page", 0))].get_text()}
    if op == "close":
        d = _docs.pop(req["path"], None)
        if d:
            d.close()
        return {}
    raise ValueError("unknown op %r" % op)


def save(pix, out, fmt):
    if fmt in ("jpg", "jpeg"):
        pix.save(out, output="jpeg", jpg_quality=82)
    else:
        pix.save(out)


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        rid = None
        try:
            req = json.loads(line)
            rid = req.get("id")
            res = handle(req)
            res["id"] = rid
        except Exception as e:  # noqa: BLE001 - report every failure to the caller
            res = {"id": rid, "error": str(e)}
        sys.stdout.write(json.dumps(res) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
