// PC status for the tablet: load, memory, disks, busy processes, power.
import os from 'node:os';
import { spawn } from 'node:child_process';
import { run } from './winutil.js';
import { drives } from './files.js';
import { log } from './config.js';

let lastCpu = os.cpus();
let cpuPct = 0;
setInterval(() => {
  const now = os.cpus();
  let idle = 0, total = 0;
  now.forEach((c, i) => {
    const p = lastCpu[i];
    if (!p) return;
    for (const k of Object.keys(c.times)) total += c.times[k] - p.times[k];
    idle += c.times.idle - p.times.idle;
  });
  cpuPct = total ? Math.round(100 * (1 - idle / total)) : 0;
  lastCpu = now;
}, 3000).unref();

export async function sysInfo() {
  const procs = await topProcesses();
  return {
    host: os.hostname(), uptime: Math.round(os.uptime()), cpu: cpuPct, cores: os.cpus().length,
    memTotal: os.totalmem(), memFree: os.freemem(), drives: await drives(), procs,
    tailscale: tailscaleIp(), node: process.version, daemonUptime: Math.round(process.uptime()),
  };
}

function tailscaleIp() {
  for (const [name, addrs] of Object.entries(os.networkInterfaces())) {
    for (const a of addrs || []) if (a.family === 'IPv4' && a.address.startsWith('100.')) return { name, ip: a.address };
  }
  return null;
}

async function topProcesses() {
  const r = await run('tasklist', ['/fo', 'csv', '/nh'], { timeout: 10000 });
  const by = new Map();
  for (const line of r.stdout.split(/\r?\n/)) {
    // memory column is localised: "18 792 K" (en) or "18 792 Ko" (fr), odd spaces
    const m = /^"([^"]+)","(\d+)","[^"]*","\d+","([^"]+)"/.exec(line);
    if (!m) continue;
    const name = m[1].toLowerCase();
    const kb = parseInt(m[3].replace(/[^\d]/g, ''), 10) || 0;
    const cur = by.get(name) || { name: m[1], count: 0, mem: 0 };
    cur.count++; cur.mem += kb * 1024;
    by.set(name, cur);
  }
  return [...by.values()].sort((a, b) => b.mem - a.mem).slice(0, 14);
}

export async function powerAction(action) {
  if (action === 'cancel-shutdown') return run('shutdown', ['/a']);
  if (action === 'lock') return run('rundll32.exe', ['user32.dll,LockWorkStation']);
  throw new Error('action inconnue');
}

// Keep Windows from sleeping while the daemon runs (screens may still turn off).
export function keepAwake() {
  const script = `Add-Type -Name P -Namespace W -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[void][W.P]::SetThreadExecutionState([uint32]2147483649)
while ($true) { Start-Sleep -Seconds 600; [void][W.P]::SetThreadExecutionState([uint32]2147483649) }`;
  const enc = Buffer.from(script, 'utf16le').toString('base64');
  const p = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-EncodedCommand', enc], { windowsHide: true, stdio: 'ignore' });
  p.on('exit', () => { log('keep-awake helper exited, restarting'); setTimeout(keepAwake, 30000); });
  process.on('exit', () => { try { p.kill(); } catch {} });
  return p;
}
