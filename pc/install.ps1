# NOTE: restarting closes the terminals opened from the tablet (they live in the service).
# Paper Desk - PC side installer (Windows 10/11).
#   powershell -ExecutionPolicy Bypass -File pc\install.ps1
#   options: -NoClaude  (do not connect Claude Code)
#            -NoService (install everything but do not start the background service)
# Safe to run again (after a git pull, for instance).
param([switch]$NoClaude, [switch]$NoService)
$ErrorActionPreference = 'Stop'
$pc = Split-Path -Parent $MyInvocation.MyCommand.Path
function Step($t) { Write-Host "`n== $t" -ForegroundColor Cyan }
function Fail($t) { Write-Host "ERREUR : $t" -ForegroundColor Red; exit 1 }
function Has($c) { [bool](Get-Command $c -ErrorAction SilentlyContinue) }

Step '1/6 Prerequis'
if (-not (Has node)) { Fail 'Node.js 20+ introuvable : winget install OpenJS.NodeJS.LTS, puis rouvrez le terminal.' }
$nodeMajor = [int]((node -v) -replace '^v(\d+).*', '$1')
if ($nodeMajor -lt 20) { Fail "Node.js $(node -v) trop ancien : il faut la version 20 ou plus." }
if (-not (Has python)) { Write-Host 'Python introuvable : les apercus PDF ne marcheront pas (winget install Python.Python.3.12).' -ForegroundColor Yellow }
if (-not (Has tailscale)) { Write-Host 'Tailscale introuvable : la tablette ne marchera qu en USB (winget install Tailscale.Tailscale).' -ForegroundColor Yellow }
Write-Host "Node $(node -v) OK"

Step '2/6 Dependances Node'
# A running service locks node-pty's files: stop it first (restarted at step 6).
if (Get-ScheduledTask -TaskName 'PaperDesk' -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName 'PaperDesk' }
Get-CimInstance Win32_Process -Filter "Name='wscript.exe'" | Where-Object { $_.CommandLine -like '*run-hidden.vbs*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }
Get-Process consolehelper -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 500
Push-Location $pc
try {
  if (Test-Path package-lock.json) { npm ci --no-audit --no-fund } else { npm install --no-audit --no-fund }
  if ($LASTEXITCODE -ne 0) { Fail 'npm a echoue (voir ci-dessus).' }
} finally { Pop-Location }

Step '3/6 Apercus PDF (PyMuPDF)'
if (Has python) {
  python -c "import fitz" 2>$null
  if ($LASTEXITCODE -ne 0) { python -m pip install --user --quiet pymupdf; if ($LASTEXITCODE -ne 0) { Write-Host 'pip a echoue : apercus PDF indisponibles.' -ForegroundColor Yellow } }
  else { Write-Host 'deja installe' }
}

Step '4/6 Assistant console (lecture des terminaux deja ouverts sur le PC)'
$helper = Join-Path $pc 'bin\consolehelper.exe'
$goBin = Join-Path $env:USERPROFILE 'tools\go\bin'
if (Test-Path $goBin) { $env:Path = "$goBin;$env:Path" }
if (Has go) {
  Push-Location (Join-Path $pc 'consolehelper')
  try {
    $env:GOOS = 'windows'; $env:GOARCH = 'amd64'
    go build -trimpath -ldflags='-s -w' -o ..\bin\consolehelper.new.exe .
    if ($LASTEXITCODE -ne 0) { Fail 'compilation de consolehelper echouee.' }
  } finally { Pop-Location; Remove-Item Env:GOOS, Env:GOARCH -ErrorAction SilentlyContinue }
  Get-Process consolehelper -ErrorAction SilentlyContinue | Stop-Process -Force
  Move-Item -Force (Join-Path $pc 'bin\consolehelper.new.exe') $helper
  Write-Host 'consolehelper.exe compile'
} elseif (Test-Path $helper) { Write-Host 'Go absent : consolehelper.exe existant conserve.' }
else { Write-Host 'Go introuvable (winget install GoLang.Go) : les terminaux ouverts directement sur le PC ne seront pas visibles. Le reste marche.' -ForegroundColor Yellow }

Step '5/6 Commande "paper" et Claude Code'
$bin = Join-Path $pc 'bin'
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($userPath -split ';') -notcontains $bin) {
  [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $bin), 'User')
  Write-Host "$bin ajoute au PATH (nouveaux terminaux)"
} else { Write-Host 'paper deja dans le PATH' }
if ($NoClaude) { Write-Host 'Claude Code : ignore (-NoClaude)' }
else { node (Join-Path $bin 'setup-claude.js'); if ($LASTEXITCODE -ne 0) { Fail 'configuration de Claude Code echouee.' } }

Step '6/6 Service en arriere-plan'
if ($NoService) { Write-Host 'ignore (-NoService). Lancement manuel : node pc\src\main.js' }
else {
  & (Join-Path $pc 'install-service.ps1')
  Start-ScheduledTask -TaskName 'PaperDesk'
  $ok = $false
  for ($i = 0; $i -lt 20 -and -not $ok; $i++) { Start-Sleep -Milliseconds 500; $ok = [bool](Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue) }
  if ($ok) { Write-Host 'Service demarre sur le port 8765' -ForegroundColor Green }
  else { Fail "le service ne demarre pas : voir $env:LOCALAPPDATA\PaperDesk\logs\daemon.out" }
}

$ts = ''
if (Has tailscale) { $ts = (tailscale ip -4 2>$null | Select-Object -First 1) }
Write-Host "`nPC pret." -ForegroundColor Green
if ($ts) { Write-Host "Adresse Tailscale du PC : $ts" }
Write-Host 'Etape suivante : branchez la tablette en USB, puis dans Git Bash :  tools/install-tablet.sh'
