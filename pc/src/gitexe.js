// Which git to run, and how to read the paths it prints.
//
// A PC can have several: the one of MSYS2 or Cygwin, when it comes first in the
// PATH, prints /c/Users/…, has other line-ending settings and does not know the
// saved GitHub login. Git for Windows is the one the user's tools rely on.
import fs from 'node:fs';
import path from 'node:path';

export function findGit(env = process.env, exists = fs.existsSync) {
  if (env.PAPERDESK_GIT) return env.PAPERDESK_GIT;
  for (const base of [env.ProgramW6432, env.ProgramFiles, env.LOCALAPPDATA && path.join(env.LOCALAPPDATA, 'Programs'), env['ProgramFiles(x86)']]) {
    const p = base && path.join(base, 'Git', 'cmd', 'git.exe');
    if (p && exists(p)) return p;
  }
  return 'git';
}
export const GIT = findGit();

// /c/Users/me or /cygdrive/c/Users/me -> C:\Users\me ('' stays '').
export function winPath(p) {
  p = String(p || '').trim();
  if (!p) return '';
  const m = /^(?:\/cygdrive)?\/([a-z])(?:\/(.*))?$/i.exec(p);
  return path.resolve(m ? `${m[1].toUpperCase()}:/${m[2] || ''}` : p);
}
