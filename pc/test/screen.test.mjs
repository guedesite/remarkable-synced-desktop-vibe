// node --test test/     Screens sent to a slow tablet, and the history above them.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pd-scr-'));
process.env.PAPERDESK_DATA = tmp;
const S = await import('../src/sessions.js');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (f, ms = 15000) => { for (const t = Date.now(); Date.now() - t < ms; await wait(50)) if (f()) return; throw new Error('délai : ' + f); };
const rowText = (r) => r.map((x) => x[1]).join('');
const s = S.createSession({ shell: 'cmd', cwd: tmp, cols: 80, rows: 20 });
test.after(async () => { S.removeSession(s.id); await wait(500); fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 5 }); setTimeout(() => process.exit(), 200); });

function tablet() {
  const got = [];
  return { got, readyState: 1, bufferedAmount: 0, send: (m) => got.push(JSON.parse(m)) };
}
const write = (t) => new Promise((r) => s.term.write(t, r));   // straight to the mirror: exact content

test('tablette muette : deux écrans au plus, puis directement le dernier état', async () => {
  await until(() => s.term.buffer.active.cursorX > 0); await wait(300);
  const t = tablet();
  s.attachGrid(t, 0, 0, 80, true);
  for (let i = 0; i < 15; i++) { await write(`\r\nligne ${i}`); await wait(100); }
  assert.equal(t.got.length, 2);
  s.ack(t, 2); await wait(200);
  assert.equal(t.got.length, 3);
  assert.ok(t.got[2].lines.some((l) => rowText(l[1]).includes('ligne 14')));
  s.detach(t);
});

test('ancienne tablette (sans accusé) : rien ne change', async () => {
  const t = tablet();
  s.attachGrid(t, 0, 0, 80);
  for (let i = 0; i < 6; i++) { await write(`\r\nx ${i}`); await wait(120); }
  assert.ok(t.got.length >= 6, String(t.got.length));
  s.detach(t);
});

test('historique : numéros stables même quand le début est effacé', async () => {
  const t = tablet();
  let all = ''; for (let i = 0; i < 6000; i++) all += `\r\nL${i}`;
  await write(all);
  s.attachGrid(t, 0, 0, 80, true);
  const sb = t.got[0].sb;
  const a = s.scrollback(sb, 50);
  assert.equal(a.end, sb); assert.equal(a.lines.length, 50); assert.ok(a.min > 0);
  await write('\r\nA\r\nB\r\nC');
  const b = s.scrollback(sb, 50);
  assert.deepEqual(b.lines, a.lines);
  assert.equal(s.scrollback(null, 1).end, sb + 3);
  s.detach(t);
});
