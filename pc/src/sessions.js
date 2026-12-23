// Terminal sessions: real ConPTY processes, each mirrored into a headless
// xterm so the tablet receives the *screen* (changed rows only), never raw
// bytes it would have to emulate. Web clients can attach in raw mode instead.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';
import { EventEmitter } from 'node:events';
import os from 'node:os';
import { PC_DIR, HOME, getConfig, getState, saveState, log } from './config.js';

// The console host of Windows 10 crashes (and takes the terminal with it) when a
// terminal with a long history is resized; node-pty ships a newer one.
const BUILD = Number(os.release().split('.')[2]) || 22000;
const OLD_CONSOLE = BUILD < 22000;

const require = createRequire(import.meta.url);
const pty = require('node-pty');
const { Terminal } = require('@xterm/headless');
const { SerializeAddon } = require('@xterm/addon-serialize');

export const events = new EventEmitter();
const sessions = new Map();

// xterm's default 16 colours, then the 6x6x6 cube and the grey ramp.
const PALETTE = [
  '#2e3436', '#cc0000', '#4e9a06', '#c4a000', '#3465a4', '#75507b', '#06989a', '#d3d7cf',
  '#555753', '#ef2929', '#8ae234', '#fce94f', '#729fcf', '#ad7fa8', '#34e2e2', '#eeeeec',
];
{
  const v = [0, 95, 135, 175, 215, 255];
  for (let r = 0; r < 6; r++) for (let g = 0; g < 6; g++) for (let b = 0; b < 6; b++)
    PALETTE.push('#' + [v[r], v[g], v[b]].map(x => x.toString(16).padStart(2, '0')).join(''));
  for (let i = 0; i < 24; i++) { const c = (8 + i * 10).toString(16).padStart(2, '0'); PALETTE.push('#' + c + c + c); }
}

// Glyphs the tablet's monospace font lacks, replaced by close ones.
export const GLYPH_SUB = { '⎿': '└', '⏺': '●', '⏵': '▶', '⏸': '‖', '✻': '*', '✶': '*', '✢': '*', '✳': '*', '✽': '*' };

function colorOf(mode, value) {
  // mode: 0 default, 16777216 palette(16) / 33554432 palette(256), 50331648 rgb
  if (mode === 0) return '';
  if (mode === 50331648) return '#' + value.toString(16).padStart(6, '0');
  return PALETTE[value] || '';
}

const INIT_PS1 = path.join(PC_DIR, 'shell', 'deskd-init.ps1');
const BIN_DIR = path.join(PC_DIR, 'bin');

function b64(s) { return Buffer.from(s, 'utf8').toString('base64'); }
function unb64(s) { try { return Buffer.from(s, 'base64').toString('utf8'); } catch { return ''; } }

export class Session {
  constructor(opts) {
    this.id = opts.id || crypto.randomBytes(4).toString('hex');
    this.shell = opts.shell || getConfig().shell;
    this.cwd = opts.cwd && fs.existsSync(opts.cwd) ? opts.cwd : HOME;
    this.cmd = opts.cmd || '';
    this.userTitle = opts.title || '';
    this.title = '';
    this.created = Date.now();
    this.lastOutput = Date.now();
    this.lastInput = 0;
    this.agentState = '';      // '', 'working', 'waiting', 'done' (from agent hooks)
    this.agentMessage = '';
    this.agentSince = 0;
    this.exited = false;
    this.exitCode = null;
    this.commands = [];        // commands typed in this session (from the prompt hook)
    this.cols = Math.max(20, Math.min(400, opts.cols || 120));
    this.rows = Math.max(5, Math.min(200, opts.rows || 40));
    this.gridClients = new Map(); // ws -> { rows: [], timer, interval }
    this.rawClients = new Set();
    this.bell = 0;

    this.term = new Terminal({
      cols: this.cols, rows: this.rows, scrollback: 5000, allowProposedApi: true,
      // Resize the way the Windows console does: otherwise the two disagree on
      // where the lines are, and the text ends up mixed after every zoom.
      windowsPty: { backend: 'conpty', buildNumber: OLD_CONSOLE ? 26100 : BUILD },
    });
    this.serializer = new SerializeAddon();
    this.term.loadAddon(this.serializer);
    // Rows that fell off the top of the history: history rows keep the same
    // number for ever, so the tablet can keep those it already has.
    this.trimmed = 0;
    try { this.term._core.buffers.normal.lines.onTrim((n) => { this.trimmed += n; }); } catch (e) { log('onTrim', e.message); }
    this.term.parser.registerOscHandler(7777, (data) => this.onOsc(data));
    this.term.parser.registerOscHandler(7, (data) => {
      const m = /^file:\/\/[^/]*\/(.*)$/.exec(data);
      if (m) this.setCwd(decodeURIComponent(m[1]).replace(/\//g, '\\'));
      return true;
    });
    this.term.onTitleChange((t) => { this.title = t; this.changed(); });
    this.term.onBell(() => { this.bell++; this.changed(); });
    this.term.onWriteParsed(() => this.scheduleFrames());

    const { file, args } = this.commandLine();
    const env = { ...process.env };
    env.PATH = BIN_DIR + path.delimiter + (env.PATH || env.Path || '');
    delete env.Path;
    env.DESKD_SESSION = this.id;
    env.PAPERDESK_URL = `http://127.0.0.1:${getConfig().port}`;
    env.PAPERDESK_TOKEN = getConfig().token;
    env.COLORTERM = 'truecolor';
    env.DESKD_INIT_CMD = this.cmd ? b64(this.cmd) : '';
    this.pty = pty.spawn(file, args, {
      name: 'xterm-256color', cols: this.cols, rows: this.rows, cwd: this.cwd, env, useConpty: true, useConptyDll: OLD_CONSOLE,
    });
    this.pid = this.pty.pid;
    this.pty.onData((d) => this.onData(d));
    this.pty.onExit(({ exitCode }) => {
      this.exited = true;
      this.exitCode = exitCode;
      this.scheduleFrames();
      this.changed();
      log('session exit', this.id, exitCode);
    });
    log('session start', this.id, this.shell, this.cwd, this.cmd);
  }

  commandLine() {
    if (this.shell === 'cmd') {
      // $E]7777;cwdraw;<path>BEL before the normal prompt reports the folder.
      const prompt = '$E]7777;cwdraw;$P$E\\$P$G';
      const extra = this.cmd ? ` && ${this.cmd}` : '';
      return { file: 'cmd.exe', args: ['/Q', '/K', `prompt ${prompt}${extra}`] };
    }
    if (this.shell === 'wsl') {
      return { file: 'wsl.exe', args: this.cmd ? ['--cd', this.cwd, '--', 'bash', '-lc', this.cmd + '; exec bash -l'] : ['--cd', this.cwd] };
    }
    const exe = this.shell === 'pwsh' ? 'pwsh.exe' : 'powershell.exe';
    return { file: exe, args: ['-NoLogo', '-NoExit', '-ExecutionPolicy', 'Bypass', '-Command', `. '${INIT_PS1}'`] };
  }

  onOsc(data) {
    const i = data.indexOf(';');
    const kind = i < 0 ? data : data.slice(0, i);
    const val = i < 0 ? '' : data.slice(i + 1);
    if (kind === 'cwd') this.setCwd(unb64(val));
    else if (kind === 'cwdraw') this.setCwd(val);
    else if (kind === 'cmd') {
      const c = unb64(val).trim();
      if (c && !c.includes('deskd-init')) {   // our own shell setup line is not a user command
        this.commands.push({ c, at: Date.now(), cwd: this.cwd });
        if (this.commands.length > 200) this.commands.shift();
        recordCommand(this.cwd, c);
      }
    } else if (kind === 'prompt') {
      // back at the shell prompt: an agent that was running has ended
      if (this.agentState) { this.agentState = ''; this.agentMessage = ''; }
      this.changed();
    }
    return true;
  }

  setCwd(p) {
    if (!p || p === this.cwd) return;
    this.cwd = p;
    this.changed();
  }

  onData(d) {
    this.lastOutput = Date.now();
    this.term.write(d);
    for (const ws of this.rawClients) send(ws, { t: 'raw', id: this.id, d });
    if (!this._busyTimer) {
      this.changed();
      this._busyTimer = setTimeout(() => { this._busyTimer = null; this.changed(); }, 2500);
    }
  }

  write(data) {
    if (this.exited) return;
    this.lastInput = Date.now();
    if (this.agentState === 'waiting' || this.agentState === 'done') { this.agentState = 'working'; this.changed(); }
    this.pty.write(data);
  }

  resize(cols, rows) {
    cols = Math.max(20, Math.min(400, cols | 0));
    rows = Math.max(5, Math.min(200, rows | 0));
    if (cols === this.cols && rows === this.rows) return;
    this.cols = cols; this.rows = rows;
    try { this.pty.resize(cols, rows); } catch {}
    this.term.resize(cols, rows);
    for (const st of this.gridClients.values()) st.rows = [];
    this.scheduleFrames();
  }

  kill() {
    try { this.pty.kill(); } catch {}
    this.exited = true;
  }

  get status() {
    if (this.exited) return 'exited';
    if (this.agentState === 'waiting') return 'waiting';
    if (Date.now() - this.lastOutput < 2500) return 'busy';
    if (this.agentState === 'done') return 'done';
    return 'idle';
  }

  get name() {
    if (this.userTitle) return this.userTitle;
    const t = (this.title || '').trim();
    if (t && !/\\(powershell|cmd|pwsh)\.exe$/i.test(t) && !/^(Administrator|Windows PowerShell)/i.test(t)) return t;
    return path.basename(this.cwd) || this.cwd;
  }

  info() {
    return {
      id: this.id, name: this.name, title: this.title, userTitle: this.userTitle, cwd: this.cwd, shell: this.shell,
      cmd: this.cmd, status: this.status, created: this.created, lastOutput: this.lastOutput,
      agentState: this.agentState, agentMessage: this.agentMessage, agentSince: this.agentSince,
      exitCode: this.exitCode, cols: this.cols, rows: this.rows, preview: this.previewLines(3),
      lastCommand: this.commands.length ? this.commands[this.commands.length - 1].c : '', bell: this.bell,
    };
  }

  changed() { events.emit('changed', this); }

  // ---------------------------------------------------------------- text access
  lineText(y) {
    const l = this.term.buffer.active.getLine(y);
    return l ? l.translateToString(true) : '';
  }

  previewLines(n) {
    const b = this.term.buffer.active;
    const out = [];
    for (let y = b.length - 1; y >= 0 && out.length < n; y--) {
      const t = this.lineText(y).trimEnd();
      if (t.trim()) out.unshift(t.length > 160 ? t.slice(0, 160) : t);
    }
    return out;
  }

  text(scope = 'screen', count = 0) {
    const b = this.term.buffer.active;
    let from = b.viewportY, to = b.viewportY + this.rows;
    if (scope === 'all') from = 0, to = b.length;
    if (scope === 'last') from = Math.max(0, b.length - count), to = b.length;
    const lines = [];
    for (let y = from; y < to; y++) lines.push(this.lineText(y).trimEnd());
    while (lines.length && !lines[lines.length - 1]) lines.pop();
    return lines.join('\n');
  }

  scrollback(before, count) {
    const b = this.term.buffer.active;
    const off = b.type === 'alternate' ? 0 : this.trimmed;
    const end = Math.max(0, Math.min(before == null ? b.baseY : before - off, b.baseY));
    const start = Math.max(0, end - count);
    const lines = [];
    for (let y = start; y < end; y++) lines.push(this.rowRuns(y));
    return { start: start + off, end: end + off, min: off, cols: this.cols, lines };
  }

  // Turn of the mouse wheel, for full-screen programs that scroll by themselves.
  wheel(notches) {
    const n = Math.min(30, Math.abs(notches | 0)), up = notches < 0;
    const mouse = this.term.modes.mouseTrackingMode !== 'none';
    const one = mouse ? `\x1b[<${up ? 64 : 65};${this.cols >> 1};${this.rows >> 1}M`
      : (this.term.modes.applicationCursorKeysMode ? '\x1bO' : '\x1b[') + (up ? 'A' : 'B');
    if (n) this.pty.write(one.repeat(n));
  }

  // ---------------------------------------------------------------- grid frames
  rowRuns(y) {
    const line = this.term.buffer.active.getLine(y);
    if (!line) return [];
    const runs = [];
    let cell = line.getCell(0);
    let cur = null;
    for (let x = 0; x < this.cols; x++) {
      cell = line.getCell(x, cell);
      if (!cell) break;
      const w = cell.getWidth();
      if (w === 0) continue;
      let ch = cell.getChars() || ' ';
      if (GLYPH_SUB[ch]) ch = GLYPH_SUB[ch];
      let fg = colorOf(cell.getFgColorMode(), cell.getFgColor());
      let bg = colorOf(cell.getBgColorMode(), cell.getBgColor());
      let flags = (cell.isBold() ? 1 : 0) | (cell.isItalic() ? 2 : 0) | (cell.isUnderline() ? 4 : 0) |
        (cell.isDim() ? 16 : 0) | (cell.isStrikethrough() ? 32 : 0);
      if (cell.isInverse()) flags |= 8;
      if (cell.isInvisible()) ch = ' ';
      if (w === 2) flags |= 64;
      if (cur && cur[2] === fg && cur[3] === bg && cur[4] === flags && !(flags & 64)) {
        cur[1] += ch;
      } else {
        cur = [x, ch, fg, bg, flags];
        runs.push(cur);
      }
    }
    // drop trailing blank default runs
    while (runs.length) {
      const r = runs[runs.length - 1];
      if (r[3] === '' && !(r[4] & 8)) {
        const t = r[1].replace(/\s+$/, '');
        if (!t) { runs.pop(); continue; }
        r[1] = t;
      }
      break;
    }
    return runs;
  }

  attachGrid(ws, cols, rows, interval, ack) {
    this.detach(ws);
    const st = { rows: [], timer: null, interval: Math.max(80, interval || getConfig().frameInterval), last: 0, cursor: '', flow: new Flow(ack) };
    this.gridClients.set(ws, st);
    if (cols && rows) this.resize(cols, rows);
    this.flush(ws, st, true);
  }

  detach(ws) {
    const st = this.gridClients.get(ws);
    if (st) clearTimeout(st.timer);
    this.gridClients.delete(ws);
    this.rawClients.delete(ws);
  }

  attachRaw(ws) {
    this.rawClients.add(ws);
    send(ws, { t: 'raw.init', id: this.id, cols: this.cols, rows: this.rows, d: this.serializer.serialize({ scrollback: 1000 }) });
  }

  ack(ws, n) {
    const st = this.gridClients.get(ws);
    if (st && st.flow.ack(n)) this.scheduleFrames();
  }

  scheduleFrames() {
    for (const [ws, st] of this.gridClients) {
      if (st.timer || st.flow.full()) continue;
      const wait = Math.max(0, st.interval - (Date.now() - st.last));
      st.timer = setTimeout(() => { st.timer = null; this.flush(ws, st, false); }, wait);
    }
  }

  flush(ws, st, full) {
    if (ws.readyState !== 1) { this.detach(ws); return; }
    // Do not pile up frames on a slow link: wait until the socket drains.
    if (st.flow.full() && !full) return;   // ack() starts again with the newest state
    if (ws.bufferedAmount > 64 * 1024 && !full) {
      st.timer = setTimeout(() => { st.timer = null; this.flush(ws, st, false); }, st.interval);
      return;
    }
    st.last = Date.now();
    const b = this.term.buffer.active;
    const top = b.viewportY;
    const lines = [];
    for (let r = 0; r < this.rows; r++) {
      const runs = this.rowRuns(top + r);
      const key = JSON.stringify(runs);
      if (full || st.rows[r] !== key) {
        st.rows[r] = key;
        lines.push([r, runs]);
      }
    }
    const cursorVisible = !this.term.modes || this.term._core?.coreService?.isCursorHidden !== true;
    const cur = [b.cursorX, b.cursorY, cursorVisible ? 1 : 0];
    const curKey = cur.join(',');
    if (!full && !lines.length && curKey === st.cursor) return;
    st.cursor = curKey;
    send(ws, {
      t: 'screen', id: this.id, n: st.flow.next(), cols: this.cols, rows: this.rows, full: !!full, cur, lines,
      alt: b.type === 'alternate', exited: this.exited, sb: b.baseY + (b.type === 'alternate' ? 0 : this.trimmed), sbMin: b.type === 'alternate' ? 0 : this.trimmed,
    });
  }
}

// Flow control for a tablet on a slow link: at most two screens on their way.
// Without it, screens pile up in the network's buffers and the tablet shows
// what happened several seconds ago. Skipped screens are never needed: the
// next one sent always describes the newest state.
export class Flow {
  constructor(on) { this.on = !!on; this.sent = 0; this.acked = 0; this.wanted = false; }
  full() { const f = this.on && this.sent - this.acked >= 2; if (f) this.wanted = true; return f; }
  next() { return ++this.sent; }
  ack(n) { this.acked = Math.max(this.acked, Math.min(n | 0, this.sent)); const w = this.wanted; this.wanted = false; return w; }
}

function send(ws, msg) {
  if (ws.readyState === 1) ws.send(JSON.stringify(msg));
}

// ------------------------------------------------------------------ registry
export function createSession(opts) {
  const s = new Session(opts);
  sessions.set(s.id, s);
  const st = getState();
  st.recentDirs = [s.cwd, ...(st.recentDirs || []).filter(d => d !== s.cwd)].slice(0, 30);
  saveState();
  s.changed();
  return s;
}

export function getSession(id) { return sessions.get(id); }
export function listSessions() { return [...sessions.values()]; }

export function removeSession(id) {
  const s = sessions.get(id);
  if (!s) return;
  if (!s.exited) s.kill();
  const st = getState();
  st.closed = [{ name: s.name, cwd: s.cwd, cmd: s.cmd, shell: s.shell, closedAt: Date.now(), lastCommand: s.commands.at(-1)?.c || '' },
    ...(st.closed || [])].slice(0, 20);
  saveState();
  sessions.delete(id);
  events.emit('removed', s);
}

export function detachAll(ws) {
  for (const s of sessions.values()) s.detach(ws);
}

// Commands typed per folder, to suggest them again.
function recordCommand(cwd, c) {
  if (/^(cd|ls|dir|clear|cls|exit)\b/i.test(c) && c.length < 6) return;
  const st = getState();
  st.dirCommands = st.dirCommands || {};
  const key = cwd.toLowerCase();
  const list = st.dirCommands[key] || [];
  const i = list.findIndex(x => x.c === c);
  if (i >= 0) { list[i].n++; list[i].at = Date.now(); } else list.push({ c, n: 1, at: Date.now() });
  list.sort((a, b) => b.at - a.at);
  st.dirCommands[key] = list.slice(0, 40);
  saveState();
}

export function agentEvent(id, event, message) {
  const s = sessions.get(id);
  if (!s) return false;
  const now = Date.now();
  if (event === 'Stop' || event === 'done') { s.agentState = 'done'; s.agentMessage = message || 'Terminé'; }
  else if (event === 'Notification' || event === 'waiting') { s.agentState = 'waiting'; s.agentMessage = message || 'Attend ta réponse'; }
  else if (event === 'UserPromptSubmit' || event === 'working') { s.agentState = 'working'; s.agentMessage = ''; }
  else if (event === 'SessionEnd') { s.agentState = ''; s.agentMessage = ''; }
  s.agentSince = now;
  s.changed();
  return true;
}
