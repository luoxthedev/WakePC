# Installe (ou met à jour) l'agent WakePC : il donne les perfs du PC à l'app iPhone via Tailscale.
# Lancement : clic droit sur install.bat > Exécuter en tant qu'administrateur
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    Write-Host "Il faut lancer ce script en administrateur (double-clic sur le .bat, puis Oui)." -ForegroundColor Red
    Read-Host "Appuie sur Entrée pour fermer"
    exit 1
}
$LogFile = Join-Path $PSScriptRoot 'install.log'
try { Start-Transcript -Path $LogFile -Force | Out-Null } catch { }
trap {
    Write-Host ""
    Write-Host "ERREUR : $_" -ForegroundColor Red
    Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkGray
    Write-Host "Détails enregistrés dans : $LogFile" -ForegroundColor Yellow
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}

$ErrorActionPreference = 'Stop'
$TaskName   = 'WakePCAgent'
$Port       = 47115
$InstallDir = Join-Path $env:ProgramFiles 'WakePCAgent'
$DataDir    = Join-Path $env:ProgramData 'WakePCAgent'
$ConfigPath = Join-Path $DataDir 'config.json'
$SourceExe  = Join-Path $PSScriptRoot 'WakePCAgent.exe'

function Step($text) { Write-Host "`n> $text" -ForegroundColor Cyan }

if (-not (Test-Path $SourceExe)) { throw "WakePCAgent.exe introuvable à côté de ce script." }

Step "Arrêt de l'ancienne version (si elle existe)"
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Get-Process WakePCAgent -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

Step "Copie de l'agent dans $InstallDir"
New-Item -ItemType Directory -Force -Path $InstallDir, $DataDir | Out-Null
Copy-Item $SourceExe (Join-Path $InstallDir 'WakePCAgent.exe') -Force

Step "Code d'accès"
$token = $null
$githubToken = $null
if (Test-Path $ConfigPath) {
    try {
        $old = Get-Content $ConfigPath -Raw | ConvertFrom-Json
        $token = $old.token
        $githubToken = $old.githubToken
    } catch { }
}
if (-not $token) {
    $alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'.ToCharArray()
    $bytes = New-Object byte[] 12
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $chars = $bytes | ForEach-Object { $alphabet[$_ % $alphabet.Length] }
    $token = (($chars[0..3] -join ''), ($chars[4..7] -join ''), ($chars[8..11] -join '')) -join '-'
    Write-Host "  Nouveau code créé."
} else {
    Write-Host "  Code existant conservé."
}
# Mises à jour automatiques : les releases sont publiques, aucune clé n'est nécessaire.
# (Une ancienne clé GitHub éventuellement enregistrée est conservée, elle ne gêne pas.)

@{ port = $Port; token = $token; githubToken = $githubToken } | ConvertTo-Json | Set-Content -Path $ConfigPath -Encoding UTF8
# Seuls les administrateurs et le système peuvent lire le code
icacls $DataDir /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" | Out-Null

Step "Pilote PawnIO (températures CPU et ventilateurs)"
$pawn = Get-Service -Name 'PawnIO' -ErrorAction SilentlyContinue
if ($pawn) {
    Write-Host "  Déjà installé."
} elseif (Get-Command winget -ErrorAction SilentlyContinue) {
    winget install --id namazso.PawnIO -e --silent --accept-source-agreements --accept-package-agreements
} else {
    Write-Host "  winget absent : installe PawnIO depuis https://pawnio.eu pour avoir la température CPU." -ForegroundColor Yellow
}

Step "Pare-feu : port $Port ouvert uniquement pour Tailscale"
Get-NetFirewallRule -DisplayName 'WakePC Agent' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'WakePC Agent' -Direction Inbound -Protocol TCP -LocalPort $Port `
    -RemoteAddress '100.64.0.0/10' -Action Allow -Profile Any | Out-Null

Step "Démarrage automatique à l'ouverture de session"
$user      = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$action    = New-ScheduledTaskAction -Execute (Join-Path $InstallDir 'WakePCAgent.exe')
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User $user
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal `
    -Settings $settings -Description "Donne les perfs du PC à l'app Réveil PC" -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName

Step "Vérification"
$ok = $false
for ($i = 0; $i -lt 15 -and -not $ok; $i++) {
    Start-Sleep -Seconds 2
    try {
        $stats = Invoke-RestMethod "http://localhost:$Port/api/stats" -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 3
        if ($stats.hostname) { $ok = $true }
    } catch { }
}
if ($ok) {
    Write-Host "  L'agent répond." -ForegroundColor Green
    if ($stats.cpu) { Write-Host ("  CPU : {0}  ({1} %, {2} °C)" -f $stats.cpu.name, $stats.cpu.load, $stats.cpu.temperature) }
    if (-not $stats.sensorsDriver) {
        Write-Host "  Température CPU pas encore dispo : redémarre le PC une fois (pilote PawnIO)." -ForegroundColor Yellow
    }
} else {
    Write-Host "  L'agent ne répond pas. Journal : $DataDir\agent.log" -ForegroundColor Red
}

$tsIp = $null
$tsExe = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
if (Test-Path $tsExe) { $tsIp = (& $tsExe ip -4 2>$null | Select-Object -First 1) }

Write-Host ""
Write-Host "=============================================" -ForegroundColor Green
Write-Host "  À mettre dans l'app (Réglages des perfs) :" -ForegroundColor Green
Write-Host ("  Adresse : {0}" -f $(if ($tsIp) { $tsIp } else { "IP Tailscale du PC (100.x.x.x)" }))
Write-Host "  Port    : $Port"
Write-Host "  Code    : $token"
Write-Host "  (Clic droit sur l'icône près de l'horloge > Copier le code d'accès)"
Write-Host "=============================================" -ForegroundColor Green
Write-Host ""
try { Stop-Transcript | Out-Null } catch { }
