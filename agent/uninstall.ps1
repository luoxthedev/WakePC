# Désinstalle complètement l'agent WakePC.
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    Write-Host "Il faut lancer ce script en administrateur (double-clic sur le .bat, puis Oui)." -ForegroundColor Red
    Read-Host "Appuie sur Entrée pour fermer"
    exit 1
}
$LogFile = Join-Path $PSScriptRoot 'uninstall.log'
try { Start-Transcript -Path $LogFile -Force | Out-Null } catch { }
trap {
    Write-Host ""
    Write-Host "ERREUR : $_" -ForegroundColor Red
    Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkGray
    Write-Host "Détails enregistrés dans : $LogFile" -ForegroundColor Yellow
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}
$TaskName = 'WakePCAgent'

Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
Get-Process WakePCAgent -ErrorAction SilentlyContinue | Stop-Process -Force
Get-NetFirewallRule -DisplayName 'WakePC Agent' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Start-Sleep -Seconds 1
Remove-Item (Join-Path $env:ProgramFiles 'WakePCAgent') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:ProgramData 'WakePCAgent') -Recurse -Force -ErrorAction SilentlyContinue

Write-Host "Agent WakePC désinstallé. (Le pilote PawnIO reste installé ; il se retire dans Paramètres > Applications.)" -ForegroundColor Green
try { Stop-Transcript | Out-Null } catch { }
