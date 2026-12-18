// node test/send.cjs <type> '<json params>'  -> sends one request to the daemon and prints the reply
const WebSocket = require('ws'); const fs = require('fs'); const path = require('path');
const tok = JSON.parse(fs.readFileSync(path.join(process.env.LOCALAPPDATA, 'PaperDesk', 'config.json'))).token;
const ws = new WebSocket('ws://127.0.0.1:8765/ws?token=' + tok);
ws.on('open', () => { ws.send(JSON.stringify({ t: 'hello', client: 'cli' })); ws.send(JSON.stringify(Object.assign({ t: process.argv[2], rid: 'x1' }, JSON.parse(process.argv[3] || '{}')))) });
ws.on('message', (d) => { const m = JSON.parse(d); if (m.rid === 'x1') { console.log(JSON.stringify(m.data !== undefined ? m.data : m)); process.exit(0) } });
setTimeout(() => { console.log('timeout'); process.exit(1) }, 15000);
