// Terminals opened directly on the PC (Windows Terminal tabs, consoles, VS Code):
// seen and driven through bin/consolehelper.exe, and shown to the tablet like
// Paper Desk's own sessions (same 'screen' frames, same input requests).
import { spawn, execFile } from 'node:child_process';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { PC_DIR, log } from './config.js';
import { GLYPH_SUB, Flow } from './sessions.js';
import { PcHistory } from './pchistory.js';

// Same glyph replacements as Paper Desk terminals (the tablet fonts lack some).
const subGlyphs = (t) => t.replace(/[⌀-⏿✀-➿]/g, (c) => GLYPH_SUB[c] || c);
// Console colours are the 16 legacy ones and we do not know if the PC terminal
// has a light or dark theme: keep colours, but treat very light text and very
// dark backgrounds as "default" so text is never white on white on the tablet.
const lum = (h) => { const n = parseInt(h.slice(1), 16); return (0.299 * (n >> 16) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255)) / 255; };
const fixRuns = (lines) => {
  for (const r of lines) for (const x of r) {
    x[1] = subGlyphs(x[1]);
    if (x[2] && (lum(x[2]) > 0.72 || lum(x[2]) < 0.12)) x[2] = '';
    if (x[3] && (lum(x[3]) < 0.3 || lum(x[3]) > 0.85)) x[3] = '';
  }
  return lines;
};

export const events = new EventEmitter();
const terms = new Map();           // id -> PcTerm
let helper = null, queue = [], buf = '';

// ------------------------------------------------------------ helper process
function startHelper() {
  helper = spawn(path.join(PC_DIR, 'bin', 'consolehelper.exe'), [], { windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
  helper.stdout.setEncoding('utf8');
  helper.stdout.on('data', (d) => {
    buf += d;
    let i;
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i); buf = buf.slice(i + 1);
      const q = queue.shift();
      if (!q) continue;
      try { const r = JSON.parse(line); r.error ? q.rej(new Error(r.error)) : q.res(r.data); } catch (e) { q.rej(e); }
    }
  });
  helper.stderr.on('data', (d) => log('consolehelper', String(d).trim()));
  helper.on('exit', (code) => {
    log('consolehelper exit', code);
    for (const q of queue) q.rej(new Error('assistant console arrêté'));
    queue = []; buf = ''; helper = null;
  });
}

export function call(req) {
  if (!helper) startHelper();
  return new Promise((res, rej) => {
    const t = setTimeout(() => rej(new Error('délai dépassé')), 15000);
    queue.push({ res: (v) => { clearTimeout(t); res(v); }, rej: (e) => { clearTimeout(t); rej(e); } });
    helper.stdin.write(JSON.stringify(req) + '\n');
  });
}

// ------------------------------------------------------------ one PC terminal
const SPINNER = /^[◐◑◒◓⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏·✢✶✻✽*]\s/;

class PcTerm {
  constructor(c) {
    this.pid = c.pid;
    this.id = 'pc-' + c.pid;
    this.created = Date.now();
    this.lastOutput = Date.now();
    this.gridClients = new Map();
    this.lastLines = [];
    this.commands = [];
    this.userTitle = '';
    this.history = new PcHistory();
    this.histAt = 0; this.histCost = 0; this.histBusy = null; this.histOld = true;
    this.update(c);
  }

  update(c) {
    const changed = c.title !== this.title || c.cols !== this.cols || c.rows !== this.rows;
    this.title = c.title; this.host = c.host; this.procs = c.procs || []; this.cols = c.cols; this.rows = c.rows;
    return changed;
  }

  get agent() {
    const p = this.procs.map((x) => x.toLowerCase());
    if (p.includes('claude.exe') || /claude/i.test(this.title)) return 'claude';
    if (p.includes('codex.exe')) return 'codex';
    if (p.includes('opencode.exe')) return 'opencode';
    return '';
  }

  // Claude Code puts ✳ in the title when it waits, a spinner while it works.
  get agentState() {
    if (!this.agent) return '';
    if (/^✳/.test(this.title)) return 'waiting';
    if (SPINNER.test(this.title)) return 'working';
    return '';
  }

  get name() {
    return this.userTitle || this.title.replace(/^[^\p{L}\p{N}]+\s*/u, '') || 'Terminal du PC';
  }

  info() {
    const st = this.agentState;
    return {
      id: this.id, kind: 'pc', host: this.host, name: this.name, title: this.title, userTitle: this.userTitle,
      cwd: '', shell: this.host === 'wt' ? 'Windows Terminal' : this.host === 'vscode' ? 'VS Code' : 'console',
      cmd: this.agent, status: st === 'working' ? 'busy' : st === 'waiting' ? 'waiting' : 'idle', created: this.created, lastOutput: this.lastOutput,
      agentState: st, agentMessage: st === 'waiting' ? 'Attend ta réponse' : '', agentSince: 0,
      exitCode: null, cols: this.cols, rows: this.rows, preview: this.lastLines.slice(-3), lastCommand: '', bell: 0,
    };
  }

  changed() { events.emit('changed', this); }

  async read(history = false) { const s = await call({ op: 'read', pid: this.pid, history }); fixRuns(s.lines); return s; }

  write(data) { return call({ op: 'input', pid: this.pid, text: String(data) }).catch((e) => log('pcterm write', e.message)); }
  key(key, mods) { return call({ op: 'key', pid: this.pid, key, mods: mods || {} }); }
  resize() { /* the PC window keeps its size */ }

  async text(scope, count) {
    if (scope !== 'screen') await this.readHistory();
    const s = await this.read(false);
    const txt = (scope !== 'screen' && this.history.known ? this.history.rows : []).concat(s.lines).map((r) => { let line = ''; for (const x of r) { line = line.padEnd(x[0]) + x[1]; } return line; });
    while (txt.length && !txt[txt.length - 1].trim()) txt.pop();
    return (count ? txt.slice(-count) : txt).join('\n');
  }

  // Rows above the screen: from the console itself, or from Windows Terminal
  // (text only, and only for the tab its window shows).
  async readHistory() {
    if (this.histBusy) return this.histBusy;
    this.histOld = false;
    const t = Date.now();
    this.histBusy = (async () => {
      let rows = null;
      try {
        if (this.host === 'console') {
          const s = await this.read(true);
          rows = s.lines.slice(0, Math.max(0, s.lines.length - this.rows));
        }
        // Windows 11 opens "consoles" in Windows Terminal (default terminal):
        // the program's parent does not tell, an empty history does.
        if (this.host === 'wt' || (this.host === 'console' && !rows.length)) {
          const h = await call({ op: 'wthistory', pid: this.pid });
          if (h.found) rows = h.rows.map((x) => (x ? [[0, subGlyphs(x), '', '', 0]] : []));
        }
      } catch (e) { if (this.histError !== e.message) log('pcterm history', e.message); this.histError = e.message; }
      return rows ? this.history.set(rows) : this.history.forget();
    })();
    try { return await this.histBusy; } finally { this.histBusy = null; this.histAt = Date.now(); this.histCost = this.histAt - t; }
  }

  async scrollback(before, count, fold, gen) {
    if (gen === undefined || !this.history.known) await this.readHistory();   // an older tablet app reads it all once
    if (gen !== undefined && gen !== this.history.gen) return { start: 0, end: 0, min: 0, cols: this.cols, gen: this.history.gen, lines: [] };
    return { ...this.history.slice(before, count, fold), cols: this.cols, gen: this.history.gen };
  }

  wheel(n) { return this.key(n < 0 ? 'pageup' : 'pagedown', {}); }

  ack(ws, n) { const st = this.gridClients.get(ws); if (st && st.flow) st.flow.ack(n); }

  attachGrid(ws, cols, rows, interval, ack, fold) {
    this.detach(ws);
    const st = { rows: [], timer: null, interval: Math.max(300, interval || 400), cursor: '', busy: false, flow: new Flow(ack), fold: fold > 0 ? Math.max(20, fold | 0) : 0, hist: fold !== undefined, sb: '' };
    this.histOld = true;
    this.gridClients.set(ws, st);
    this.poll(ws, st, true);
  }

  // Browser client (xterm.js): redraw the whole screen as plain text.
  attachRaw(ws) {
    const st = { rows: [], timer: null, interval: 500, cursor: '', raw: true };
    this.gridClients.set(ws, st);
    this.poll(ws, st, true);
  }

  detach(ws) {
    const st = this.gridClients.get(ws);
    if (st) clearTimeout(st.timer);
    this.gridClients.delete(ws);
  }

  // Poll the console screen and send the rows that changed.
  async poll(ws, st, full) {
    if (this.gridClients.get(ws) !== st) return;
    if (ws.readyState !== 1) { this.detach(ws); return; }
    try {
      if ((ws.bufferedAmount < 64 * 1024 && !(st.flow && st.flow.full())) || full) {
        const s = await this.read(false);
        if (this.gridClients.get(ws) !== st) return;
        if (s.cols !== this.cols || s.rows !== this.rows) { this.cols = s.cols; this.rows = s.rows; st.rows = []; full = true; }
        const lines = [];
        for (let r = 0; r < s.lines.length; r++) {
          const key = JSON.stringify(s.lines[r]);
          if (full || st.rows[r] !== key) { st.rows[r] = key; lines.push([r, s.lines[r]]); }
        }
        const curKey = s.cur.join(',');
        // The history follows the screen, read again at most once a second (less
        // often if it is slow). The screen does not wait for it: the next turn tells.
        if (lines.length) this.histOld = true;
        if (st.hist && this.histOld && Date.now() - this.histAt > Math.max(1000, this.histCost * 10)) this.readHistory();
        const r = st.hist ? this.history.range(st.fold) : { min: 0, end: -1 };
        const sbKey = r.min + ',' + r.end + ',' + this.history.gen;
        if (st.raw) {
          if (full || lines.length) {
            const text = s.lines.map((r) => { let l = ''; for (const x of r) l = l.padEnd(x[0]) + x[1]; return l; }).join('\r\n');
            ws.send(JSON.stringify({ t: 'raw.init', id: this.id, d: '\x1b[2J\x1b[H' + text + `\x1b[${s.cur[1] + 1};${s.cur[0] + 1}H` }));
          }
        } else if (full || lines.length || curKey !== st.cursor || (st.hist && sbKey !== st.sb)) {
          st.cursor = curKey; st.sb = sbKey;
          if (lines.length) this.lastOutput = Date.now();
          ws.send(JSON.stringify({ t: 'screen', id: this.id, n: st.flow.next(), cols: s.cols, rows: s.rows, full: !!full, cur: s.cur, lines, alt: false, exited: false, sb: r.end, sbMin: r.min, gen: this.history.gen }));
        }
        if (s.title && s.title !== this.title) { this.title = s.title; this.changed(); }
      }
    } catch (e) {
      ws.send(JSON.stringify({ t: 'screen', id: this.id, cols: this.cols, rows: this.rows, full: false, cur: [0, 0, 0], lines: [], exited: true }));
      this.detach(ws);
      return;
    }
    st.timer = setTimeout(() => this.poll(ws, st, false), st.interval);
  }

  kill() {
    return new Promise((res) => execFile('taskkill', ['/PID', String(this.pid), '/T', '/F'], { windowsHide: true }, () => res()));
  }
}

// ------------------------------------------------------------ registry
let excludePids = () => [process.pid];
export function setExclude(fn) { excludePids = fn; }

export async function refresh() {
  let list;
  try { list = await call({ op: 'list', exclude: excludePids() }); } catch (e) { log('pcterms list', e.message); return; }
  const seen = new Set();
  let changed = false;
  for (const c of list || []) {
    const id = 'pc-' + c.pid;
    seen.add(id);
    let t = terms.get(id);
    if (!t) { t = new PcTerm(c); terms.set(id, t); changed = true; }
    else if (t.update(c)) changed = true;
  }
  for (const [id, t] of terms) {
    if (!seen.has(id)) { for (const ws of t.gridClients.keys()) t.detach(ws); terms.delete(id); changed = true; }
  }
  // keep a short preview for the list (one read per terminal, cheap)
  for (const t of terms.values()) {
    if (t.gridClients.size) continue;
    try {
      const s = await t.read(false);
      let lines = s.lines.map((r) => { let l = ''; for (const x of r) l = l.padEnd(x[0]) + x[1]; return l.trimEnd(); });
      // Claude Code / Codex: show what is above the input box, not the box itself
      if (t.agent) {
        const seps = []; lines.forEach((l, i) => { if (/^\s*[─━]{10,}/.test(l)) seps.push(i); });
        if (seps.length >= 2) lines = lines.slice(0, seps[seps.length - 2]);
      }
      lines = lines.filter((l) => l.trim());
      const prev = lines.slice(-3);
      if (prev.join('\n') !== t.lastLines.slice(-3).join('\n')) { t.lastLines = prev; t.lastOutput = Date.now(); changed = true; }
    } catch {}
  }
  if (changed) events.emit('changed');
}

export function get(id) { return terms.get(id); }
export function list() { return [...terms.values()]; }
export function detachAll(ws) { for (const t of terms.values()) t.detach(ws); }

export function start(intervalMs = 5000) {
  const loop = async () => { await refresh(); setTimeout(loop, intervalMs); };
  loop();
}
