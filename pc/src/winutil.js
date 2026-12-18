// Windows helpers that need PowerShell / COM: Explorer windows, clipboard,
// recycle bin, other terminal windows (UI Automation), window capture.
import { spawn, execFile } from 'node:child_process';
import path from 'node:path';
import fs from 'node:fs';
import { CACHE_DIR } from './config.js';

export function ps(script, { timeout = 20000, sta = false } = {}) {
  const full = "$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.Encoding]::UTF8;\n" + script;
  const enc = Buffer.from(full, 'utf16le').toString('base64');
  const args = ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass'];
  if (sta) args.push('-STA');
  args.push('-EncodedCommand', enc);
  return new Promise((resolve, reject) => {
    const p = spawn('powershell.exe', args, { windowsHide: true });
    let out = '', err = '';
    const t = setTimeout(() => { p.kill(); reject(new Error('PowerShell timeout')); }, timeout);
    p.stdout.on('data', d => out += d.toString('utf8'));
    p.stderr.on('data', d => err += d.toString('utf8'));
    p.on('close', code => {
      clearTimeout(t);
      if (code !== 0 && !out.trim()) reject(new Error(err.trim().split('\n').slice(-3).join(' ') || 'PowerShell ' + code));
      else resolve(out);
    });
    p.on('error', e => { clearTimeout(t); reject(e); });
  });
}

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

function parseJsonArray(out) {
  const t = out.trim();
  if (!t) return [];
  const v = JSON.parse(t);
  return Array.isArray(v) ? v : [v];
}

// ------------------------------------------------------------ Explorer windows
let explorerCache = { at: 0, data: [] };
export async function explorerWindows() {
  if (Date.now() - explorerCache.at < 1500) return explorerCache.data;
  const out = await ps(`
$sh = New-Object -ComObject Shell.Application
$res = @()
foreach ($w in @($sh.Windows())) {
  try {
    if (-not $w.FullName -or $w.FullName -notmatch 'explorer\\.exe$') { continue }
    $doc = $w.Document
    $p = $doc.Folder.Self.Path
    $sel = @()
    try { foreach ($i in @($doc.SelectedItems())) { $sel += $i.Path } } catch {}
    $res += [pscustomobject]@{ hwnd = [int64]$w.HWND; title = $w.LocationName; path = $p; selected = $sel }
  } catch {}
}
ConvertTo-Json -InputObject @($res) -Depth 4 -Compress`, { timeout: 15000 });
  const data = parseJsonArray(out).filter(w => w && w.path);
  explorerCache = { at: Date.now(), data };
  return data;
}

// Open a folder in a new Explorer window on the PC (for when you are back).
export async function explorerOpen(p) {
  spawn('explorer.exe', [p], { detached: true, stdio: 'ignore' }).unref();
}

// ------------------------------------------------------------ clipboard
export async function clipboardGet() {
  const out = await ps(`
Add-Type -AssemblyName System.Windows.Forms
$r = @{ text = ''; files = @() }
if ([System.Windows.Forms.Clipboard]::ContainsFileDropList()) { $r.files = @([System.Windows.Forms.Clipboard]::GetFileDropList()) }
if ([System.Windows.Forms.Clipboard]::ContainsText()) { $r.text = [System.Windows.Forms.Clipboard]::GetText() }
$r.image = [System.Windows.Forms.Clipboard]::ContainsImage()
ConvertTo-Json -InputObject $r -Compress`, { sta: true });
  return JSON.parse(out.trim() || '{}');
}

export async function clipboardSetText(text) {
  const tmp = path.join(CACHE_DIR, 'clip.txt');
  fs.writeFileSync(tmp, text, 'utf8');
  await ps(`Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.Clipboard]::SetText([IO.File]::ReadAllText(${q(tmp)}, [Text.Encoding]::UTF8))`, { sta: true });
}

export async function clipboardSetFiles(files, cut = false) {
  const list = files.map(q).join(',');
  await ps(`Add-Type -AssemblyName System.Windows.Forms
$c = New-Object System.Collections.Specialized.StringCollection
foreach ($f in @(${list})) { [void]$c.Add($f) }
$d = New-Object System.Windows.Forms.DataObject
$d.SetFileDropList($c)
$ms = New-Object IO.MemoryStream(,[byte[]](${cut ? 2 : 5},0,0,0))
$d.SetData('Preferred DropEffect', $ms)
[System.Windows.Forms.Clipboard]::SetDataObject($d, $true)`, { sta: true });
}

export async function clipboardImageToFile(dest) {
  await ps(`Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing
$i = [System.Windows.Forms.Clipboard]::GetImage()
if (-not $i) { throw 'no image' }
$i.Save(${q(dest)}, [System.Drawing.Imaging.ImageFormat]::Png)`, { sta: true });
  return dest;
}

// ------------------------------------------------------------ recycle bin
export async function recycle(paths) {
  const list = paths.map(q).join(',');
  await ps(`Add-Type -AssemblyName Microsoft.VisualBasic
foreach ($p in @(${list})) {
  if (Test-Path -LiteralPath $p -PathType Container) {
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
  } else {
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
  }
}`, { timeout: 120000 });
}

// ------------------------------------------------------------ other terminal windows
// Terminals that were not opened from the tablet (Windows Terminal, conhost):
// their visible text through UI Automation. Read-only.
const UIA_PRELUDE = `
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::RootElement
$cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window)
`;

export async function foreignTerminals() {
  const out = await ps(UIA_PRELUDE + `
$res = @()
foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)) {
  try {
    $cls = $w.Current.ClassName
    if ($cls -ne 'CASCADIA_HOSTING_WINDOW_CLASS' -and $cls -ne 'ConsoleWindowClass') { continue }
    $res += [pscustomobject]@{ hwnd = [int64]$w.Current.NativeWindowHandle; title = $w.Current.Name; kind = $(if ($cls -eq 'ConsoleWindowClass') { 'console' } else { 'wt' }); pid = $w.Current.ProcessId }
  } catch {}
}
ConvertTo-Json -InputObject @($res) -Compress`, { timeout: 20000 });
  return parseJsonArray(out);
}

export async function foreignTerminalText(hwnd) {
  const out = await ps(UIA_PRELUDE + `
$w = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]${Number(hwnd)})
$tp = [System.Windows.Automation.TextPattern]::Pattern
$texts = @()
$all = $w.FindAll([System.Windows.Automation.TreeScope]::Subtree, [System.Windows.Automation.Condition]::TrueCondition)
foreach ($e in $all) {
  $o = $null
  if ($e.TryGetCurrentPattern($tp, [ref]$o)) { $texts += $o.DocumentRange.GetText(200000) }
}
if ($texts.Count -eq 0) {
  $o = $null
  if ($w.TryGetCurrentPattern($tp, [ref]$o)) { $texts += $o.DocumentRange.GetText(200000) }
}
ConvertTo-Json -InputObject @{ title = $w.Current.Name; text = ($texts -join "\`n------\`n") } -Compress`, { timeout: 30000 });
  const r = JSON.parse(out.trim() || '{}');
  // Keep the end: the newest output is at the bottom.
  const lines = (r.text || '').replace(/\r/g, '').split('\n');
  while (lines.length && !lines[lines.length - 1].trim()) lines.pop();
  r.text = lines.slice(-600).join('\n');
  return r;
}

// ------------------------------------------------------------ windows & capture
export async function listWindows() {
  const out = await ps(UIA_PRELUDE + `
$res = @()
foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)) {
  try { if ($w.Current.Name) { $res += [pscustomobject]@{ hwnd = [int64]$w.Current.NativeWindowHandle; title = $w.Current.Name; cls = $w.Current.ClassName } } } catch {}
}
ConvertTo-Json -InputObject @($res) -Compress`);
  return parseJsonArray(out);
}

// Capture one window with PrintWindow (works for most windows even when the
// screens are off), or the whole desktop when hwnd is 0.
export async function captureWindow(hwnd, dest) {
  await ps(`
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public class PDWin {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint f);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
[void][PDWin]::SetProcessDPIAware()
$h = [IntPtr]${Number(hwnd) || 0}
if ($h -eq [IntPtr]::Zero) {
  Add-Type -AssemblyName System.Windows.Forms
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
} else {
  $r = New-Object PDWin+RECT
  [void][PDWin]::GetWindowRect($h, [ref]$r)
  $w = $r.R - $r.L; $hh = $r.B - $r.T
  if ($w -le 0 -or $hh -le 0) { throw 'window has no size (minimised?)' }
  $bmp = New-Object System.Drawing.Bitmap $w, $hh
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $dc = $g.GetHdc()
  [void][PDWin]::PrintWindow($h, $dc, 2)
  $g.ReleaseHdc($dc)
}
$bmp.Save(${q(dest)}, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()`, { timeout: 30000 });
  return dest;
}

export function run(file, args, { cwd, timeout = 30000, input } = {}) {
  return new Promise((resolve) => {
    const p = execFile(file, args, { cwd, timeout, windowsHide: true, maxBuffer: 20 * 1024 * 1024, encoding: 'utf8' },
      (err, stdout, stderr) => resolve({ code: err ? (err.code ?? 1) : 0, stdout: stdout || '', stderr: stderr || '', error: err && !stdout ? String(err.message) : '' }));
    if (input != null) { p.stdin.write(input); p.stdin.end(); }
  });
}
