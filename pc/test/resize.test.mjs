// After a change of size, the PC's copy of the screen must still agree with
// the console: no mixed lines, none missing, the cursor on the prompt.
import test from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
process.env.LOCALAPPDATA = fs.mkdtempSync(path.join(os.tmpdir(), 'pd-resize-'));
const S = await import('../src/sessions.js');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

test('redimensionner ne mélange pas les lignes', async () => {
  const id = S.createSession({ shell: 'cmd', cwd: 'C:/', cols: 110, rows: 37 }).id;
  const s = S.getSession(id);
  await wait(1200);
  s.write('for /L %i in (1,1,300) do @echo ligne %i du terminal\r');
  await wait(2500);
  for (const [c, r] of [[133, 43], [95, 30], [133, 43], [120, 46]]) {
    s.resize(c, r);
    await wait(600);
    s.write('echo ici\r');
    await wait(600);
    const b = s.term.buffer.active;
    const all = Array.from({ length: b.length }, (_, i) => b.getLine(i).translateToString(true));
    const n = all.filter((x) => /^ligne \d+ du terminal$/.test(x)).map((x) => +x.split(' ')[1]);
    assert.deepEqual(n, Array.from({ length: 300 }, (_, i) => i + 1), `${c}x${r}`);
    assert.match(b.getLine(b.baseY + b.cursorY).translateToString(true), /^C:\\>$/, `${c}x${r}`);
  }
  s.kill();
  setTimeout(() => process.exit(), 500);
});
