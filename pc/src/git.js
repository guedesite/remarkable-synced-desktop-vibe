// Git for the tablet's Git page: state, diffs, history, and the usual actions.
// Actions run here, without a terminal: their progress goes to the tablet as
// "git" messages and their result comes back with the new state.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { log } from './config.js';
import { GIT, winPath } from './gitexe.js';

export const gitEvents = new EventEmitter();   // 'progress' { root, action, text, pct }

const ENV = {
  GIT_TERMINAL_PROMPT: '0', GCM_INTERACTIVE: 'never',   // never wait for a password nobody can type
  GIT_EDITOR: 'true', GIT_MERGE_AUTOEDIT: 'no', GIT_LITERAL_PATHSPECS: '1', GIT_OPTIONAL_LOCKS: '0', LC_ALL: 'C.UTF-8',
};

function git(cwd, args, { input, timeout = 20000, onErr, env } = {}) {
  return new Promise((resolve) => {
    const p = spawn(GIT, ['-c', 'core.quotepath=false', '-c', 'color.ui=false', ...args], { cwd, windowsHide: true, env: { ...process.env, ...ENV, ...env } });
    const out = []; let err = '', timedOut = false;
    const t = setTimeout(() => { timedOut = true; p.kill(); }, timeout);
    p.stdout.on('data', (d) => out.push(d));
    p.stderr.on('data', (d) => { const s = d.toString('utf8'); err += s; if (onErr) onErr(s); });
    p.stdin.on('error', () => {});
    p.on('error', (e) => { clearTimeout(t); resolve({ code: -1, out: '', err: e.message }); });
    p.on('close', (code) => { clearTimeout(t); resolve({ code: timedOut ? -2 : code, out: Buffer.concat(out).toString('utf8'), err: timedOut ? 'délai dépassé' : err }); });
    p.stdin.end(input ?? '');
  });
}

async function rootOf(cwd) {
  if (!cwd || !fs.existsSync(cwd)) throw new Error('dossier introuvable');
  const r = await git(cwd, ['rev-parse', '--show-toplevel']);
  if (r.code === -1) throw new Error('git est introuvable sur le PC');
  return r.code === 0 ? winPath(r.out) : '';
}

// A name coming from the tablet must never be read as an option.
function ref(s) {
  s = String(s || '');
  if (!s || s.startsWith('-') || /[\s~^:?*[\\\x00-\x1f]/.test(s)) throw new Error('nom de branche invalide : ' + s);
  return s;
}
function hash(s) { if (!/^[0-9a-f]{4,64}$/i.test(String(s))) throw new Error('commit invalide'); return String(s); }

// ------------------------------------------------------------ state
export async function status(cwd) {
  const root = await rootOf(cwd);
  if (!root) return { repo: false };
  const [st, dirR, stash, remotes, last] = await Promise.all([
    git(root, ['status', '--porcelain=v2', '-z', '--branch', '--untracked-files=all']),
    git(root, ['rev-parse', '--absolute-git-dir']),
    git(root, ['stash', 'list', '--format=%gs']),
    git(root, ['remote']),
    git(root, ['log', '-1', '--format=%h%x00%s%x00%ct']),
  ]);
  if (st.code !== 0) throw new Error(explain(st.err));
  const res = { repo: true, root, branch: '', detached: false, upstream: '', ahead: 0, behind: 0, files: [], total: 0 };
  const parts = st.out.split('\0');
  for (let i = 0; i < parts.length; i++) {
    const l = parts[i];
    if (l.startsWith('# branch.head ')) { res.branch = l.slice(14); res.detached = res.branch === '(detached)'; }
    else if (l.startsWith('# branch.upstream ')) res.upstream = l.slice(18);
    else if (l.startsWith('# branch.ab ')) { const m = /\+(\d+) -(\d+)/.exec(l); if (m) { res.ahead = +m[1]; res.behind = +m[2]; } }
    else if (l.startsWith('1 ')) { const f = l.split(' '); res.files.push({ p: f.slice(8).join(' '), k: kindOf(f[1]) }); }
    else if (l.startsWith('2 ')) { const f = l.split(' '); res.files.push({ p: f.slice(9).join(' '), k: 'R', o: parts[++i] }); }
    else if (l.startsWith('u ')) { const f = l.split(' '); res.files.push({ p: f.slice(10).join(' '), k: 'U' }); }
    else if (l.startsWith('? ')) res.files.push({ p: l.slice(2), k: '?' });
  }
  res.files.sort((a, b) => (b.k === 'U') - (a.k === 'U') || a.p.localeCompare(b.p, 'fr'));
  res.total = res.files.length;
  res.files = res.files.slice(0, 500);
  const gitDir = winPath(dirR.out);
  const has = (f) => fs.existsSync(path.join(gitDir, f));
  res.busy = has('MERGE_HEAD') ? 'merge' : has('rebase-merge') || has('rebase-apply') ? 'rebase' : has('CHERRY_PICK_HEAD') ? 'cherry-pick' : '';
  res.stashes = stash.out.split('\n').filter(Boolean).slice(0, 20);
  res.remotes = remotes.out.split('\n').filter(Boolean);
  const [h, s, at] = last.out.trim().split('\0');
  res.last = h ? { h, s, at: +at * 1000 } : null;
  try { res.fetched = Math.round(fs.statSync(path.join(gitDir, 'FETCH_HEAD')).mtimeMs); } catch { res.fetched = 0; }
  return res;
}
function kindOf(xy) {
  if (xy.includes('D')) return 'D';
  if (xy.includes('A')) return 'A';
  return 'M';
}

// ------------------------------------------------------------ diffs
const MAX_LINES = 2500;
// Lines as [kind, text]: '@' section, '+', '-', ' '.
function parseDiff(text) {
  const lines = []; let binary = false, more = 0, inHunk = false, add = 0, del = 0;
  for (const l of text.split('\n')) {
    if (l.startsWith('diff --git')) { inHunk = false; continue; }
    if (l.startsWith('Binary files')) { binary = true; continue; }
    if (l.startsWith('@@')) { inHunk = true; const m = /^@@+ -(\d+)\S* \+(\d+)\S* @@+ ?(.*)$/.exec(l); push('@', m ? `ligne ${m[2]}${m[3] ? '  ' + m[3] : ''}` : l); continue; }
    if (!inHunk || !l || l[0] === '\\') continue;
    if (l[0] === '+') add++; else if (l[0] === '-') del++;
    push(l[0], l.slice(1).replace(/\r$/, '').replace(/\t/g, '    '));
  }
  function push(k, t) { if (lines.length < MAX_LINES) lines.push([k, t.length > 600 ? t.slice(0, 600) + '…' : t]); else more++; }
  return { lines, binary, more, add, del };
}

export async function fileDiff(cwd, { file, old, kind, commit }) {
  const root = await rootOf(cwd);
  const files = old ? [old, file] : [file];
  let r;
  if (commit) r = await git(root, ['show', '--format=', '-M', '--first-parent', '-m', hash(commit), '--', ...files]);
  else if (kind === '?') r = await git(root, ['diff', '--no-index', '--', '/dev/null', file]);
  else {
    r = await git(root, ['diff', '-M', 'HEAD', '--', ...files]);
    if (r.code !== 0) r = await git(root, ['diff', '-M', '--cached', '--', ...files]);   // no commit yet
  }
  return parseDiff(r.out);
}

// ------------------------------------------------------------ history
export async function history(cwd, { skip = 0, count = 40 } = {}) {
  const root = await rootOf(cwd);
  const [r, up] = await Promise.all([
    git(root, ['log', `--skip=${skip | 0}`, `-${Math.min(200, count | 0)}`, '--format=%h%x00%an%x00%ct%x00%s%x00%D%x1e']),
    git(root, ['rev-list', '--abbrev-commit', '-500', '@{upstream}..HEAD']),
  ]);
  const local = new Set(up.code === 0 ? up.out.split('\n').filter(Boolean) : []);
  const list = r.out.split('\x1e').map((x) => x.replace(/^\n/, '')).filter(Boolean)
    .map((l) => { const [h, a, at, s, d] = l.split('\0'); return { h, a, at: +at * 1000, s, refs: d ? d.split(', ') : [], local: local.has(h) }; });
  return { list, more: list.length === Math.min(200, count | 0) };
}

export async function commitInfo(cwd, h) {
  const root = await rootOf(cwd);
  const [msg, files] = await Promise.all([
    git(root, ['show', '-s', '--format=%h%x00%an%x00%ct%x00%B', hash(h)]),
    git(root, ['show', '--format=', '--name-status', '-z', '-M', '--first-parent', '-m', hash(h)]),
  ]);
  if (msg.code !== 0) throw new Error(explain(msg.err));
  const [id, a, at, body] = msg.out.split('\0');
  const f = files.out.split('\0'), list = [];
  for (let i = 0; i < f.length && f[i]; i++) {
    const k = f[i].trim()[0];
    if (k === 'R' || k === 'C') { list.push({ k: 'R', o: f[i + 1], p: f[i + 2] }); i += 2; } else { list.push({ k, p: f[i + 1] }); i++; }
  }
  return { h: id, a, at: +at * 1000, body: body.trim(), files: list.slice(0, 500), total: list.length };
}

export async function branches(cwd) {
  const root = await rootOf(cwd);
  const r = await git(root, ['for-each-ref', '--sort=-committerdate', '--format=%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(committerdate:unix)%00%(HEAD)%00%(contents:subject)', 'refs/heads', 'refs/remotes']);
  const local = [], remote = [];
  for (const l of r.out.split('\n').filter(Boolean)) {
    const [full, up, track, at, head, s] = l.split('\0');
    if (full.startsWith('refs/heads/')) local.push({ name: full.slice(11), up, track, at: +at * 1000, head: head === '*', s });
    else if (!full.endsWith('/HEAD')) remote.push({ name: full.slice(13), at: +at * 1000, s });
  }
  const have = new Set(local.map((b) => b.up));
  return { local, remote: remote.filter((b) => !have.has(b.name)).slice(0, 200) };
}

// ------------------------------------------------------------ actions
// Git's own words, in French, for what really happens on the road.
export function explain(err) {
  const e = String(err || '').trim();
  if (/could not read Username|Authentication failed|terminal prompts disabled|Permission denied \(publickey/i.test(e)) return 'Git n’a pas pu s’identifier auprès du serveur. Connectez-vous une fois sur le PC (git push dans un terminal).';
  if (/Could not resolve host|unable to access|Connection (timed out|refused)/i.test(e)) return 'Le PC n’arrive pas à joindre le serveur Git.';
  if (/\[rejected\]|non-fast-forward|fetch first/i.test(e)) return 'Le serveur a des commits que vous n’avez pas : faites d’abord Pull.';
  if (/would be overwritten by (checkout|merge)/i.test(e)) return 'Des fichiers modifiés seraient écrasés : faites un commit ou mettez-les de côté d’abord.';
  if (/unmerged files|not possible because you have unmerged|needs merge/i.test(e)) return 'Il reste des conflits à résoudre.';
  if (/Please tell me who you are|empty ident/i.test(e)) return 'Git ne connaît pas votre nom sur ce PC (git config user.name et user.email).';
  if (/index\.lock/i.test(e)) return 'Un autre programme utilise ce dépôt (index.lock). Réessayez dans un instant.';
  if (/not fully merged/i.test(e)) return 'Cette branche contient des commits non fusionnés.';
  if (/already exists/i.test(e)) return 'Ce nom existe déjà.';
  return e.split('\n').filter((l) => /^(fatal|error|CONFLICT)/i.test(l)).slice(0, 3).join('\n') || e.split('\n').slice(-3).join('\n') || 'échec';
}

const running = new Map();   // root -> action: one at a time per repository

export async function act(cwd, m) {
  const root = await rootOf(cwd);
  if (!root) throw new Error('ce dossier n’est pas un dépôt git');
  if (running.has(root)) throw new Error(`« ${running.get(root)} » est déjà en cours dans ce dépôt`);
  running.set(root, m.action);
  let sent = 0;
  const onErr = (s) => {
    const line = s.split(/[\r\n]+/).filter(Boolean).pop() || '';
    if (Date.now() - sent < 400) return;
    sent = Date.now();
    const pct = /(\d+)%/.exec(line);
    gitEvents.emit('progress', { root, action: m.action, text: line.replace(/^remote:\s*/, '').slice(0, 120), pct: pct ? +pct[1] : -1 });
  };
  const net = { timeout: 10 * 60000, onErr };
  const lines = [];
  const step = async (args, opt) => {
    const r = await git(root, args, { timeout: 120000, ...opt });
    if (r.code !== 0) {
      const all = r.out + '\n' + r.err;
      const e = new Error(/CONFLICT|Automatic merge failed/.test(all) ? 'Conflits : ouvrez les fichiers marqués « conflit », ou annulez la fusion.' : explain(r.err || r.out));
      throw e;
    }
    lines.push(r.out.trim());
    return r;
  };
  const paths = () => {
    if (!Array.isArray(m.paths) || !m.paths.length) throw new Error('aucun fichier choisi');
    return { args: ['--pathspec-from-file=-', '--pathspec-file-nul'], input: m.paths.join('\0') };
  };
  let done = '';
  try {
    log('git', m.action, root);
    switch (m.action) {
      case 'fetch': await step(['fetch', '--all', '--prune', '--progress'], net); done = 'À jour avec le serveur'; break;
      case 'pull': {
        // like GitHub Desktop: the user's own pull settings, else a merge
        const own = (await git(root, ['config', '--get-regexp', '^pull\\.(rebase|ff)$'])).out.trim();
        await step(['pull', '--progress', ...(own ? [] : ['--no-rebase'])], net); done = 'Pull terminé'; break;
      }
      case 'push': await push(); done = 'Push terminé'; break;
      case 'commit': {
        const msg = String(m.message || '').trim();
        if (!msg) throw new Error('écrivez un message');
        const st = await status(root);
        if (st.busy === 'merge') {   // git refuses a partial commit during a merge
          await step(['add', '-A']);
          await step(['commit', '-m', msg]);
        } else {
          const p = paths();
          await step(['add', '-A', ...p.args], { input: p.input });
          await step(['commit', '--only', '-m', msg, ...(m.body ? ['-m', String(m.body)] : []), ...p.args], { input: p.input });
        }
        done = 'Commit créé';
        if (m.push) { await push(); done = 'Commit créé et poussé'; }
        break;
      }
      case 'undo-commit': {
        const st = await status(root);
        if (st.upstream && !st.ahead) throw new Error('ce commit est déjà sur le serveur');
        await step(['reset', '--soft', 'HEAD~1']); done = 'Commit annulé, ses modifications sont conservées'; break;
      }
      case 'switch': await step(m.remote ? ['switch', '--track', ref(m.branch)] : ['switch', ref(m.branch)], net); done = 'Sur la branche ' + m.branch.replace(m.remote ? /^[^/]+\// : /^$/, ''); break;
      case 'create': await step(['switch', '-c', ref(m.branch)]); done = 'Branche ' + m.branch + ' créée'; break;
      case 'delete-branch': await step(['branch', '-d', ref(m.branch)]); done = 'Branche supprimée'; break;
      case 'merge': await step(['merge', '--no-edit', ref(m.branch)]); done = m.branch + ' fusionnée'; break;
      case 'abort': {
        const st = await status(root);
        if (!st.busy) throw new Error('aucune fusion en cours');
        await step([st.busy, '--abort']); done = 'Opération annulée'; break;
      }
      // "Discard" keeps a copy: the files go to the stash, from where they can come back.
      case 'shelve': { const p = paths(); await step(['stash', 'push', '-u', '-m', m.message || 'Paper Desk', ...p.args], { input: p.input }); done = 'Mis de côté (récupérable)'; break; }
      case 'unshelve': await step(['stash', 'pop']); done = 'Modifications remises'; break;
      default: throw new Error('action git inconnue');
    }
    return { done, status: await status(root) };
  } finally { running.delete(root); }

  async function push() {
    const st = await status(root);
    if (st.detached) throw new Error('aucune branche active');
    if (st.upstream) return step(['push', '--progress'], net);
    if (!st.remotes.length) throw new Error('ce dépôt n’a pas de serveur (remote)');
    return step(['push', '--progress', '-u', st.remotes.includes('origin') ? 'origin' : st.remotes[0], st.branch], net);
  }
}
