// node --test test/     Update of the service, on a copy of the repository.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { GIT } from '../src/gitexe.js';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const tmp = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), 'pd-maj-')));
const server = path.join(tmp, 'server.git'), pc = path.join(tmp, 'pc'), dev = path.join(tmp, 'dev');
const sh = (cwd, ...a) => execFileSync(GIT, ['-c', 'user.name=T', '-c', 'user.email=t@example.invalid', ...a], { cwd, encoding: 'utf8', stdio: 'pipe' }).trim();
const push = (file, text, msg) => { fs.writeFileSync(path.join(dev, file), text); sh(dev, 'commit', '-qam', msg); sh(dev, 'push', '-q'); };
const link = path.join(pc, 'pc', 'node_modules');
let U;

test.before(async () => {
  // the working copy as it is, committed in a throw-away repository
  fs.mkdirSync(dev);
  for (const f of sh(REPO, 'ls-files', '-co', '--exclude-standard').split('\n')) {
    const from = path.join(REPO, f); if (!fs.existsSync(from)) continue;
    fs.mkdirSync(path.dirname(path.join(dev, f)), { recursive: true }); fs.copyFileSync(from, path.join(dev, f));
  }
  sh(dev, 'init', '-q', '-b', 'main'); sh(dev, 'config', 'core.autocrlf', 'false'); sh(dev, 'add', '-A'); sh(dev, 'commit', '-qm', 'départ');
  sh(tmp, 'clone', '-q', '--bare', dev, server); sh(dev, 'remote', 'add', 'origin', server); sh(dev, 'fetch', '-q'); sh(dev, 'branch', '-u', 'origin/main');
  sh(tmp, 'clone', '-q', server, pc);
  fs.symlinkSync(path.join(REPO, 'pc', 'node_modules'), link, 'junction');
  process.env.PAPERDESK_DATA = path.join(tmp, 'data');
  U = await import(pathToFileURL(path.join(pc, 'pc', 'src', 'update.js')).href);
});
test.after(() => { try { fs.unlinkSync(link); } catch { fs.rmdirSync(link); } fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); });

test('mise à jour : annoncée, compilée, essayée, puis redémarrage demandé', async () => {
  push('README.md', 'nouveau\n', 'Une nouveauté');
  const c = await U.check();
  assert.deepEqual([c.news, c.changes, c.restart], [['Une nouveauté'], [], false]);
  const said = [], r = await U.apply((t) => said.push(t));
  assert.equal(r.restart, true); assert.equal(sh(pc, 'rev-parse', 'HEAD'), sh(dev, 'rev-parse', 'HEAD'));
  assert.ok(said.includes('Essai de la nouvelle version…'));
  if (!r.notes.length) assert.ok(fs.existsSync(path.join(pc, 'pc', 'bin', 'consolehelper.exe')) && fs.existsSync(path.join(pc, 'tablet', 'app', 'backend', 'entry')));
});

test('version qui ne démarre pas : tout est remis, y compris l’assistant', async () => {
  const good = sh(pc, 'rev-parse', 'HEAD'), exe = path.join(pc, 'pc', 'bin', 'consolehelper.exe'), had = fs.existsSync(exe) && fs.statSync(exe).mtimeMs;
  fs.appendFileSync(path.join(dev, 'pc', 'consolehelper', 'clip.go'), '\n// autre\n');
  push('pc/src/main.js', 'throw new Error("cassé exprès");\n', 'Version cassée');
  await assert.rejects(U.apply(), /ne démarre pas.*cassé exprès/);
  assert.equal(sh(pc, 'rev-parse', 'HEAD'), good); assert.equal(sh(pc, 'status', '--porcelain'), '');
  if (had) assert.equal(fs.statSync(exe).mtimeMs, had);
});

test('fichier modifié sur le PC : refus, rien n’est touché', async () => {
  fs.appendFileSync(path.join(pc, 'pc', 'src', 'files.js'), '// à moi\n');
  await assert.rejects(U.apply(), /fichiers modifiés.*files\.js/);
  assert.deepEqual((await U.check()).changes, ['pc/src/files.js']);
});
