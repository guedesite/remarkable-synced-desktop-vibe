# Loaded into every PowerShell started by Paper Desk (after the user's profile).
# It reports the current folder and each typed command to the daemon through
# private escape sequences (OSC 7777) that the terminal mirror intercepts, so
# nothing extra is shown on screen.

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

$global:__deskdLastHistoryId = -1
$global:__deskdOrigPrompt = $function:prompt

function global:prompt {
    $e = [char]27; $b = [char]7
    $out = ''
    $h = Get-History -Count 1
    if ($h -and $h.Id -ne $global:__deskdLastHistoryId) {
        $global:__deskdLastHistoryId = $h.Id
        $out += "$e]7777;cmd;" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($h.CommandLine)) + $b
    }
    $p = (Get-Location).ProviderPath
    $out += "$e]7777;cwd;" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($p)) + $b
    $out += "$e]7777;prompt;$b"
    $orig = ''
    if ($global:__deskdOrigPrompt) { $orig = & $global:__deskdOrigPrompt } else { $orig = "PS $p> " }
    return $out + $orig
}

# Short helpers available in tablet terminals.
function global:venv {
    foreach ($d in 'env', 'venv', '.venv') {
        $a = Join-Path (Get-Location) "$d\Scripts\Activate.ps1"
        if (Test-Path $a) { . $a; return }
    }
    Write-Host 'Aucun environnement Python (env, venv, .venv) dans ce dossier.'
}

# Runs commands one after the other and stops at the first failure
# (used by the tablet's git buttons).
function global:__pd_chain {
    param([string[]]$Commands)
    foreach ($c in $Commands) {
        Write-Host "> $c" -ForegroundColor Cyan
        $global:LASTEXITCODE = 0
        Invoke-Expression $c
        if (-not $? -or $LASTEXITCODE -ne 0) {
            Write-Host "Arrêt : « $c » a échoué." -ForegroundColor Red
            return
        }
    }
    Write-Host 'Terminé.' -ForegroundColor Green
}

# A command passed by the tablet (preset, resume...) runs once the shell is ready.
if ($env:DESKD_INIT_CMD) {
    $__c = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:DESKD_INIT_CMD))
    Remove-Item Env:\DESKD_INIT_CMD
    try { [Microsoft.PowerShell.PSConsoleReadLine]::AddToHistory($__c) } catch {}
    Write-Host ("PS " + (Get-Location).ProviderPath + "> " + $__c)
    Invoke-Expression $__c
}
