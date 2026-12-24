// History of a terminal opened on the PC, numbered like the one of Paper Desk's
// own terminals: a row keeps its number for as long as it exists, so the tablet
// can lay out the whole history at once and fetch only what is looked at.
// Rows are runs [col, text, fg, bg, flags]; `fold` cuts them for a narrow screen
// exactly as the tablet does (tablet/app/ui/util.js, foldRow).

const rowText = (runs) => { let s = ''; for (const r of runs) s = s.padEnd(r[0]) + r[1]; return s; };

export function foldRow(runs, w) {
  let width = 0;
  for (const r of runs) width = Math.max(width, r[0] + (r[4] & 64 ? 2 : r[1].length));
  if (!w || width <= w) return [runs];
  const ruler = /^[\s─━═╌┄│┃╭╮╰╯┌┐└┘├┤┬┴┼▔▁_-]*$/.test(rowText(runs));
  const rows = [];
  for (let y = 0; y * w < width; y++) rows.push([]);
  for (const r of runs) {
    if (r[4] & 64) { rows[Math.floor(r[0] / w)].push([r[0] % w, ...r.slice(1)]); continue; }
    let x = r[0], t = r[1];
    while (t.length) {
      const room = w - (x % w);
      rows[Math.floor(x / w)].push([x % w, t.slice(0, room), r[2], r[3], r[4]]);
      x += room; t = t.slice(room);
    }
  }
  if (ruler) return [rows[0]];
  while (rows.length > 1 && /^[\s│┃|]*$/.test(rowText(rows[rows.length - 1]))) rows.pop();
  return rows;
}

export class PcHistory {
  constructor() { this.first = 0; this.rows = []; this.keys = []; this.gen = 1; this.known = false; this.folds = new Map(); }

  // The terminal's history as it is now. Returns true when something changed.
  set(rows) {
    const keys = rows.map((r) => rowText(r).trimEnd());
    const lost = this.known ? this.shift(keys) : -1;
    const same = lost === 0 && keys.length === this.keys.length;
    if (lost < 0) { if (this.known) this.gen++; this.first = 0; this.folds.clear(); }
    else if (lost > 0) {
      for (const f of this.folds.values()) {
        let n = 0;
        for (let i = 0; i < lost && i < f.count.length; i++) n += f.count[i];
        f.first += n; f.rows.splice(0, n); f.count.splice(0, lost);
      }
      this.first += lost;
    }
    this.rows = rows; this.keys = keys; this.known = true;
    return !same;
  }

  // The history cannot be read any more.
  forget() { if (!this.known) return false; this.known = false; this.gen++; this.first = 0; this.rows = []; this.keys = []; this.folds.clear(); return true; }

  // How many of the oldest rows are gone: 0 most of the time, more once the
  // terminal is full, -1 when it is another text (cleared, or another width).
  shift(keys) {
    const old = this.keys, n = old.length;
    if (!n) return 0;
    const fits = (lost) => {           // the end of the old history, found in the new one
      if (n - lost > keys.length) return false;
      for (let i = Math.max(lost, n - 60); i < n; i++) if (old[i] !== keys[i - lost]) return false;
      return old[lost] === keys[0];
    };
    for (let lost = 0; lost < n; lost++) if (fits(lost)) return lost;
    return -1;
  }

  folded(w) {
    if (!w) return { first: this.first, rows: this.rows };
    let f = this.folds.get(w);
    if (!f) { if (this.folds.size > 3) this.folds.clear(); f = { first: 0, rows: [], count: [] }; this.folds.set(w, f); }
    for (let i = f.count.length; i < this.rows.length; i++) { const r = foldRow(this.rows[i], w); f.count.push(r.length); f.rows.push(...r); }
    return f;
  }

  // Numbers of the oldest row and of the first row of the screen.
  range(w) { if (!this.known) return { min: 0, end: -1 }; const f = this.folded(w); return { min: f.first, end: f.first + f.rows.length }; }

  slice(before, count, w) {
    const f = this.folded(w), top = f.first + f.rows.length;
    const end = Math.max(f.first, Math.min(before == null || before < 0 ? top : before, top));
    const start = Math.max(f.first, end - count);
    return { start, end, min: f.first, lines: f.rows.slice(start - f.first, end - f.first) };
  }

  text() { return this.keys; }
}
