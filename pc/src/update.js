// Updates Paper Desk on this PC, from the tablet ("Tout mettre à jour") or by
// hand:  node src/update.js
//
// New commits are fetched on the current branch, what changed is built, and the
// new version is started aside, on another port with its own data. Only if it
// answers is the service stopped: run-hidden.vbs starts it again 3 s later.
// Otherwise everything is put back and the running service is not touched.
import { spawn, spawnSync, execFileSync } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PC_DIR, REPO_DIR, DATA_DIR, HOME, getConfig, log } from './config.js';
import { GIT } from './gitexe.js';

const BUILT = path.join(DATA_DIR, 'built.json');       // what the binaries were built from
const HELPER = path.join(PC_DIR, 'bin', 'consolehelper.exe');
const RELAY = path.join(REPO_DIR, 'tablet', 'app', 'backend', 'entry');

function exec(file, args, { cwd = REPO_DIR, timeout = 60000, env, shell } = {}) {
  return new Promise((resolve) => {
    const p = spawn(file, args, { cwd, windowsHide: true, shell, env: { ...process.env, GIT_TERMINAL_PROMPT: '0', GCM_INTERACTIVE: 'never', LC_ALL: 'C.UTF-8', ...env } });
    let out = '', err = '';
    const t = setTimeout(() => { err += '\ndélai dépassé'; p.kill(); }, timeout);
    p.stdout.on('data', (d) => { out += d; }); p.stderr.on('data', (d) => { err += d; });
    p.on('error', (e) => { clearTimeout(t); resolve({ code: -1, out, err: e.message }); });
    p.on('close', (code) => { clearTimeout(t); resolve({ code: code ?? -2, out: out.trim(), err: err.trim() }); });
  });
}
async function git(...args) {
  const r = await exec(GIT, args);
  if (r.code !== 0) throw new Error(`git ${args[0]} : ${(r.err || r.out).split('\n').slice(-3).join(' ').slice(0, 300)}`);
  return r.out;
}
const treeOf = (p) => git('rev-parse', 'HEAD:' + p).catch(() => '');

let running = '';
try { running = execFileSync(GIT, ['rev-parse', 'HEAD'], { cwd: REPO_DIR, encoding: 'utf8', windowsHide: true, stdio: 'pipe' }).trim(); } catch {}
export const runningRev = () => running.slice(0, 7);

// Real local changes, line endings aside.
async function localChanges() {
  return [...(await git('diff', '--ignore-cr-at-eol', 'HEAD')).matchAll(/^diff --git a\/(.+?) b\//gm)].map((m) => m[1]);
}

export async function check() {
  await git('fetch', '--quiet');
  const news = await git('log', '--format=%s', '-30', 'HEAD..@{u}');
  return { branch: await git('rev-parse', '--abbrev-ref', 'HEAD'), running: runningRev(), restart: (await git('rev-parse', 'HEAD')) !== running,
    news: news ? news.split('\n') : [], changes: await localChanges() };
}

function goExe() {
  for (const p of [path.join(HOME, 'tools', 'go', 'bin', 'go.exe'), path.join(process.env.ProgramFiles || 'C:\\Program Files', 'Go', 'bin', 'go.exe')]) if (fs.existsSync(p)) return p;
  return spawnSync('go', ['version'], { windowsHide: true }).status === 0 ? 'go' : '';
}

const freePort = () => new Promise((res, rej) => { const s = net.createServer(); s.on('error', rej); s.listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => res(port)); }); });

// Starts the version on disk next to the running one; throws if it does not answer.
export async function trial() {
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'paperdesk-essai-'));
  const port = await freePort(), token = 'essai' + Math.random().toString(36).slice(2);
  fs.writeFileSync(path.join(data, 'config.json'), JSON.stringify({ port, token, allow: ['127.0.0.1/32'], projectRoots: [] }));
  const p = spawn(process.execPath, [path.join(PC_DIR, 'src', 'main.js')], { cwd: PC_DIR, windowsHide: true, env: { ...process.env, PAPERDESK_DATA: data }, stdio: ['ignore', 'pipe', 'pipe'] });
  let said = '', ended = false;
  p.stdout.on('data', (d) => { said += d; }); p.stderr.on('data', (d) => { said += d; });
  const gone = new Promise((r) => { p.on('close', () => { ended = true; r(); }); });
  p.on('error', (e) => { said += e.message; ended = true; });
  try {
    for (const end = Date.now() + 25000; Date.now() < end && !ended;) {
      await new Promise((r) => setTimeout(r, 300));
      try {
        const r = await fetch(`http://127.0.0.1:${port}/app/manifest?token=${token}`, { signal: AbortSignal.timeout(3000) });
        if (r.ok && Array.isArray(await r.json())) return;
      } catch {}
    }
    throw new Error('la nouvelle version ne démarre pas : ' + (said.match(/^.*Error.*$/m)?.[0] || said.trim().split('\n').pop() || 'aucune réponse').replaceAll(token, '…').slice(0, 300));
  } finally {
    if (!ended) spawnSync('taskkill', ['/PID', String(p.pid), '/T', '/F'], { windowsHide: true });
    await Promise.race([gone, new Promise((r) => setTimeout(r, 3000))]);
    try { fs.rmSync(data, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch {}
  }
}

let busy = false;
// say(text): progress. Returns { restart, rev, notes }.
export async function apply(say = () => {}) {
  if (busy) throw new Error('une mise à jour est déjà en cours');
  busy = true;
  let before = '';
  const undo = [];
  try {
    say('Recherche de la nouvelle version…');
    const changes = await localChanges();
    if (changes.length) throw new Error('fichiers modifiés sur le PC, rien n’a été touché : ' + changes.slice(0, 5).join(', '));
    before = await git('rev-parse', 'HEAD');
    await git('fetch', '--quiet');
    if (await git('rev-list', 'HEAD..@{u}', '-1')) { say('Installation des fichiers…'); await git('merge', '--ff-only', '--quiet', '@{u}'); }
    const head = await git('rev-parse', 'HEAD'), notes = [];

    let built = {}; try { built = JSON.parse(fs.readFileSync(BUILT, 'utf8')); } catch {}
    const now = { helper: await treeOf('pc/consolehelper'), relay: await treeOf('tablet/backend'), deps: await treeOf('pc/package-lock.json') };
    if (built.deps && built.deps !== now.deps) {
      say('Installation des dépendances…');
      const r = await exec('npm', ['install', '--no-audit', '--no-fund'], { cwd: PC_DIR, timeout: 300000, shell: true });
      if (r.code !== 0) throw new Error('npm : ' + r.err.split('\n').slice(-2).join(' ').slice(0, 300));
    }
    const wantHelper = built.helper !== now.helper || !fs.existsSync(HELPER), wantRelay = built.relay !== now.relay || !fs.existsSync(RELAY);
    if (wantHelper || wantRelay) {
      const go = goExe();
      const build = async (dir, out, os_, arch) => {
        const r = await exec(go, ['build', '-trimpath', '-ldflags=-s -w', '-o', out, '.'], { cwd: dir, timeout: 300000, env: { GOOS: os_, GOARCH: arch, CGO_ENABLED: '0' } });
        if (r.code !== 0) throw new Error('compilation : ' + r.err.slice(0, 300));
      };
      const swap = (file) => {          // a program in use can be renamed, not overwritten
        const old = file + '.old';
        try { fs.rmSync(old, { force: true }); } catch {}
        const spare = fs.existsSync(old) ? old + Date.now() : old, had = fs.existsSync(file);
        if (had) fs.renameSync(file, spare);
        fs.renameSync(file + '.tmp', file);
        undo.push(() => { fs.rmSync(file, { force: true }); if (had) fs.renameSync(spare, file); });
      };
      if (!go) {
        notes.push('Go est absent de ce PC : programmes non recompilés');
        now.helper = built.helper; now.relay = built.relay;
      } else {
        if (wantHelper) { say('Compilation de l’assistant console…'); await build(path.join(PC_DIR, 'consolehelper'), HELPER + '.tmp', 'windows', 'amd64'); swap(HELPER); }
        if (wantRelay) { say('Compilation du relais de la tablette…'); await build(path.join(REPO_DIR, 'tablet', 'backend'), RELAY + '.tmp', 'linux', 'arm64'); swap(RELAY); }
      }
    }
    const restart = head !== running || (wantHelper && !!goExe());
    if (restart) { say('Essai de la nouvelle version…'); await trial(); }
    fs.writeFileSync(BUILT, JSON.stringify(now));
    log('update', before.slice(0, 7), '->', head.slice(0, 7), notes);
    return { restart, rev: head.slice(0, 7), notes };
  } catch (e) {
    for (const f of undo.reverse()) try { f(); } catch (x) { log('update undo', x.message); }
    if (before && (await git('rev-parse', 'HEAD').catch(() => before)) !== before) await git('reset', '--keep', before).catch((x) => log('update reset', x.message));
    log('update failed', e.message);
    throw e;
  } finally { busy = false; }
}

// ------------------------------------------------------------ by hand
if (process.argv[1] && path.resolve(process.argv[1]).toLowerCase() === fileURLToPath(import.meta.url).toLowerCase()) {
  running = '';      // this process is not the service: always finish with a restart
  try {
    const r = await apply((t) => console.log(t));
    for (const n of r.notes) console.log('Note : ' + n);
    const { port } = getConfig();
    console.log(`Version ${r.rev} prête. Redémarrage du service…`);
    const script = `$c = Get-NetTCPConnection -LocalPort ${port} -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($c.OwningProcess)"; if ($p.CommandLine -match 'src[\\\\/]main\\.js') { Stop-Process -Id $p.ProcessId -Force; 'arrete' } else { 'autre programme sur le port' } } else { 'aucun service' }`;
    console.log(execFileSync('powershell', ['-NoProfile', '-Command', script], { encoding: 'utf8', windowsHide: true }).trim());
    process.exit(0);
  } catch (e) { console.error('ÉCHEC : ' + e.message + '\nLe service en cours n’a pas été touché.'); process.exit(1); }
}
