// Paper Desk daemon: HTTP + WebSocket server the tablet (and a browser) talk to.
import http from 'node:http';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import net from 'node:net';
import { createRequire } from 'node:module';
import { loadConfig, getConfig, saveConfigPatch, getState, saveState, log, PC_DIR, REPO_DIR, CACHE_DIR, HOME } from './config.js';
import * as S from './sessions.js';
import * as PT from './pcterms.js';
import * as F from './files.js';
import * as I from './inbox.js';
import * as P from './projects.js';
import * as G from './git.js';
import * as W from './winutil.js';
import * as R from './render.js';
import { sysInfo, powerAction, keepAwake } from './sysinfo.js';
import * as UP from './update.js';

const require = createRequire(import.meta.url);
const { WebSocketServer } = require('ws');

const cfg = loadConfig();
const clients = new Set();

// ------------------------------------------------------------ access control
function ipInCidr(ip, cidr) {
  const [range, bits] = cidr.split('/');
  const fam = net.isIP(range);
  ip = ip.replace(/^::ffff:/, '');
  if (net.isIP(ip) !== fam) return false;
  const toBig = (a) => {
    if (fam === 4) return a.split('.').reduce((n, x) => (n << 8n) + BigInt(+x), 0n);
    const parts = a.split('::');
    const head = parts[0] ? parts[0].split(':') : [];
    const tail = parts[1] ? parts[1].split(':') : [];
    const full = [...head, ...Array(8 - head.length - tail.length).fill('0'), ...tail];
    return full.reduce((n, x) => (n << 16n) + BigInt(parseInt(x || '0', 16)), 0n);
  };
  const size = fam === 4 ? 32n : 128n;
  const shift = size - BigInt(bits);
  return (toBig(ip) >> shift) === (toBig(range) >> shift);
}
function allowedAddr(addr) { return getConfig().allow.some(c => ipInCidr(addr || '', c)); }

function tokenOf(req, url) {
  const h = req.headers.authorization || '';
  if (h.startsWith('Bearer ')) return h.slice(7);
  if (url.searchParams.get('token')) return url.searchParams.get('token');
  const m = /(?:^|;\s*)pd_token=([^;]+)/.exec(req.headers.cookie || '');
  return m ? decodeURIComponent(m[1]) : '';
}
function authed(req, url) {
  const t = tokenOf(req, url);
  if (!t) return false;
  const a = Buffer.from(t), b = Buffer.from(getConfig().token);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

// ------------------------------------------------------------ helpers
function sendJson(res, code, obj) {
  res.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(obj));
}
const MIME = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.webp': 'image/webp', '.pdf': 'application/pdf',
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json',
  '.md': 'text/markdown; charset=utf-8', '.txt': 'text/plain; charset=utf-8', '.svg': 'image/svg+xml', '.ttf': 'font/ttf', '.qml': 'text/plain; charset=utf-8' };
function sendFile(res, file, extraHeaders = {}) {
  fs.stat(file, (err, st) => {
    if (err) return sendJson(res, 404, { error: 'introuvable' });
    res.writeHead(200, { 'Content-Type': MIME[path.extname(file).toLowerCase()] || 'application/octet-stream', 'Content-Length': st.size, ...extraHeaders });
    fs.createReadStream(file).pipe(res);
  });
}
function readBody(req, limit = 200 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = []; let n = 0;
    req.on('data', c => { n += c.length; if (n > limit) { reject(new Error('trop gros')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}
function broadcast(msg, filter) {
  const s = JSON.stringify(msg);
  for (const ws of clients) if (ws.readyState === 1 && ws.hello && (!filter || filter(ws))) ws.send(s);
}
function psq(s) { return "'" + String(s).replace(/'/g, "''") + "'"; }

// xterm key encoding. mods: { ctrl, alt, shift }
function keySeq(key, mods, modes) {
  const m = 1 + (mods.shift ? 1 : 0) + (mods.alt ? 2 : 0) + (mods.ctrl ? 4 : 0);
  const app = modes.applicationCursorKeysMode;
  const csi = (final, num = '1') => m > 1 ? `\x1b[${num};${m}${final}` : (num === '1' ? (app ? `\x1bO${final}` : `\x1b[${final}`) : `\x1b[${num}${final}`);
  const tilde = (n) => m > 1 ? `\x1b[${n};${m}~` : `\x1b[${n}~`;
  const map = {
    up: () => csi('A'), down: () => csi('B'), right: () => csi('C'), left: () => csi('D'),
    home: () => csi('H'), end: () => csi('F'),
    pageup: () => tilde(5), pagedown: () => tilde(6), delete: () => tilde(3), insert: () => tilde(2),
    enter: () => mods.shift || mods.alt ? '\x1b\r' : '\r',
    tab: () => mods.shift ? '\x1b[Z' : '\t',
    backspace: () => mods.ctrl ? '\x17' : (mods.alt ? '\x1b\x7f' : '\x7f'),
    escape: () => '\x1b', space: () => mods.ctrl ? '\x00' : ' ',
    f1: () => m > 1 ? `\x1b[1;${m}P` : '\x1bOP', f2: () => m > 1 ? `\x1b[1;${m}Q` : '\x1bOQ',
    f3: () => m > 1 ? `\x1b[1;${m}R` : '\x1bOR', f4: () => m > 1 ? `\x1b[1;${m}S` : '\x1bOS',
    f5: () => tilde(15), f6: () => tilde(17), f7: () => tilde(18), f8: () => tilde(19),
    f9: () => tilde(20), f10: () => tilde(21), f11: () => tilde(23), f12: () => tilde(24),
  };
  if (map[key]) return map[key]();
  if (key.length === 1) {
    let ch = key;
    if (mods.ctrl) {
      const c = ch.toUpperCase().charCodeAt(0);
      if (c >= 64 && c <= 95) ch = String.fromCharCode(c - 64);
      else if (ch === '?') ch = '\x7f';
    }
    return (mods.alt ? '\x1b' : '') + ch;
  }
  return '';
}

let lastUpdate = null;             // for a tablet that lost the link meanwhile

// ------------------------------------------------------------ tablet app files (self-update)
const APP_DIR = path.join(REPO_DIR, 'tablet', 'app');
async function appManifest() {
  const out = [];
  async function walk(dir, rel) {
    for (const d of await fsp.readdir(dir, { withFileTypes: true })) {
      const r = rel ? rel + '/' + d.name : d.name;
      if (d.isDirectory()) { if (!['stub', 'node_modules'].includes(d.name)) await walk(path.join(dir, d.name), r); continue; }
      if (r === 'resources.qrc' || r.endsWith('.md') || (r.startsWith('backend/') && r !== 'backend/entry')) continue;
      const b = await fsp.readFile(path.join(dir, d.name));
      out.push({ path: r, hash: crypto.createHash('sha1').update(b).digest('hex'), mode: r === 'backend/entry' ? 0o755 : 0o644, size: b.length });
    }
  }
  await walk(APP_DIR, '');
  return out;
}

// ------------------------------------------------------------ requests to the tablet
const tabletPending = new Map();
let tabletSeq = 0;
function tabletClient() { return [...clients].find(ws => ws.readyState === 1 && ws.kind === 'tablet'); }
function askTablet(msg, timeout = 60000) {
  const ws = tabletClient();
  if (!ws) return Promise.reject(new Error('tablette non connectée'));
  const rid = 'pc' + (++tabletSeq);
  return new Promise((resolve, reject) => {
    const t = setTimeout(() => { tabletPending.delete(rid); reject(new Error('pas de réponse de la tablette')); }, timeout);
    tabletPending.set(rid, (m) => { clearTimeout(t); m.error ? reject(new Error(m.error)) : resolve(m.data); });
    ws.send(JSON.stringify({ ...msg, rid }));
  });
}

// ------------------------------------------------------------ HTTP
const WEB_DIR = path.join(PC_DIR, 'web');
const VENDOR = {
  'xterm.js': require.resolve('@xterm/xterm/lib/xterm.js'),
  'xterm.css': require.resolve('@xterm/xterm/css/xterm.css'),
  'addon-fit.js': require.resolve('@xterm/addon-fit/lib/addon-fit.js'),
};

async function handleHttp(req, res) {
  const url = new URL(req.url, 'http://x');
  const remote = req.socket.remoteAddress;
  if (!allowedAddr(remote)) { res.writeHead(403); return res.end(); }
  const p = decodeURIComponent(url.pathname);

  // Web client (phone / PC browser). The token in the URL is kept in a cookie.
  if (p === '/' || p.startsWith('/web/') || p.startsWith('/vendor/')) {
    if (!authed(req, url)) { res.writeHead(401, { 'Content-Type': 'text/html; charset=utf-8' }); return res.end('<p style="font:20px sans-serif">Paper Desk : ouvrez l’adresse avec <code>?token=…</code> (voir <code>paper token</code> sur le PC).</p>'); }
    const headers = url.searchParams.get('token') ? { 'Set-Cookie': `pd_token=${encodeURIComponent(getConfig().token)}; Path=/; Max-Age=31536000; SameSite=Strict` } : {};
    if (p === '/') return sendFile(res, path.join(WEB_DIR, 'index.html'), headers);
    if (p.startsWith('/vendor/')) { const f = VENDOR[p.slice(8)]; return f ? sendFile(res, f) : sendJson(res, 404, {}); }
    const f = path.join(WEB_DIR, path.normalize(p.slice(5)).replace(/^(\.\.[\\/])+/, ''));
    return sendFile(res, f, headers);
  }
  if (!authed(req, url)) return sendJson(res, 401, { error: 'token manquant ou faux' });

  try {
    // ---- tablet app files
    if (p === '/app/manifest') return sendJson(res, 200, await appManifest());
    if (p.startsWith('/app/file/')) {
      const rel = path.normalize(p.slice(10));
      if (rel.startsWith('..')) return sendJson(res, 400, {});
      return sendFile(res, path.join(APP_DIR, rel));
    }
    // ---- inbox blobs
    let m;
    if ((m = /^\/blob\/inbox\/([^/]+)\/(file|image|page\/(\d+))$/.exec(p))) {
      const it = I.get(m[1]);
      if (!it) return sendJson(res, 404, { error: 'élément supprimé' });
      const f = I.filePath(it);
      const w = Math.min(3000, +url.searchParams.get('w') || 1620);
      if (m[2] === 'file') return sendFile(res, f);
      if (m[2] === 'image') return sendFile(res, await R.imageFit(f, w));
      return sendFile(res, await R.pdfPage(f, +m[3], w, url.searchParams.get('fmt') === 'jpg' ? 'jpg' : 'png'));
    }
    // ---- PC files
    if ((m = /^\/blob\/fs\/(raw|image|page)$/.exec(p))) {
      const f = url.searchParams.get('path');
      const w = Math.min(3000, +url.searchParams.get('w') || 1620);
      if (!f || !fs.existsSync(f)) return sendJson(res, 404, { error: 'introuvable' });
      if (m[1] === 'raw') return sendFile(res, f);
      if (m[1] === 'image') return sendFile(res, await R.imageFit(f, w));
      return sendFile(res, await R.pdfPage(f, +(url.searchParams.get('n') || 0), w));
    }
    if (p === '/blob/capture') {
      const f = url.searchParams.get('file');
      if (!f || !f.startsWith(CACHE_DIR)) return sendJson(res, 404, {});
      return sendFile(res, f);
    }
    // ---- API used by the `paper` command and agent hooks
    if (p === '/api/status') return sendJson(res, 200, { ok: true, tablet: !!tabletClient(), sessions: S.listSessions().length, clients: clients.size });
    if (p === '/api/inbox' && req.method === 'POST') {
      const q = url.searchParams;
      const ct = req.headers['content-type'] || '';
      if (ct.startsWith('application/json')) {
        const body = JSON.parse((await readBody(req, 5e6)).toString('utf8'));
        const it = await I.add({ srcPath: body.path, text: body.text, name: body.name, title: body.title, note: body.note, kind: body.kind, sessionId: body.session, source: body.source || 'cli' });
        return sendJson(res, 200, it);
      }
      const data = await readBody(req);
      const it = await I.add({ data, name: q.get('name'), title: q.get('title'), note: q.get('note'), kind: q.get('kind') || undefined, sessionId: q.get('session'), source: q.get('source') || 'cli' });
      return sendJson(res, 200, it);
    }
    if (p === '/api/hook' && req.method === 'POST') {
      const body = JSON.parse((await readBody(req, 1e6)).toString('utf8') || '{}');
      const ok = S.agentEvent(body.session, body.event, body.message);
      const s = S.getSession(body.session);
      if (ok && s && (body.event === 'Notification' || body.event === 'Stop')) {
        broadcast({ t: 'notify', session: s.id, name: s.name, kind: body.event === 'Stop' ? 'done' : 'waiting', message: s.agentMessage });
      }
      return sendJson(res, 200, { ok });
    }
    // Any WebSocket request over plain HTTP (used by the `paper` command).
    if (p === '/api/call' && req.method === 'POST') {
      const body = JSON.parse((await readBody(req, 5e6)).toString('utf8') || '{}');
      const h = handlers[body.t];
      if (!h) return sendJson(res, 404, { error: 'requête inconnue: ' + body.t });
      return sendJson(res, 200, { data: await h({ kind: 'cli' }, body) });
    }
    if (p === '/api/notify' && req.method === 'POST') {
      const body = JSON.parse((await readBody(req, 1e6)).toString('utf8') || '{}');
      broadcast({ t: 'notify', session: body.session || '', name: body.title || 'PC', kind: 'info', message: body.message || '' });
      return sendJson(res, 200, { ok: true, delivered: !!tabletClient() });
    }
    if (p === '/api/tablet/exec' && req.method === 'POST') {
      const body = JSON.parse((await readBody(req, 1e6)).toString('utf8') || '{}');
      const data = await askTablet({ t: 'tablet.exec', cmd: body.cmd, timeout: body.timeout || 60 }, (body.timeout || 60) * 1000 + 10000);
      return sendJson(res, 200, data);
    }
    if (p === '/api/tablet/update' && req.method === 'POST') {
      return sendJson(res, 200, await askTablet({ t: 'tablet.update' }, 180000));
    }
    if (p === '/api/tablet/reload' && req.method === 'POST') {
      return sendJson(res, 200, await askTablet({ t: 'tablet.reload' }, 20000));
    }
    if (p === '/api/tablet/screenshot' && req.method === 'POST') {
      return sendJson(res, 200, await askTablet({ t: 'tablet.exec', cmd: "rm -f /tmp/rm-shot.png; echo '>etakeScreenshot:/tmp/rm-shot.png,0' > /run/xovi-mb; timeout 10 cat /run/xovi-mb-out >/dev/null; i=0; while [ ! -s /tmp/rm-shot.png ] && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; base64 /tmp/rm-shot.png", timeout: 30 }, 45000));
    }
    sendJson(res, 404, { error: 'inconnu' });
  } catch (e) {
    log('http error', p, e.message);
    sendJson(res, 500, { error: e.message });
  }
}

// Paper Desk sessions and terminals opened on the PC share one id space.
const anySession = (id) => S.getSession(id) || PT.get(id);
const allSessions = () => [...S.listSessions().map(s => s.info()), ...PT.list().map(t => t.info())];

// ------------------------------------------------------------ WebSocket requests
const handlers = {
  async hello(ws, m) {
    ws.hello = true; ws.kind = m.client || 'web'; ws.clientVersion = m.ver || '';
    log('client hello', ws.kind, ws.remote, m.ver || '');
    return { features: ['ack', 'scroll', 'git', 'places', 'pchistory', 'update'], rev: UP.runningRev(), update: lastUpdate, host: (await import('node:os')).hostname(), sessions: allSessions(), inboxUnread: I.list().filter(x => !x.read).length, ver: 1 };
  },
  'client.log': async (ws, m) => { log('client', ws.kind, m.level || 'info', m.text); return true; },
  'sessions.list': async () => allSessions(),
  'session.create': async (ws, m) => {
    let cmd = m.cmd || '';
    if (m.preset) { const pr = getConfig().presets.find(p => p.id === m.preset); if (pr) cmd = pr.cmd; }
    if (m.venv) cmd = `. .\\${m.venv}\\Scripts\\Activate.ps1` + (cmd ? '; ' + cmd : '');
    const s = S.createSession({ cwd: m.cwd, shell: m.shell, cmd, title: m.title, cols: m.cols, rows: m.rows });
    return s.info();
  },
  'session.resume': async (ws, m) => {
    let cmd;
    if (m.agent === 'codex') cmd = `codex resume ${m.id}`;
    else { const pr = getConfig().presets.find(p => p.id === 'claude'); cmd = `${pr ? pr.cmd : 'claude'} --resume ${m.id}`; }
    return S.createSession({ cwd: m.cwd, cmd, title: m.title, cols: m.cols, rows: m.rows }).info();
  },
  'session.reopen': async (ws, m) => {
    const c = (getState().closed || [])[m.index];
    if (!c) throw new Error('introuvable');
    return S.createSession({ cwd: c.cwd, cmd: c.cmd, shell: c.shell, cols: m.cols, rows: m.rows }).info();
  },
  'session.attach': async (ws, m) => {
    const s = anySession(m.id); if (!s) throw new Error('session terminée');
    if (m.mode === 'raw') s.attachRaw(ws); else s.attachGrid(ws, m.cols, m.rows, m.interval, m.ack, m.fold);
    return s.info();
  },
  'session.ack': async (ws, m) => { const s = anySession(m.id); if (s) s.ack(ws, m.n); return true; },
  'session.wheel': async (ws, m) => { const s = anySession(m.id); if (s) await s.wheel(m.n); return true; },
  'session.detach': async (ws, m) => { const s = anySession(m.id); if (s) s.detach(ws); return true; },
  'session.input': async (ws, m) => { const s = anySession(m.id); if (!s) throw new Error('session terminée'); s.write(m.data); return true; },
  // Named keys are encoded here, where the terminal modes are known.
  'session.key': async (ws, m) => {
    const pt = PT.get(m.id); if (pt) { await pt.key(m.key, m.mods || {}); return true; }
    const s = S.getSession(m.id); if (!s) throw new Error('session terminée');
    s.write(keySeq(m.key, m.mods || {}, s.term.modes || {}));
    return true;
  },
  'session.paste': async (ws, m) => {
    const pt = PT.get(m.id);
    if (pt) {
      // multi-line text goes as a bracketed paste, so Claude Code does not send each line
      const text = String(m.text || '').replace(/\r?\n/g, '\r');
      await pt.write(/\r/.test(text) && pt.agent ? `\x1b[200~${text}\x1b[201~` : text);
      return true;
    }
    const s = S.getSession(m.id); if (!s) throw new Error('session terminée');
    const bracketed = s.term.modes && s.term.modes.bracketedPasteMode;
    let text = String(m.text || '').replace(/\r?\n/g, '\r');
    s.write(bracketed ? `\x1b[200~${text}\x1b[201~` : text);
    return true;
  },
  'session.resize': async (ws, m) => { const s = anySession(m.id); if (s) s.resize(m.cols, m.rows); return true; },
  'session.kill': async (ws, m) => { const pt = PT.get(m.id); if (pt) { await pt.kill(); await PT.refresh(); return true; } S.removeSession(m.id); return true; },
  'session.interrupt': async (ws, m) => { const s = anySession(m.id); if (s) s.write('\x03'); return true; },
  'session.rename': async (ws, m) => { const s = anySession(m.id); if (s) { s.userTitle = m.title || ''; s.changed(); } return true; },
  'session.text': async (ws, m) => { const s = anySession(m.id); if (!s) throw new Error('session terminée'); return s.text(m.scope, m.count); },
  'session.scrollback': async (ws, m) => { const s = anySession(m.id); if (!s) throw new Error('session terminée'); return s.scrollback(m.before, m.count || 100, m.fold, m.gen); },
  'session.history': async (ws, m) => { const s = anySession(m.id); return s ? s.commands.slice(-50).reverse() : []; },
  'sessions.closed': async () => getState().closed || [],

  'fs.list': async (ws, m) => F.list(!m.path || m.path === '~' ? HOME : m.path, { hidden: !!m.hidden }),
  // Explorer windows need a PowerShell (seconds): new tablets ask for them apart.
  'fs.places': async (ws, m) => ({ places: F.places(), drives: await F.drives(), explorer: m.fast ? [] : await W.explorerWindows().catch(() => []) }),
  'fs.explorer': async () => W.explorerWindows(),
  'fs.read': async (ws, m) => F.readText(m.path, m.max),
  'fs.write': async (ws, m) => F.writeText(m.path, m.text, m.mtime),
  'fs.mkdir': async (ws, m) => F.mkdir(m.dir, m.name),
  'fs.newfile': async (ws, m) => F.newFile(m.dir, m.name),
  'fs.rename': async (ws, m) => F.rename(m.path, m.name),
  'fs.delete': async (ws, m) => { await F.remove(m.paths); return true; },
  'fs.transfer': async (ws, m) => F.transfer(m.op === 'move' ? 'move' : 'copy', m.paths, m.dest),
  'fs.search': async (ws, m) => F.search(m.path, m.query),
  'fs.info': async (ws, m) => {
    const kind = F.fileKind(m.path);
    const st = F.statSafe(m.path);
    const r = { path: m.path, kind, size: st ? st.size : 0, mtime: st ? Math.round(st.mtimeMs) : 0 };
    if (kind === 'pdf') { const i = await R.pdfInfo(m.path); r.pages = i.pages; r.ratio = i.h / i.w; }
    return r;
  },
  'fs.toInbox': async (ws, m) => I.add({ srcPath: m.path, title: m.title, note: m.note, source: 'tablette' }),
  'explorer.list': async () => W.explorerWindows(),
  'explorer.open': async (ws, m) => { await W.explorerOpen(m.path); return true; },

  'clip.get': async () => {
    const st = getState();
    let pc = { text: '', files: [] };
    try { pc = await PT.call({ op: 'clip' }); } catch (e) { log('clip.get', e.message); }
    return { pc, history: st.clips || [] };
  },
  'clip.set': async (ws, m) => {
    const st = getState();
    const entry = { at: Date.now(), text: m.text || '', files: m.files || [], cut: !!m.cut, from: ws.kind };
    st.clips = [entry, ...(st.clips || []).filter(c => !(c.text && c.text === entry.text && !entry.files.length))].slice(0, 40);
    saveState();
    if (m.files && m.files.length) await W.clipboardSetFiles(m.files, !!m.cut);
    else if (m.text) await W.clipboardSetText(m.text);
    return true;
  },
  'clip.clear': async () => { getState().clips = []; saveState(); return true; },
  'clip.remove': async (ws, m) => { const st = getState(); st.clips = (st.clips || []).filter(c => c.at !== m.at); saveState(); return true; },

  'inbox.list': async () => I.list(),
  'inbox.note': async (ws, m) => I.add({ text: m.text || '', name: (m.name || 'note') + (m.kind === 'text' ? '.txt' : '.md'), title: m.title || 'Note', kind: m.kind || 'markdown', sessionId: m.session, source: 'tablette' }),
  'inbox.update': async (ws, m) => I.update(m.id, m.patch || {}),
  'inbox.delete': async (ws, m) => { await I.remove(m.id); return true; },
  'inbox.read': async (ws, m) => {
    const it = I.get(m.id); if (!it) throw new Error('introuvable');
    if (['text', 'markdown', 'note'].includes(it.kind)) return (await F.readText(I.filePath(it))).text;
    return '';
  },
  'inbox.save': async (ws, m) => {
    // Copy an item to a folder on the PC (e.g. into the project).
    const it = I.get(m.id); if (!it) throw new Error('introuvable');
    return F.transfer('copy', [I.filePath(it)], m.dest);
  },
  'capture.window': async (ws, m) => {
    const out = path.join(CACHE_DIR, `capture-${Date.now()}.png`);
    await W.captureWindow(m.hwnd || 0, out);
    return I.add({ srcPath: out, name: (m.title || 'Capture').replace(/[^\w\- ]+/g, '').slice(0, 60) + '.png', title: m.as || ('Capture · ' + (m.title || 'écran')), note: m.note, sessionId: m.session, source: ws.kind === 'cli' ? 'claude' : 'tablette' });
  },
  'capture.url': async (ws, m) => {
    const out = path.join(CACHE_DIR, `page-${Date.now()}.${m.pdf ? 'pdf' : 'png'}`);
    if (m.pdf) await R.urlToPdf(m.url, out); else await R.urlScreenshot(m.url, out, { width: m.width || 1620, height: m.height || 2160 });
    return I.add({ srcPath: out, title: m.as || m.url, note: m.note, sessionId: m.session, source: ws.kind === 'cli' ? 'claude' : 'tablette' });
  },
  'windows.list': async () => W.listWindows(),
  'foreign.list': async () => W.foreignTerminals(),
  'foreign.read': async (ws, m) => W.foreignTerminalText(m.hwnd),

  'projects.list': async () => P.projects(),
  'projects.favorite': async (ws, m) => {
    // path.resolve gives one spelling per folder (backslashes, no trailing one)
    const norm = (x) => path.resolve(String(x || ''));
    const p = norm(m.path);
    const favs = (getConfig().favorites || []).map(norm).filter(f => f.toLowerCase() !== p.toLowerCase());
    if (m.on) favs.unshift(p);
    saveConfigPatch({ favorites: [...new Set(favs)] });
    P.invalidateProjects();
    return true;
  },
  'launchers': async (ws, m) => P.launchers(m.cwd),
  'conversations': async (ws, m) => ({ claude: await P.claudeConversations({ cwd: m.cwd, limit: m.limit || 25 }), codex: await P.codexConversations({ cwd: m.cwd, limit: 10 }) }),
  'git.status': async (ws, m) => G.status(m.cwd),
  'git.file': async (ws, m) => G.fileDiff(m.cwd, m),
  'git.history': async (ws, m) => G.history(m.cwd, m),
  'git.commit': async (ws, m) => G.commitInfo(m.cwd, m.h),
  'git.branches': async (ws, m) => G.branches(m.cwd),
  'git.act': async (ws, m) => G.act(m.cwd, m),
  // older tablets
  'git.info': async (ws, m) => P.gitInfo(m.cwd),
  'git.diff': async (ws, m) => P.gitDiff(m.cwd, m.file),
  'git.run': async (ws, m) => {
    // Git actions run in a visible terminal, so output and conflicts are seen.
    const steps = [];
    const a = m.action;
    if (a === 'pull') steps.push('git pull');
    else if (a === 'push') steps.push('git push');
    else if (a === 'fetch') steps.push('git fetch --all --prune');
    else if (a === 'commit') { if (m.all !== false) steps.push('git add -A'); steps.push(`git commit -m ${psq(m.message || 'wip')}`); if (m.push) steps.push('git push'); }
    else if (a === 'checkout') steps.push(`git checkout ${psq(m.branch)}`);
    else if (a === 'merge') {
      // merge `from` into `into`, push, then come back
      steps.push(`git checkout ${psq(m.into)}`, 'git pull', `git merge --no-edit ${psq(m.from)}`);
      if (m.push !== false) steps.push('git push');
      if (m.back) steps.push(`git checkout ${psq(m.back)}`);
    } else if (a === 'status') steps.push('git status');
    else if (a === 'log') steps.push('git log --oneline --graph -30');
    else throw new Error('action git inconnue');
    const cmd = `__pd_chain @(${steps.map(psq).join(', ')})`;
    return S.createSession({ cwd: m.cwd, cmd, title: 'git · ' + (m.label || a), cols: m.cols, rows: m.rows }).info();
  },
  'sys.info': async () => sysInfo(),
  'update.check': async () => UP.check(),
  // Long: the answer comes at once, the rest as 'update' messages.
  'update.start': async () => {
    const say = (state, text) => { lastUpdate = { state, text }; broadcast({ t: 'update', ...lastUpdate }); };
    UP.apply((t) => say('run', t)).then((r) => {
      if (!r.restart) return say('done', r.notes.join('. '));
      say('restart', 'Redémarrage du service…');
      setTimeout(() => process.exit(0), 1500);       // run-hidden.vbs starts it again
    }, (e) => say('error', e.message));
    return true;
  },
  'sys.power': async (ws, m) => powerAction(m.action),
  'config.get': async () => { const c = { ...getConfig() }; delete c.token; return c; },
  'config.set': async (ws, m) => { const allowed = ['presets', 'favorites', 'projectRoots', 'frameInterval', 'shell']; const patch = {}; for (const k of allowed) if (k in m) patch[k] = m[k]; saveConfigPatch(patch); return true; },
  'app.version': async () => appManifest(),
};

function onWsMessage(ws, raw) {
  let m; try { m = JSON.parse(raw); } catch { return; }
  if (m.t === 'res' && m.rid && tabletPending.has(m.rid)) { const cb = tabletPending.get(m.rid); tabletPending.delete(m.rid); cb(m); return; }
  if (m.t === 'ping') { ws.send(JSON.stringify({ t: 'pong', ts: m.ts })); return; }
  const h = handlers[m.t];
  if (!h) { if (m.rid) ws.send(JSON.stringify({ t: 'res', rid: m.rid, error: 'inconnu: ' + m.t })); return; }
  Promise.resolve().then(() => h(ws, m)).then(
    (data) => { if (m.rid && ws.readyState === 1) ws.send(JSON.stringify({ t: 'res', rid: m.rid, data })); },
    (e) => { log('ws error', m.t, e.message); if (m.rid && ws.readyState === 1) ws.send(JSON.stringify({ t: 'res', rid: m.rid, error: e.message })); });
}

// ------------------------------------------------------------ pushes
let listTimer = null;
function pushSessions() {
  if (listTimer) return;
  listTimer = setTimeout(() => {
    listTimer = null;
    broadcast({ t: 'sessions', list: allSessions() });
  }, 400);
}
S.events.on('changed', pushSessions);
S.events.on('removed', pushSessions);
PT.events.on('changed', pushSessions);
I.inboxEvents.on('changed', (it) => broadcast({ t: 'inbox', item: it, unread: I.list().filter(x => !x.read).length }));
G.gitEvents.on('progress', (p) => broadcast({ t: 'git', ...p }));
F.jobs.on('job', (job) => broadcast({ t: 'job', job }));

// ------------------------------------------------------------ start
const server = http.createServer((req, res) => { handleHttp(req, res).catch(e => { try { sendJson(res, 500, { error: e.message }); } catch {} }); });
const wss = new WebSocketServer({ noServer: true, perMessageDeflate: { threshold: 256, zlibDeflateOptions: { level: 6 } }, maxPayload: 50 * 1024 * 1024 });

server.on('upgrade', (req, socket, head) => {
  const url = new URL(req.url, 'http://x');
  if (url.pathname !== '/ws' || !allowedAddr(req.socket.remoteAddress) || !authed(req, url)) {
    socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n'); socket.destroy(); return;
  }
  wss.handleUpgrade(req, socket, head, (ws) => {
    ws.remote = req.socket.remoteAddress;
    clients.add(ws);
    ws.isAlive = true;
    ws.on('pong', () => { ws.isAlive = true; });
    ws.on('message', (d) => onWsMessage(ws, d.toString('utf8')));
    ws.on('close', () => { clients.delete(ws); S.detachAll(ws); PT.detachAll(ws); log('client closed', ws.kind || '?', ws.remote); });
    ws.on('error', () => {});
  });
});

// Drop dead connections (tablet asleep, lost network).
setInterval(() => {
  for (const ws of clients) {
    if (!ws.isAlive) { ws.terminate(); continue; }
    ws.isAlive = false;
    try { ws.ping(); } catch {}
  }
}, 30000).unref();

server.listen(cfg.port, '0.0.0.0', () => {
  log(`Paper Desk daemon on :${cfg.port} (data: ${path.dirname(path.join(CACHE_DIR, '..'))})`);
});
server.on('error', (e) => { log('server error', e.message); process.exit(1); });

keepAwake();
PT.start(5000);

// Clipboard history: everything copied on the PC (Ctrl+C anywhere) is kept,
// so it can be pasted from the tablet later.
let clipSeq = 0;
async function watchClipboard() {
  try {
    const seq = await PT.call({ op: 'clipseq' });
    if (seq !== clipSeq) {
      const first = clipSeq === 0;
      clipSeq = seq;
      const c = await PT.call({ op: 'clip' });
      const text = (c.text || '').slice(0, 100000);
      if (!first && !c.secret && (text.trim() || c.files.length)) {
        const st = getState();
        const prev = (st.clips || [])[0];
        const same = prev && prev.text === text && JSON.stringify(prev.files || []) === JSON.stringify(c.files);
        if (!same) {
          st.clips = [{ at: Date.now(), text: c.files.length ? '' : text, files: c.files, from: 'pc' },
            ...(st.clips || []).filter(x => !(text && x.text === text))].slice(0, 60);
          saveState();
          broadcast({ t: 'clip' });
        }
      }
    }
  } catch {}
  setTimeout(watchClipboard, 2000);
}
watchClipboard();

process.on('uncaughtException', (e) => log('uncaught', e.stack || e.message));
process.on('unhandledRejection', (e) => log('unhandled', (e && e.stack) || String(e)));
