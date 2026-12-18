// Turns PDFs and images into tablet-sized pictures (PyMuPDF helper process),
// and web pages into PDFs or screenshots (headless Chrome / Edge).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import readline from 'node:readline';
import { PC_DIR, CACHE_DIR, log } from './config.js';

let proc = null;
let seq = 0;
const pending = new Map();

function helper() {
  if (proc && !proc.killed && proc.exitCode === null) return proc;
  proc = spawn('python', ['-I', path.join(PC_DIR, 'python', 'render.py')], { windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
  const rl = readline.createInterface({ input: proc.stdout });
  rl.on('line', (line) => {
    let r; try { r = JSON.parse(line); } catch { return; }
    const p = pending.get(r.id);
    if (!p) return;
    pending.delete(r.id);
    if (r.error) p.reject(new Error(r.error)); else p.resolve(r);
  });
  proc.stderr.on('data', d => log('render.py', d.toString().trim()));
  proc.on('exit', () => {
    for (const p of pending.values()) p.reject(new Error('render helper exited'));
    pending.clear();
  });
  return proc;
}

function call(req, timeout = 60000) {
  return new Promise((resolve, reject) => {
    const id = ++seq;
    const t = setTimeout(() => { pending.delete(id); reject(new Error('render timeout')); }, timeout);
    pending.set(id, { resolve: (v) => { clearTimeout(t); resolve(v); }, reject: (e) => { clearTimeout(t); reject(e); } });
    helper().stdin.write(JSON.stringify({ ...req, id }) + '\n');
  });
}

function cacheKey(...parts) {
  return crypto.createHash('sha1').update(parts.join('|')).digest('hex');
}

export async function pdfInfo(file) {
  return call({ op: 'info', path: file });
}

// Render one PDF page at the requested width; cached by file mtime.
export async function pdfPage(file, page, width = 1620, fmt = 'png') {
  const st = fs.statSync(file);
  const out = path.join(CACHE_DIR, cacheKey(file, st.mtimeMs, page, width, fmt) + '.' + fmt);
  if (fs.existsSync(out)) return out;
  await call({ op: 'render', path: file, page, width, out, fmt });
  return out;
}

// Downscale an image for the tablet; small images are served as they are.
export async function imageFit(file, width = 1620) {
  const st = fs.statSync(file);
  const ext = path.extname(file).toLowerCase();
  if (st.size < 400 * 1024 && ['.png', '.jpg', '.jpeg'].includes(ext)) return file;
  const out = path.join(CACHE_DIR, cacheKey(file, st.mtimeMs, width) + '.png');
  if (fs.existsSync(out)) return out;
  try {
    await call({ op: 'image', path: file, width, out, fmt: 'png' });
    return out;
  } catch (e) {
    log('imageFit', e.message);
    return file;
  }
}

export function chromePath() {
  const cands = [
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
    path.join(process.env.LOCALAPPDATA || '', 'Google\\Chrome\\Application\\chrome.exe'),
    'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
    'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
  ];
  return cands.find(c => c && fs.existsSync(c));
}

function runChrome(args, timeout = 60000) {
  const exe = chromePath();
  if (!exe) throw new Error('Chrome/Edge introuvable');
  const profile = path.join(CACHE_DIR, 'chrome-profile');
  return new Promise((resolve, reject) => {
    const p = spawn(exe, ['--headless=new', '--disable-gpu', '--hide-scrollbars', '--blink-settings=preferredColorScheme=1', '--no-first-run', `--user-data-dir=${profile}`, ...args], { windowsHide: true });
    let err = '';
    p.stderr.on('data', d => err += d);
    const t = setTimeout(() => { p.kill(); reject(new Error('Chrome timeout')); }, timeout);
    p.on('close', (code) => { clearTimeout(t); resolve({ code, err }); });
    p.on('error', (e) => { clearTimeout(t); reject(e); });
  });
}

function toUrl(target) {
  if (/^[a-z]+:\/\//i.test(target)) return target;
  if (/^localhost(:\d+)?/i.test(target)) return 'http://' + target;
  return 'file:///' + path.resolve(target).replace(/\\/g, '/');
}

// Screenshot of a web page (works with the screens off: headless).
export async function urlScreenshot(target, out, { width = 1620, height = 2160, waitMs = 1500 } = {}) {
  await runChrome([`--screenshot=${out}`, `--window-size=${width},${height}`, `--virtual-time-budget=${waitMs}`, toUrl(target)]);
  if (!fs.existsSync(out)) throw new Error('capture échouée');
  return out;
}

// Whole page as a PDF (paginated, full length).
export async function urlToPdf(target, out) {
  await runChrome([`--print-to-pdf=${out}`, '--no-pdf-header-footer', '--virtual-time-budget=2000', toUrl(target)]);
  if (!fs.existsSync(out)) throw new Error('conversion PDF échouée');
  return out;
}
