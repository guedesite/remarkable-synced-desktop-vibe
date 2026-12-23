// File system operations for the tablet's file manager.
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import { EventEmitter } from 'node:events';
import { recycle } from './winutil.js';
import { HOME, log } from './config.js';

export const jobs = new EventEmitter();
let jobSeq = 0;
const activeJobs = new Map();

// Asks Windows directly (a PowerShell for this took seconds). A network drive
// that does not answer is left out, and not asked again while it hangs.
const driveAsk = new Map();
export async function drives() {
  const one = (l) => {
    if (!driveAsk.has(l)) driveAsk.set(l, fsp.statfs(l + ':\\').then(
      (s) => ({ name: l, root: l + ':\\', free: s.bavail * s.bsize, used: (s.blocks - s.bfree) * s.bsize }), () => null).finally(() => driveAsk.delete(l)));
    return Promise.race([driveAsk.get(l), new Promise((r) => setTimeout(r, 800, null))]);
  };
  const found = (await Promise.all([...'CDEFGHIJKLMNOPQRSTUVWXYZ'].map(one))).filter(Boolean);
  return found.length ? found : [{ name: 'C', root: 'C:\\' }];
}

export function places() {
  const p = (x) => path.join(HOME, x);
  return [
    { name: 'Bureau', path: p('Desktop') },
    { name: 'Téléchargements', path: p('Downloads') },
    { name: 'Documents', path: p('Documents') },
    { name: 'Images', path: p('Pictures') },
    { name: 'Dossier perso', path: HOME },
  ].filter(x => fs.existsSync(x.path));
}

const HIDDEN = new Set(['desktop.ini', 'thumbs.db', 'ntuser.dat']);

export async function list(dir, { hidden = false } = {}) {
  dir = path.resolve(dir);
  const dirents = await fsp.readdir(dir, { withFileTypes: true });
  const entries = [];
  let hiddenCount = 0;
  await Promise.all(dirents.map(async (d) => {
    const name = d.name;
    if (!hidden && (HIDDEN.has(name.toLowerCase()) || name.startsWith('$') || /^ntuser\./i.test(name))) return;
    // Tool folders (.cursor, .docker…) fill a home folder and push Documents
    // several screens down: hide them unless "show hidden" is on.
    if (!hidden && name.startsWith('.')) { hiddenCount++; return; }
    const full = path.join(dir, name);
    let st = null;
    try { st = await fsp.stat(full); } catch { if (!d.isSymbolicLink()) return; }
    entries.push({
      n: name,
      d: st ? st.isDirectory() : d.isDirectory(),
      s: st && !st.isDirectory() ? st.size : 0,
      m: st ? Math.round(st.mtimeMs) : 0,
      h: name.startsWith('.') ? 1 : 0,
    });
  }));
  entries.sort((a, b) => (b.d - a.d) || a.n.localeCompare(b.n, 'fr', { numeric: true, sensitivity: 'base' }));
  const parent = path.dirname(dir);
  return { path: dir, parent: parent === dir ? '' : parent, entries, hiddenCount, git: fs.existsSync(path.join(dir, '.git')) };
}

const TEXT_EXT = new Set(['txt', 'md', 'markdown', 'json', 'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'py', 'ps1', 'psm1', 'bat', 'cmd', 'sh',
  'c', 'h', 'cpp', 'hpp', 'cc', 'rs', 'go', 'java', 'kt', 'cs', 'css', 'scss', 'html', 'htm', 'xml', 'yml', 'yaml', 'toml', 'ini', 'cfg',
  'conf', 'env', 'log', 'csv', 'tsv', 'sql', 'gitignore', 'dockerfile', 'makefile', 'gradle', 'properties', 'lua', 'luau', 'rb', 'php',
  'vue', 'svelte', 'qml', 'cmake', 'tex', 'svg', 'lock', 'gitmodules', 'editorconfig', 'prettierrc', 'eslintrc', 'npmrc']);

export function fileKind(p) {
  const base = path.basename(p).toLowerCase();
  const ext = base.includes('.') ? base.split('.').pop() : base;
  if (ext === 'pdf') return 'pdf';
  if (['png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp'].includes(ext)) return 'image';
  if (ext === 'md' || ext === 'markdown') return 'markdown';
  if (TEXT_EXT.has(ext) || base.startsWith('.env')) return 'text';
  if (['html', 'htm'].includes(ext)) return 'html';
  return 'binary';
}

export async function readText(p, max = 2 * 1024 * 1024) {
  const st = await fsp.stat(p);
  const fd = await fsp.open(p, 'r');
  try {
    const len = Math.min(st.size, max);
    const buf = Buffer.alloc(len);
    await fd.read(buf, 0, len, 0);
    let binary = false;
    for (let i = 0; i < Math.min(len, 8000); i++) if (buf[i] === 0) { binary = true; break; }
    return { path: p, size: st.size, mtime: Math.round(st.mtimeMs), truncated: st.size > max, binary, text: binary ? '' : buf.toString('utf8') };
  } finally { await fd.close(); }
}

export async function writeText(p, text, expectedMtime) {
  if (expectedMtime) {
    try {
      const st = await fsp.stat(p);
      if (Math.abs(Math.round(st.mtimeMs) - expectedMtime) > 2) throw new Error('Le fichier a été modifié sur le PC depuis son ouverture.');
    } catch (e) { if (e.code !== 'ENOENT') throw e; }
  }
  await fsp.writeFile(p, text, 'utf8');
  const st = await fsp.stat(p);
  return { mtime: Math.round(st.mtimeMs) };
}

function uniqueName(dir, name) {
  let target = path.join(dir, name);
  if (!fs.existsSync(target)) return target;
  const ext = path.extname(name);
  const stem = name.slice(0, name.length - ext.length);
  for (let i = 1; i < 1000; i++) {
    target = path.join(dir, `${stem} (${i === 1 ? 'copie' : 'copie ' + i})${ext}`);
    if (!fs.existsSync(target)) return target;
  }
  return target;
}

// Copy or move files into a folder, as a background job with progress.
export function transfer(op, sources, destDir) {
  const id = ++jobSeq;
  const job = { id, op, sources, destDir, done: 0, total: sources.length, state: 'running', error: '', current: '' };
  activeJobs.set(id, job);
  jobs.emit('job', { ...job });
  (async () => {
    for (const src of sources) {
      job.current = path.basename(src);
      jobs.emit('job', { ...job });
      try {
        const sameDir = path.resolve(path.dirname(src)).toLowerCase() === path.resolve(destDir).toLowerCase();
        if (op === 'move' && sameDir) { job.done++; continue; }
        const target = uniqueName(destDir, path.basename(src));
        if (op === 'move') {
          try { await fsp.rename(src, target); }
          catch (e) {
            if (e.code !== 'EXDEV') throw e;
            await fsp.cp(src, target, { recursive: true, errorOnExist: true, preserveTimestamps: true });
            await fsp.rm(src, { recursive: true, force: true });
          }
        } else {
          await fsp.cp(src, target, { recursive: true, errorOnExist: true, preserveTimestamps: true });
        }
        job.done++;
      } catch (e) {
        job.error = `${path.basename(src)} : ${e.message}`;
        log('transfer error', job.error);
      }
    }
    job.state = job.error ? 'error' : 'done';
    job.current = '';
    jobs.emit('job', { ...job });
    activeJobs.delete(id);
  })();
  return id;
}

export async function remove(paths) {
  await recycle(paths);
}

export async function mkdir(dir, name) {
  const p = uniqueName(dir, name || 'Nouveau dossier');
  await fsp.mkdir(p);
  return p;
}

export async function rename(p, newName) {
  if (/[\\/:*?"<>|]/.test(newName)) throw new Error('Nom invalide');
  const target = path.join(path.dirname(p), newName);
  if (fs.existsSync(target)) throw new Error('Ce nom existe déjà');
  await fsp.rename(p, target);
  return target;
}

export async function newFile(dir, name) {
  const p = uniqueName(dir, name || 'nouveau.txt');
  await fsp.writeFile(p, '');
  return p;
}

// Name search below a folder (breadth first, bounded).
export async function search(root, query, { limit = 200, maxDirs = 4000 } = {}) {
  const qs = query.toLowerCase().split(/\s+/).filter(Boolean);
  const results = [];
  const queue = [root];
  let seen = 0;
  const skip = new Set(['node_modules', '.git', '$recycle.bin', 'appdata', '.venv', 'venv', 'env', '__pycache__', 'build', 'dist', '.next', '.gradle', 'target']);
  while (queue.length && results.length < limit && seen < maxDirs) {
    const dir = queue.shift();
    seen++;
    let ds;
    try { ds = await fsp.readdir(dir, { withFileTypes: true }); } catch { continue; }
    for (const d of ds) {
      const n = d.name.toLowerCase();
      const full = path.join(dir, d.name);
      if (qs.every(x => n.includes(x))) results.push({ path: full, n: d.name, d: d.isDirectory() });
      if (d.isDirectory() && !skip.has(n) && !n.startsWith('.')) queue.push(full);
      if (results.length >= limit) break;
    }
  }
  return results;
}

export function statSafe(p) { try { return fs.statSync(p); } catch { return null; } }

export const tmpDir = os.tmpdir();
