// Paths and persistent configuration of the PC daemon.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const SRC_DIR = path.dirname(fileURLToPath(import.meta.url));
export const PC_DIR = path.resolve(SRC_DIR, '..');
export const REPO_DIR = path.resolve(PC_DIR, '..');
export const DATA_DIR = process.env.PAPERDESK_DATA || path.join(process.env.LOCALAPPDATA || os.homedir(), 'PaperDesk');
export const INBOX_DIR = path.join(DATA_DIR, 'inbox');
export const CACHE_DIR = path.join(DATA_DIR, 'cache');
export const LOG_DIR = path.join(DATA_DIR, 'logs');
export const CONFIG_PATH = path.join(DATA_DIR, 'config.json');
export const STATE_PATH = path.join(DATA_DIR, 'state.json');
export const HOME = os.homedir();

for (const d of [DATA_DIR, INBOX_DIR, CACHE_DIR, LOG_DIR]) fs.mkdirSync(d, { recursive: true });

const DEFAULTS = {
  port: 8765,
  // Accept connections only from these networks (plus the token).
  allow: ['127.0.0.1/32', '::1/128', '100.64.0.0/10', 'fd7a:115c:a1e0::/48', '10.11.99.0/24'],
  shell: 'powershell',
  // Launch presets shown on the tablet. {cwd} is replaced by the folder.
  presets: [
    { id: 'claude', label: 'Claude Code', cmd: 'claude --dangerously-skip-permissions --chrome', group: 'agents' },
    { id: 'claude-resume', label: 'Claude · reprendre', cmd: 'claude --dangerously-skip-permissions --chrome --resume', group: 'agents' },
    { id: 'claude-deepseek', label: 'Claude · DeepSeek (Ollama)', cmd: 'ollama launch claude --model deepseek-v4.1-flash:1214-cloud -- --dangerously-skip-permissions', group: 'agents' },
    { id: 'codex', label: 'Codex', cmd: 'codex', group: 'agents' },
    { id: 'codex-resume', label: 'Codex · reprendre', cmd: 'codex resume', group: 'agents' },
    { id: 'opencode', label: 'OpenCode', cmd: 'opencode', group: 'agents' },
    { id: 'shell', label: 'Terminal seul', cmd: '', group: 'shell' },
  ],
  // Folders scanned for projects (each sub-folder is a project).
  // Change them in %LOCALAPPDATA%\PaperDesk\config.json ("projectRoots": [...]).
  projectRoots: [path.join(HOME, 'Desktop', 'git'), path.join(HOME, 'source', 'repos'), path.join(HOME, 'Documents', 'GitHub'), path.join(HOME, 'Documents')],
  favorites: [],
  // Screen updates sent to a tablet at most this often (ms).
  frameInterval: 250,
};

let config = null;

export function loadConfig() {
  let raw = {};
  try { raw = JSON.parse(fs.readFileSync(CONFIG_PATH, 'utf8')); } catch {}
  config = { ...DEFAULTS, ...raw };
  if (!config.token) {
    config.token = crypto.randomBytes(24).toString('base64url');
    raw.token = config.token;
    fs.writeFileSync(CONFIG_PATH, JSON.stringify(raw, null, 2));
  }
  return config;
}

export function getConfig() { return config || loadConfig(); }

export function saveConfigPatch(patch) {
  let raw = {};
  try { raw = JSON.parse(fs.readFileSync(CONFIG_PATH, 'utf8')); } catch {}
  Object.assign(raw, patch);
  fs.writeFileSync(CONFIG_PATH, JSON.stringify(raw, null, 2));
  config = { ...DEFAULTS, ...raw };
}

// Small persistent key/value state (session names, clipboard history...)
let state = null;
let stateTimer = null;
export function getState() {
  if (!state) {
    let raw = '{}';
    try { raw = fs.readFileSync(STATE_PATH, 'utf8'); } catch {}
    // Drop the shell setup line older versions recorded as a typed command.
    try { state = JSON.parse(raw, (k, v) => (Array.isArray(v) ? v.filter((x) => !(x && typeof x.c === 'string' && x.c.includes('deskd-init'))) : (k === 'lastCommand' && typeof v === 'string' && v.includes('deskd-init') ? '' : v))); } catch { state = {}; }
  }
  return state;
}
export function saveState() {
  clearTimeout(stateTimer);
  stateTimer = setTimeout(() => {
    try { fs.writeFileSync(STATE_PATH, JSON.stringify(state, null, 1)); } catch {}
  }, 500);
}

export function log(...args) {
  const line = new Date().toISOString() + ' ' + args.map(a => typeof a === 'string' ? a : JSON.stringify(a)).join(' ');
  console.log(line);
  try { fs.appendFileSync(path.join(LOG_DIR, 'deskd.log'), line + '\n'); } catch {}
}
