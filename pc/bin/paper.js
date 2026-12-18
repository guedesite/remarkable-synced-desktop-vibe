#!/usr/bin/env node
// `paper` : send things to the reMarkable tablet (Paper Desk) from the PC.
// Works from any terminal; inside a terminal opened from the tablet, items
// are tied to that terminal (DESKD_SESSION) so the tablet shows where they
// came from.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

const HELP = `paper — envoyer vers la tablette reMarkable (Paper Desk)

  paper send <fichier>... [--title T] [--note N]   PDF, image, .md, .txt, .html (→ PDF)
  paper note "texte" [--title T]                   note texte / Markdown (ou texte sur stdin)
  paper shot --url <url> [--full] [--title T]      capture d'une page web (localhost ok, écrans éteints ok)
  paper pdf --url <url> [--title T]                page web entière en PDF
  paper shot --window "<titre>" | --screen         capture d'une fenêtre / de l'écran du PC
  paper notify "message" [--title T]               notification sur la tablette
  paper status                                     état du service et de la tablette
  paper list                                       derniers éléments reçus
  paper token                                      jeton d'accès (pour le navigateur du téléphone)
  paper hook                                       (pour les hooks Claude Code, lit le JSON sur stdin)

Les éléments arrivent dans « Reçus » sur la tablette, datés et rattachés au terminal d'origine.`;

function cfg() {
  if (process.env.PAPERDESK_URL && process.env.PAPERDESK_TOKEN) return { url: process.env.PAPERDESK_URL, token: process.env.PAPERDESK_TOKEN };
  const file = path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local'), 'PaperDesk', 'config.json');
  const c = JSON.parse(fs.readFileSync(file, 'utf8'));
  return { url: `http://127.0.0.1:${c.port || 8765}`, token: c.token };
}

async function api(p, body, { raw, query } = {}) {
  const { url, token } = cfg();
  const u = new URL(url + p);
  for (const [k, v] of Object.entries(query || {})) if (v != null && v !== '') u.searchParams.set(k, v);
  const res = await fetch(u, {
    method: body === undefined ? 'GET' : 'POST',
    headers: { Authorization: 'Bearer ' + token, 'Content-Type': raw ? 'application/octet-stream' : 'application/json' },
    body: body === undefined ? undefined : (raw ? body : JSON.stringify(body)),
  });
  const txt = await res.text();
  let data; try { data = JSON.parse(txt); } catch { data = { error: txt }; }
  if (!res.ok) throw new Error(data.error || res.statusText);
  return data;
}
const call = async (t, params) => (await api('/api/call', { t, ...params })).data;

function parse(argv) {
  const pos = [], opt = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const k = a.slice(2);
      if (['full', 'screen', 'json', 'quiet'].includes(k)) opt[k] = true;
      else opt[k] = argv[++i];
    } else pos.push(a);
  }
  return { pos, opt };
}
const session = () => process.env.DESKD_SESSION || '';
const say = (opt, msg) => { if (!opt.quiet) console.log(msg); };
const readStdin = () => new Promise((resolve) => {
  if (process.stdin.isTTY) return resolve('');
  let d = ''; process.stdin.setEncoding('utf8');
  process.stdin.on('data', (c) => (d += c)); process.stdin.on('end', () => resolve(d));
});

async function main() {
  const [cmd, ...rest] = process.argv.slice(2);
  const { pos, opt } = parse(rest);
  switch (cmd) {
    case 'send': {
      if (!pos.length) throw new Error('indiquez un fichier');
      for (const f of pos) {
        const abs = path.resolve(f);
        if (!fs.existsSync(abs)) throw new Error('fichier introuvable : ' + f);
        const it = await api('/api/inbox', { path: abs, title: pos.length === 1 ? opt.title : undefined, note: opt.note, session: session(), source: 'claude' });
        say(opt, `envoyé : ${it.title} (${it.kind}${it.pages ? ', ' + it.pages + ' p.' : ''})`);
      }
      break;
    }
    case 'note': {
      const text = pos.join(' ') || await readStdin();
      if (!text.trim()) throw new Error('texte vide');
      const it = await api('/api/inbox', { text, name: opt.name || 'note.md', title: opt.title || text.trim().split('\n')[0].replace(/^#+\s*/, '').slice(0, 70), note: opt.note, session: session(), source: 'claude' });
      say(opt, 'note envoyée : ' + it.title);
      break;
    }
    case 'shot':
    case 'pdf': {
      let it;
      if (opt.url) {
        const u = /^[a-z]+:\/\//i.test(opt.url) || fs.existsSync(opt.url) ? opt.url : 'http://' + opt.url;
        it = await call('capture.url', { url: fs.existsSync(u) ? path.resolve(u) : u, pdf: cmd === 'pdf' || !!opt.full, width: opt.width ? +opt.width : undefined, as: opt.title, note: opt.note, session: session() });
      } else if (opt.window || opt.screen) {
        let hwnd = 0, title = 'Écran';
        if (opt.window) {
          const wins = await call('windows.list', {});
          const w = wins.find((x) => x.title.toLowerCase().includes(opt.window.toLowerCase()));
          if (!w) throw new Error('aucune fenêtre ne contient « ' + opt.window + ' ». Fenêtres : ' + wins.map((x) => x.title).join(' | '));
          hwnd = w.hwnd; title = w.title;
        }
        it = await call('capture.window', { hwnd, title, as: opt.title, note: opt.note, session: session() });
      } else throw new Error('précisez --url, --window ou --screen');
      say(opt, `envoyé : ${it.title} (${it.kind})`);
      break;
    }
    case 'notify': {
      const r = await api('/api/notify', { message: pos.join(' '), title: opt.title, session: session() });
      say(opt, r.delivered ? 'notification envoyée' : 'tablette non connectée (rien envoyé)');
      break;
    }
    case 'status': {
      const s = await api('/api/status');
      console.log(`service : en marche · tablette : ${s.tablet ? 'connectée' : 'non connectée'} · terminaux : ${s.sessions}`);
      break;
    }
    case 'list': {
      const items = await call('inbox.list', {});
      for (const it of items.slice(0, +(opt.n || 15))) console.log(`${new Date(it.created).toLocaleString('fr-FR')}  ${it.kind.padEnd(8)} ${it.title}${it.session && it.session.name ? '  [' + it.session.name + ']' : ''}`);
      break;
    }
    case 'token': {
      const { token } = cfg();
      console.log(token);
      break;
    }
    case 'hook': {
      // Claude Code hook: JSON on stdin. Only meaningful in a tablet terminal.
      const raw = await readStdin();
      if (!session()) return;
      let j = {}; try { j = JSON.parse(raw || '{}'); } catch {}
      const event = opt.event || j.hook_event_name || '';
      let message = j.message || '';
      if (event === 'Stop' && j.last_assistant_message) message = String(j.last_assistant_message).slice(0, 300);
      try { await api('/api/hook', { session: session(), event, message }); } catch {}
      return;
    }
    case undefined: case 'help': case '--help': case '-h':
      console.log(HELP); break;
    default:
      throw new Error('commande inconnue : ' + cmd + '\n\n' + HELP);
  }
}

main().catch((e) => {
  if (process.argv[2] === 'hook') process.exit(0);   // never disturb Claude Code
  const msg = /ECONNREFUSED|fetch failed/.test(String(e.message)) ? 'le service Paper Desk ne tourne pas sur ce PC (node pc/src/main.js)' : e.message;
  console.error('paper : ' + msg);
  process.exit(1);
});
