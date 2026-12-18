// "Reçus": documents, screenshots and notes sent to the tablet (by Claude Code
// through the `paper` command, by the file manager, or by hand).
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import { INBOX_DIR, log } from './config.js';
import { fileKind } from './files.js';
import { pdfInfo, urlToPdf } from './render.js';
import { getSession } from './sessions.js';

export const inboxEvents = new EventEmitter();
let items = null;

function load() {
  if (items) return items;
  items = [];
  for (const id of fs.readdirSync(INBOX_DIR)) {
    try { items.push(JSON.parse(fs.readFileSync(path.join(INBOX_DIR, id, 'meta.json'), 'utf8'))); } catch {}
  }
  items.sort((a, b) => b.created - a.created);
  return items;
}

function saveMeta(it) {
  fs.writeFileSync(path.join(INBOX_DIR, it.id, 'meta.json'), JSON.stringify(it, null, 1));
}

export function list() { return load(); }
export function get(id) { return load().find(x => x.id === id); }
export function filePath(it) { return it.file ? path.join(INBOX_DIR, it.id, it.file) : null; }

function safeName(n) { return (n || 'fichier').replace(/[\\/:*?"<>|]/g, '_').slice(0, 120); }

// Add an item. `data` is a Buffer, or `srcPath` a file to copy, or `text`.
export async function add({ data, srcPath, text, name, title, note, kind, sessionId, source, keepPath }) {
  load();
  const id = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14) + '-' + crypto.randomBytes(3).toString('hex');
  const dir = path.join(INBOX_DIR, id);
  await fsp.mkdir(dir, { recursive: true });
  let file = null;
  if (srcPath) {
    name = name || path.basename(srcPath);
    file = safeName(name);
    await fsp.copyFile(srcPath, path.join(dir, file));
  } else if (data) {
    file = safeName(name || 'fichier.bin');
    await fsp.writeFile(path.join(dir, file), data);
  } else if (text != null) {
    file = safeName(name || 'note.md');
    await fsp.writeFile(path.join(dir, file), text, 'utf8');
  }
  let k = kind || (file ? (/\.html?$/i.test(file) ? 'html' : fileKind(file)) : 'note');
  // Web pages become PDFs so they read like documents.
  if (k === 'html' && file) {
    const pdf = file.replace(/\.html?$/i, '') + '.pdf';
    try {
      await urlToPdf(path.join(dir, file), path.join(dir, pdf));
      file = pdf; k = 'pdf';
    } catch (e) { log('html->pdf', e.message); k = 'text'; }
  }
  const sess = sessionId ? getSession(sessionId) : null;
  const it = {
    id, kind: k, title: title || (name ? name.replace(/\.[^.]+$/, '') : 'Note'), note: note || '', file,
    created: Date.now(), read: false, pinned: false, source: source || 'cli',
    session: sess ? { id: sess.id, name: sess.name, cwd: sess.cwd } : (sessionId ? { id: sessionId } : null),
    origin: keepPath || srcPath || '',
    size: file ? fs.statSync(path.join(dir, file)).size : 0,
  };
  if (k === 'pdf') {
    try { const info = await pdfInfo(path.join(dir, file)); it.pages = info.pages; it.ratio = info.h / info.w; }
    catch (e) { log('pdf info', e.message); it.pages = 1; }
  }
  saveMeta(it);
  items.unshift(it);
  inboxEvents.emit('changed', it);
  log('inbox add', it.id, it.kind, it.title);
  return it;
}

export function update(id, patch) {
  const it = get(id);
  if (!it) return null;
  for (const k of ['read', 'pinned', 'title']) if (k in patch) it[k] = patch[k];
  saveMeta(it);
  inboxEvents.emit('changed', it);
  return it;
}

export async function remove(id) {
  const i = load().findIndex(x => x.id === id);
  if (i < 0) return;
  const [it] = items.splice(i, 1);
  await fsp.rm(path.join(INBOX_DIR, it.id), { recursive: true, force: true });
  inboxEvents.emit('changed', null);
}
