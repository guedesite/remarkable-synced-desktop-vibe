// A bad mobile network between the tablet's relay and the PC, for tests.
//   node tools/badnet.mjs [listen=8766] [target=8765]
// One command per line on stdin: "delay 300" (ms each way), "rate 40" (KB/s),
// "freeze" (connections stay open, nothing passes), "cut" (all dropped, new
// ones refused), "ok".
import net from 'node:net';
import readline from 'node:readline';
const [listen = 8766, target = 8765] = process.argv.slice(2).map(Number);
let delay = 0, rate = 0, frozen = false, cut = false, down = 0;
const all = new Set();
function pipe(from, to) {
  let free = 0;       // when the line has finished sending what came before
  const q = [];
  const pump = () => {
    while (q.length && !frozen && q[0].at <= Date.now()) { const x = q.shift(); if (to.writable) to.write(x.b); if (from.isPaused() && q.length < 8) from.resume(); }
  };
  const t = setInterval(pump, 5);
  from.on('data', (b) => {
    if (from !== from.client) down += b.length;
    free = Math.max(free, Date.now()) + (rate ? b.length / rate : 0);
    q.push({ b, at: free + delay });
    if (q.length > 32) from.pause();
  });
  from.on('close', () => { clearInterval(t); to.destroy(); });
  from.on('error', () => {});
}
net.createServer((c) => {
  if (cut) return c.destroy();
  c.client = c;
  const s = net.connect(target, '127.0.0.1');
  all.add(c); c.on('close', () => all.delete(c));
  pipe(c, s); pipe(s, c);
}).listen(listen, '127.0.0.1', () => console.log('ready'));
readline.createInterface({ input: process.stdin }).on('line', (l) => {
  const [w, n] = l.trim().split(' ');
  if (w === 'delay') delay = +n; else if (w === 'rate') rate = +n;
  else if (w === 'freeze') frozen = true;
  else if (w === 'cut') { cut = true; for (const c of all) c.destroy(); }
  else if (w === 'ok') { cut = frozen = false; }
  else if (w === 'bytes') { console.log('bytes ' + down); down = 0; }
}).on('close', () => process.exit());
