// Projects (folders you work in), what can be launched in them, their recent
// Claude Code / Codex conversations, and git state.
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import readline from 'node:readline';
import { HOME, getConfig, getState } from './config.js';
import { run } from './winutil.js';
import { GIT, winPath } from './gitexe.js';

// ------------------------------------------------------------ agent conversations
const convCache = new Map(); // file -> { mtime, info }

async function firstLines(file, maxLines = 400, maxBytes = 3 * 1024 * 1024) {
  const lines = [];
  const stream = fs.createReadStream(file, { encoding: 'utf8', end: maxBytes });
  const rl = readline.createInterface({ input: stream, crlfDelay: Infinity });
  for await (const l of rl) { lines.push(l); if (lines.length >= maxLines) break; }
  rl.close(); stream.destroy();
  return lines;
}

function textOf(content) {
  if (typeof content === 'string') return content;
  if (Array.isArray(content)) return content.map(c => (c && (c.text || (typeof c.content === 'string' ? c.content : ''))) || '').join(' ');
  return '';
}

function cleanPrompt(t) {
  return t.replace(/<[^>]+>[\s\S]*?<\/[^>]+>/g, ' ').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 220);
}

async function claudeConvInfo(file) {
  const st = await fsp.stat(file);
  const c = convCache.get(file);
  if (c && c.mtime === st.mtimeMs) return c.info;
  let cwd = '', prompt = '', title = '';
  try {
    for (const l of await firstLines(file)) {
      if (!l.startsWith('{')) continue;
      let o; try { o = JSON.parse(l); } catch { continue; }
      if (!cwd && o.cwd) cwd = o.cwd;
      if ((o.type === 'summary' && o.summary) || (o.type === 'custom-title' && o.customTitle)) title = o.summary || o.customTitle;
      if (!prompt && o.type === 'user' && o.message && !o.isMeta) {
        const t = cleanPrompt(textOf(o.message.content));
        if (t && !t.startsWith('Caveat:') && !/^\[Request interrupted/.test(t)) prompt = t;
      }
      if (cwd && prompt && title) break;
    }
  } catch {}
  const info = { agent: 'claude', id: path.basename(file, '.jsonl'), cwd, prompt, title, mtime: st.mtimeMs, size: st.size };
  convCache.set(file, { mtime: st.mtimeMs, info });
  return info;
}

export async function claudeConversations({ cwd, limit = 30 } = {}) {
  const root = path.join(HOME, '.claude', 'projects');
  let dirs = [];
  try { dirs = await fsp.readdir(root); } catch { return []; }
  if (cwd) {
    const enc = cwd.replace(/[^a-zA-Z0-9]/g, '-');
    dirs = dirs.filter(d => d.toLowerCase() === enc.toLowerCase());
  } else {
    dirs = dirs.filter(d => !/AppData-Local-Temp/i.test(d));
  }
  const files = [];
  for (const d of dirs) {
    let fl = [];
    try { fl = await fsp.readdir(path.join(root, d)); } catch { continue; }
    for (const f of fl) if (f.endsWith('.jsonl')) {
      const full = path.join(root, d, f);
      try { const st = await fsp.stat(full); if (st.size > 200) files.push({ full, m: st.mtimeMs }); } catch {}
    }
  }
  files.sort((a, b) => b.m - a.m);
  const out = [];
  for (const f of files.slice(0, limit * 2)) {
    const info = await claudeConvInfo(f.full);
    if (info.prompt || info.title) out.push(info);
    if (out.length >= limit) break;
  }
  return out;
}

async function walkFiles(dir, pred, out, depth = 0) {
  let ds; try { ds = await fsp.readdir(dir, { withFileTypes: true }); } catch { return; }
  for (const d of ds) {
    const p = path.join(dir, d.name);
    if (d.isDirectory() && depth < 4) await walkFiles(p, pred, out, depth + 1);
    else if (pred(d.name)) out.push(p);
  }
}

async function codexConvInfo(file) {
  const st = await fsp.stat(file);
  const c = convCache.get(file);
  if (c && c.mtime === st.mtimeMs) return c.info;
  let cwd = '', prompt = '', id = '';
  try {
    for (const l of await firstLines(file, 200)) {
      let o; try { o = JSON.parse(l); } catch { continue; }
      if (o.type === 'session_meta' && o.payload) { cwd = o.payload.cwd || cwd; id = o.payload.id || id; }
      const p = o.payload;
      if (!prompt && p && p.type === 'message' && p.role === 'user') {
        const t = cleanPrompt(textOf(p.content));
        if (t && !/^(# AGENTS\.md|<environment_context|<user_instructions)/.test(textOf(p.content).trim())) prompt = t;
      }
      if (!prompt && o.type === 'event_msg' && p && p.type === 'user_message' && p.message) prompt = cleanPrompt(p.message);
      if (cwd && prompt) break;
    }
  } catch {}
  const info = { agent: 'codex', id, cwd, prompt, title: '', mtime: st.mtimeMs, size: st.size };
  convCache.set(file, { mtime: st.mtimeMs, info });
  return info;
}

export async function codexConversations({ cwd, limit = 20 } = {}) {
  const files = [];
  await walkFiles(path.join(HOME, '.codex', 'sessions'), n => n.startsWith('rollout-') && n.endsWith('.jsonl'), files);
  const withM = [];
  for (const f of files) { try { withM.push({ f, m: (await fsp.stat(f)).mtimeMs }); } catch {} }
  withM.sort((a, b) => b.m - a.m);
  const out = [];
  for (const { f } of withM.slice(0, 150)) {
    const info = await codexConvInfo(f);
    if (!info.id || !info.prompt) continue;
    if (cwd && info.cwd.toLowerCase() !== cwd.toLowerCase()) continue;
    out.push(info);
    if (out.length >= limit) break;
  }
  return out;
}

// ------------------------------------------------------------ projects
let projCache = { at: 0, data: [] };
export function invalidateProjects() { projCache.at = 0; }

export async function projects() {
  if (Date.now() - projCache.at < 20000) return projCache.data;
  const map = new Map();
  const add = (p, src, t = 0) => {
    if (!p) return;
    p = path.resolve(p);   // one spelling per folder (C:/a/b/ and C:\a\b are the same)
    if (!fs.existsSync(p)) return;
    const k = p.toLowerCase();
    if (k === HOME.toLowerCase() || /\\appdata\\/i.test(k)) return;
    const cur = map.get(k) || { path: p, name: path.basename(p) || p, last: 0, sources: [] };
    cur.last = Math.max(cur.last, t);
    if (!cur.sources.includes(src)) cur.sources.push(src);
    map.set(k, cur);
  };
  for (const root of getConfig().projectRoots) {
    let ds = []; try { ds = await fsp.readdir(root, { withFileTypes: true }); } catch {}
    for (const d of ds) {
      if (!d.isDirectory() || d.name.startsWith('.') || d.name.startsWith('$')) continue;
      const p = path.join(root, d.name);
      if (!fs.existsSync(path.join(p, '.git')) && !fs.existsSync(path.join(p, 'package.json')) && root.endsWith('Documents')) continue;
      let t = 0; try { t = (await fsp.stat(p)).mtimeMs; } catch {}
      add(p, 'dossier', t);
    }
  }
  for (const c of await claudeConversations({ limit: 120 })) add(c.cwd, 'claude', c.mtime);
  const st = getState();
  for (const d of st.recentDirs || []) add(d, 'récent', Date.now() - 1);
  for (const f of getConfig().favorites || []) add(f, 'favori', Date.now());
  const data = [...map.values()].map(p => ({ ...p, git: fs.existsSync(path.join(p.path, '.git')), fav: (getConfig().favorites || []).some(f => f.toLowerCase() === p.path.toLowerCase()) }));
  data.sort((a, b) => (b.fav - a.fav) || (b.last - a.last));
  projCache = { at: Date.now(), data };
  return data;
}

// ------------------------------------------------------------ PowerShell history
let histCache = { at: 0, data: [] };
export function frequentCommands(limit = 40) {
  if (Date.now() - histCache.at < 60000) return histCache.data.slice(0, limit);
  const f = path.join(process.env.APPDATA || '', 'Microsoft', 'Windows', 'PowerShell', 'PSReadLine', 'ConsoleHost_history.txt');
  let lines = [];
  try { lines = fs.readFileSync(f, 'utf8').split(/\r?\n/); } catch {}
  const recent = lines.slice(-4000);
  const score = new Map();
  recent.forEach((l, i) => {
    const c = l.trim();
    if (c.length < 3 || c.length > 200 || /^(cd|ls|dir|clear|cls|exit|y|n)\b/i.test(c) && c.length < 12) return;
    if (/password|token|secret|apikey|api_key/i.test(c)) return;
    const s = score.get(c) || { c, n: 0, last: 0 };
    s.n++; s.last = i;
    score.set(c, s);
  });
  const data = [...score.values()].map(s => ({ ...s, w: s.n + s.last / 400 })).sort((a, b) => b.w - a.w).map(({ c, n }) => ({ c, n }));
  histCache = { at: Date.now(), data };
  return data.slice(0, limit);
}

// ------------------------------------------------------------ launchers for a folder
export async function launchers(cwd) {
  const cfg = getConfig();
  const res = { cwd, presets: cfg.presets, scripts: [], venv: '', compose: false, recent: [], frequent: frequentCommands(25), claude: [], codex: [] };
  try {
    const pkg = JSON.parse(await fsp.readFile(path.join(cwd, 'package.json'), 'utf8'));
    const runner = fs.existsSync(path.join(cwd, 'bun.lockb')) || fs.existsSync(path.join(cwd, 'bun.lock')) ? 'bun run' : 'npm run';
    res.scripts = Object.keys(pkg.scripts || {}).map(s => ({ name: s, cmd: `${runner} ${s}` }));
  } catch {}
  for (const d of ['env', 'venv', '.venv']) if (fs.existsSync(path.join(cwd, d, 'Scripts', 'Activate.ps1'))) { res.venv = d; break; }
  res.compose = ['docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml'].some(f => fs.existsSync(path.join(cwd, f)));
  try {
    const py = (await fsp.readdir(cwd)).filter(f => f.endsWith('.py')).slice(0, 12);
    res.python = py;
  } catch { res.python = []; }
  const st = getState();
  res.recent = ((st.dirCommands || {})[cwd.toLowerCase()] || []).slice(0, 15);
  res.claude = (await claudeConversations({ cwd, limit: 8 })).map(c => ({ id: c.id, prompt: c.prompt, title: c.title, mtime: c.mtime }));
  res.codex = (await codexConversations({ cwd, limit: 5 })).map(c => ({ id: c.id, prompt: c.prompt, mtime: c.mtime }));
  return res;
}

// ------------------------------------------------------------ git
export async function gitInfo(cwd) {
  const g = (...args) => run(GIT, args, { cwd, timeout: 15000 });
  const top = await g('rev-parse', '--show-toplevel');
  if (top.code !== 0) return { repo: false };
  const root = winPath(top.stdout);
  const [branch, status, logOut, branches, remotes] = await Promise.all([
    g('rev-parse', '--abbrev-ref', 'HEAD'),
    g('status', '--porcelain=v1', '-b', '--untracked-files=normal'),
    g('log', '-12', '--pretty=format:%h%x09%an%x09%ar%x09%s'),
    g('branch', '--format=%(refname:short)%09%(upstream:short)%09%(upstream:track)%09%(committerdate:relative)'),
    g('remote'),
  ]);
  const lines = status.stdout.split('\n').filter(Boolean);
  const head = lines.shift() || '';
  const ab = /\[(?:ahead (\d+))?(?:, )?(?:behind (\d+))?\]/.exec(head) || [];
  const files = lines.map(l => ({ x: l[0], y: l[1], path: l.slice(3) }));
  return {
    repo: true, root, branch: branch.stdout.trim(), upstream: (/\.\.\.(\S+)/.exec(head) || [])[1] || '',
    ahead: +(ab[1] || 0), behind: +(ab[2] || 0),
    files: files.slice(0, 200), changed: files.length,
    staged: files.filter(f => f.x !== ' ' && f.x !== '?').length,
    untracked: files.filter(f => f.x === '?').length,
    log: logOut.stdout.split('\n').filter(Boolean).map(l => { const [h, a, r, ...s] = l.split('\t'); return { h, a, r, s: s.join('\t') }; }),
    branches: branches.stdout.split('\n').filter(Boolean).map(l => { const [name, up, track, date] = l.split('\t'); return { name, up, track, date }; }),
    remotes: remotes.stdout.split('\n').filter(Boolean),
  };
}

export async function gitDiff(cwd, file) {
  const args = ['diff', '--no-color', '--stat=100'];
  const stat = await run(GIT, args, { cwd });
  const d = await run(GIT, file ? ['diff', '--no-color', '--', file] : ['diff', '--no-color'], { cwd });
  let text = d.stdout;
  if (!text.trim() && file) text = (await run(GIT, ['diff', '--no-color', '--cached', '--', file], { cwd })).stdout;
  return { stat: stat.stdout, diff: text.slice(0, 400000) };
}
