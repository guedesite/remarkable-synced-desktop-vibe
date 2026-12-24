// node --test test/     History of the terminals opened on the PC: stable numbers.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import { PcHistory, foldRow } from '../src/pchistory.js';

const L = (from, to) => Array.from({ length: to - from }, (_, i) => [[0, `ligne ${from + i}`, '', '', 0]]);
const first = (s) => s.lines[0][0][1];

test('les lignes gardent leur numéro quand la sortie continue', () => {
  const h = new PcHistory();
  assert.deepEqual(h.range(0), { min: 0, end: -1 });
  assert.equal(h.set(L(0, 100)), true);
  assert.equal(h.set(L(0, 100)), false);
  assert.equal(h.set(L(0, 150)), true);
  assert.deepEqual(h.range(0), { min: 0, end: 150 });
  assert.equal(h.gen, 1);
  assert.equal(first(h.slice(120, 20, 0)), 'ligne 100');
});

test('terminal plein : les plus anciennes partent, sans renuméroter', () => {
  const h = new PcHistory(); h.set(L(0, 100)); h.folded(5);
  h.set(L(30, 130));
  assert.deepEqual(h.range(0), { min: 30, end: 130 });
  assert.equal(first(h.slice(50, 10, 0)), 'ligne 40');
  assert.equal(h.gen, 1);
  const f = h.range(5); assert.ok(f.min > 30);
  assert.equal(h.slice(f.min + 2, 2, 5).lines.map((r) => r[0][1]).join(''), 'ligne 30');
});

test('effacé, autre texte ou illisible : autre génération', () => {
  const h = new PcHistory(); h.set(L(0, 100));
  h.set(L(500, 520)); assert.equal(h.gen, 2); assert.deepEqual(h.range(0), { min: 0, end: 20 });
  assert.equal(h.forget(), true); assert.equal(h.forget(), false); assert.equal(h.gen, 3); assert.equal(h.range(0).end, -1);
});

test('même pliage que sur la tablette', () => {
  const c = vm.createContext({});
  vm.runInContext(fs.readFileSync(new URL('../../tablet/app/ui/util.js', import.meta.url), 'utf8').replace(/^\.(pragma|import).*$/gm, ''), c);
  const rows = [
    [[0, 'a'.repeat(250), '', '', 0]], [[0, '─'.repeat(230), '', '', 0]], [[2, 'court', '', '', 0]], [],
    [[0, 'x'.repeat(95), '', '', 0], [95, 'rouge et long '.repeat(4), '#ff0000', '', 1]], [[0, '│', '', '', 0], [199, '│', '', '', 0]], [[98, '漢', '', '', 64], [100, 'fin', '', '', 0]],
  ];
  for (const r of rows) for (const w of [40, 100]) assert.equal(JSON.stringify(foldRow(r, w)), JSON.stringify(c.foldRow(r, w)));
});
