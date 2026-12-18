#!/usr/bin/env node
// Connects Claude Code to Paper Desk:
//  - installs the "paperpro" skill (send PDFs, screenshots, notes to the tablet)
//  - adds hooks so the tablet is notified when Claude waits for an answer or is done
// Safe to run again: existing hooks are kept, ours are added once.
// A backup of settings.json is written next to it the first time.
//   node pc/bin/setup-claude.js            install
//   node pc/bin/setup-claude.js --remove   remove the hooks and the skill
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const paperJs = path.join(here, 'paper.js');
const claudeDir = path.join(os.homedir(), '.claude');
const settingsPath = path.join(claudeDir, 'settings.json');
const skillSrc = path.join(here, '..', '..', 'claude', 'skills', 'paperpro', 'SKILL.md');
const skillDir = path.join(claudeDir, 'skills', 'paperpro');
const remove = process.argv.includes('--remove');
const EVENTS = ['Notification', 'Stop', 'UserPromptSubmit', 'SessionEnd'];
const command = `node "${paperJs}" hook`;
const isOurs = (h) => typeof h.command === 'string' && /paper\.js"? hook$/.test(h.command);

fs.mkdirSync(claudeDir, { recursive: true });
let settings = {};
if (fs.existsSync(settingsPath)) {
  const raw = fs.readFileSync(settingsPath, 'utf8').replace(/^﻿/, '');
  try { settings = JSON.parse(raw); } catch (e) {
    console.error(`settings.json illisible (${e.message}) : rien n'a été modifié.`);
    process.exit(1);
  }
  const bak = settingsPath + '.bak-paperdesk';
  if (!fs.existsSync(bak)) fs.writeFileSync(bak, raw);
}

settings.hooks = settings.hooks || {};
for (const ev of EVENTS) {
  // Drop our previous entries (the repo may have moved), keep everything else.
  const groups = (settings.hooks[ev] || [])
    .map((g) => ({ ...g, hooks: (g.hooks || []).filter((h) => !isOurs(h)) }))
    .filter((g) => g.hooks.length);
  if (!remove) groups.push({ matcher: '', hooks: [{ type: 'command', command, timeout: 5 }] });
  if (groups.length) settings.hooks[ev] = groups; else delete settings.hooks[ev];
}
fs.writeFileSync(settingsPath, JSON.stringify(settings, null, 2) + '\n');

if (remove) {
  fs.rmSync(skillDir, { recursive: true, force: true });
  console.log('Hooks et skill Paper Desk retirés de Claude Code.');
} else {
  fs.mkdirSync(skillDir, { recursive: true });
  const skill = fs.readFileSync(skillSrc, 'utf8').replaceAll('{{PAPER_JS}}', paperJs);
  fs.writeFileSync(path.join(skillDir, 'SKILL.md'), skill);
  console.log(`Claude Code relié à Paper Desk : skill « paperpro » + hooks (${EVENTS.join(', ')}).`);
}
