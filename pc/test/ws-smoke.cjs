// Smoke test against a running daemon: node test/ws-smoke.cjs
const WebSocket = require('ws');
const path = require('path');
const tok = JSON.parse(require('fs').readFileSync(path.join(process.env.LOCALAPPDATA, 'PaperDesk', 'config.json'))).token;
const ws = new WebSocket('ws://127.0.0.1:8765/ws?token=' + tok);
let rid = 0; const pend = {};
const req = (m) => new Promise(r => { m.rid = 'r' + (++rid); pend[m.rid] = r; ws.send(JSON.stringify(m)); });
const screen = {}; let frames = 0, bytes = 0;
ws.on('message', d => { bytes += d.length; const m = JSON.parse(d); if (m.t === 'res') { pend[m.rid] && pend[m.rid](m); } else if (m.t === 'screen') { frames++; for (const [r, runs] of m.lines) { let s = ''; for (const x of runs) { s = s.padEnd(x[0]) + x[1]; } screen[r] = s; } } });
const sleep = ms => new Promise(r => setTimeout(r, ms));
const DIR = path.resolve(__dirname, '..', '..');
ws.on('open', async () => {
  console.log('host', (await req({ t: 'hello', client: 'test' })).data.host);
  const s = (await req({ t: 'session.create', cwd: path.dirname(DIR), cols: 100, rows: 20 })).data;
  console.log('created', s.id, s.cwd);
  await req({ t: 'session.attach', id: s.id, cols: 100, rows: 20 });
  await sleep(4000);
  await req({ t: 'session.input', id: s.id, data: 'cd ' + path.basename(DIR) + '; git status --short; Get-Date\r' });
  await sleep(3000);
  console.log(Object.keys(screen).sort((a, b) => a - b).map(k => String(k).padStart(2) + '| ' + screen[k]).join('\n'));
  console.log('frames', frames, 'bytes', bytes);
  const info = (await req({ t: 'sessions.list' })).data.find(x => x.id === s.id);
  console.log('cwd now:', info.cwd, '| last:', info.lastCommand, '| status:', info.status);
  console.log('text:', JSON.stringify((await req({ t: 'session.text', id: s.id })).data).slice(0, 300));
  console.log('git:', JSON.stringify((await req({ t: 'git.info', cwd: DIR })).data).slice(0, 300));
  const l = (await req({ t: 'launchers', cwd: DIR })).data; console.log('claude convs:', l.claude.length, l.claude[0] && l.claude[0].prompt.slice(0, 80));
  await req({ t: 'session.kill', id: s.id });
  process.exit(0);
});
