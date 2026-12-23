// node --test test/     Git actions of the tablet, on throw-away repositories.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const tmp = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), 'pd-git-')));
process.env.PAPERDESK_DATA = path.join(tmp, 'data');
// The user's own git settings must not change the results.
process.env.GIT_CONFIG_GLOBAL = path.join(tmp, 'gitconfig');
process.env.GIT_CONFIG_NOSYSTEM = '1';
fs.writeFileSync(process.env.GIT_CONFIG_GLOBAL, '[user]\nname=Test\nemail=test@example.invalid\n[init]\ndefaultBranch=main\n');
const G = await import('../src/git.js');
const { GIT, findGit, winPath } = await import('../src/gitexe.js');
test.after(() => fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 5 }));

const sh = (cwd, ...a) => execFileSync(GIT, a, { cwd, encoding: 'utf8', stdio: 'pipe' });
let n = 0;
function repo() {   // a server, the PC's clone, and a colleague's clone
  const d = path.join(tmp, 'r' + ++n); fs.mkdirSync(d);
  sh(d, 'init', '-q', '--bare', 'server.git');
  sh(d, 'clone', '-q', 'server.git', 'pc');
  const pc = path.join(d, 'pc');
  fs.writeFileSync(path.join(pc, 'a.txt'), 'un\ndeux\ntrois\n');
  fs.writeFileSync(path.join(pc, 'b.txt'), 'b\n');
  sh(pc, 'add', '-A'); sh(pc, 'commit', '-qm', 'départ'); sh(pc, 'push', '-qu', 'origin', 'main');
  sh(d, 'clone', '-q', 'server.git', 'autre');
  return { pc, other: path.join(d, 'autre') };
}
const w = (d, f, t) => fs.writeFileSync(path.join(d, f), t);

test('git de MSYS2 ou Cygwin : chemins compris, Git for Windows préféré', async () => {
  assert.equal(winPath('/c/Users/moi/dépôt\n'), 'C:\\Users\\moi\\dépôt');
  assert.equal(winPath('/cygdrive/d/x'), 'D:\\x');
  assert.equal(winPath('/c'), 'C:\\');
  assert.equal(winPath('C:/Users/moi'), 'C:\\Users\\moi');
  assert.equal(winPath(''), '');
  const env = { ProgramFiles: 'C:\\Program Files' };
  assert.equal(findGit(env, () => true), 'C:\\Program Files\\Git\\cmd\\git.exe');
  assert.equal(findGit(env, () => false), 'git');
  const { pc } = repo();
  assert.equal((await G.status(pc)).root.toLowerCase(), pc.toLowerCase());
});

test('état : accents, espaces, renommage, supprimé, nouveau', async () => {
  const { pc } = repo();
  w(pc, 'été à la mer.txt', 'x\n'); w(pc, 'a.txt', 'un\nDEUX\ntrois\n'); fs.unlinkSync(path.join(pc, 'b.txt'));
  const s = await G.status(pc);
  assert.deepEqual(s.files.map((f) => f.k + f.p), ['Ma.txt', 'Db.txt', '?été à la mer.txt']);
  assert.equal(s.branch, 'main'); assert.equal(s.upstream, 'origin/main');
  const d = await G.fileDiff(pc, { file: 'a.txt', kind: 'M' });
  assert.deepEqual([d.add, d.del], [1, 1]);
  assert.ok(d.lines.some((l) => l[0] === '+' && l[1] === 'DEUX'));
  assert.equal((await G.fileDiff(pc, { file: 'été à la mer.txt', kind: '?' })).add, 1);
  assert.equal((await G.status(tmp)).repo, false);
});

test('commit : seulement les fichiers cochés, puis push', async () => {
  const { pc } = repo();
  w(pc, 'a.txt', 'changé\n'); w(pc, '[x].txt', 'nouveau\n'); fs.unlinkSync(path.join(pc, 'b.txt'));
  let r = await G.act(pc, { action: 'commit', message: '-m drôle "de" message', paths: ['[x].txt', 'b.txt'] });
  assert.deepEqual(r.status.files.map((f) => f.p), ['a.txt']);
  assert.equal(r.status.ahead, 1);
  const h = await G.history(pc);
  assert.equal(h.list[0].s, '-m drôle "de" message'); assert.equal(h.list[0].local, true); assert.equal(h.list[1].local, false);
  const c = await G.commitInfo(pc, h.list[0].h);
  assert.deepEqual(c.files.map((f) => f.k + f.p).sort(), ['A[x].txt', 'Db.txt']);
  assert.equal((await G.fileDiff(pc, { file: '[x].txt', commit: h.list[0].h })).add, 1);
  r = await G.act(pc, { action: 'push' });
  assert.equal(r.status.ahead, 0);
  await assert.rejects(G.act(pc, { action: 'undo-commit' }), /déjà sur le serveur/);
});

test('annuler un commit local garde les modifications', async () => {
  const { pc } = repo();
  w(pc, 'a.txt', 'x\n');
  await G.act(pc, { action: 'commit', message: 'm', paths: ['a.txt'] });
  const r = await G.act(pc, { action: 'undo-commit' });
  assert.deepEqual(r.status.files.map((f) => f.p), ['a.txt']);
});

test('pull d’un collègue, push refusé puis expliqué, conflit puis abandon', async () => {
  const { pc, other } = repo();
  w(other, 'a.txt', 'collègue\n'); sh(other, 'commit', '-qam', 'c'); sh(other, 'push', '-q');
  w(pc, 'a.txt', 'moi\n');
  await G.act(pc, { action: 'commit', message: 'moi', paths: ['a.txt'] });
  await assert.rejects(G.act(pc, { action: 'push' }), /Pull/);
  assert.equal((await G.act(pc, { action: 'fetch' })).status.behind, 1);
  await assert.rejects(G.act(pc, { action: 'pull' }), /Conflits/);
  let s = await G.status(pc);
  assert.equal(s.busy, 'merge'); assert.equal(s.files[0].k, 'U');
  s = (await G.act(pc, { action: 'abort' })).status;
  assert.equal(s.busy, ''); assert.equal(s.files.length, 0);
});

test('branches : créer, publier, changer, branche distante, fusionner', async () => {
  const { pc, other } = repo();
  sh(other, 'switch', '-qc', 'feature/x'); w(other, 'x.txt', 'x'); sh(other, 'add', '-A'); sh(other, 'commit', '-qm', 'x'); sh(other, 'push', '-qu', 'origin', 'feature/x');
  await G.act(pc, { action: 'fetch' });
  assert.deepEqual((await G.branches(pc)).remote.map((b) => b.name), ['origin/feature/x']);
  let r = await G.act(pc, { action: 'switch', branch: 'origin/feature/x', remote: true });
  assert.equal(r.status.branch, 'feature/x'); assert.match(r.done, /feature\/x$/);
  await G.act(pc, { action: 'switch', branch: 'main' });
  r = await G.act(pc, { action: 'merge', branch: 'feature/x' });
  assert.equal(r.status.ahead, 1);
  await G.act(pc, { action: 'create', branch: 'neuve' });
  r = await G.act(pc, { action: 'push' });
  assert.equal(r.status.upstream, 'origin/neuve');
  await assert.rejects(G.act(pc, { action: 'switch', branch: '--detach' }), /invalide/);
});

test('mettre de côté puis reprendre, fichier nouveau compris', async () => {
  const { pc } = repo();
  w(pc, 'a.txt', 'x\n'); w(pc, 'neuf.txt', 'n\n'); w(pc, 'b.txt', 'reste\n');
  let r = await G.act(pc, { action: 'shelve', paths: ['a.txt', 'neuf.txt'] });
  assert.deepEqual(r.status.files.map((f) => f.p), ['b.txt']); assert.equal(r.status.stashes.length, 1);
  r = await G.act(pc, { action: 'unshelve' });
  assert.deepEqual(r.status.files.map((f) => f.p), ['a.txt', 'b.txt', 'neuf.txt']);
});

test('dépôt sans aucun commit', async () => {
  const d = path.join(tmp, 'vide'); fs.mkdirSync(d); sh(d, 'init', '-q'); w(d, 'a', '1\n');
  assert.equal((await G.status(d)).last, null);
  assert.deepEqual((await G.history(d)).list, []);
  const r = await G.act(d, { action: 'commit', message: 'premier', paths: ['a'] });
  assert.equal(r.status.files.length, 0);
});
