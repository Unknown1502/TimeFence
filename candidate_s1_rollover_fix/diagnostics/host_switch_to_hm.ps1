# Owner-run host switch helper for BACKEND_SWITCH_GUIDE.md. Run in an ELEVATED PowerShell.
#   Default (no switch): backup + read-only inventory only, changes nothing.
#   -Apply             : after the backup, disables the three features and sets hypervisorlaunchtype off.
# Never reboots, never touches VBS/HVCI/Credential Guard (do Memory Integrity in the Windows Security UI).
# Reversal: see "3. Reversal" in BACKEND_SWITCH_GUIDE.md; the exact pre-change state is recorded in the log.
param([switch]$Apply)

$ErrorActionPreference = 'Stop'
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Not elevated: open PowerShell as Administrator and re-run.' -ForegroundColor Red
    exit 2
}

$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$outDir = Join-Path $env:USERPROFILE 'Desktop'
$bak    = Join-Path $outDir "bcd-before-vbox-hm_$stamp.bak"
$log    = Join-Path $outDir "host-switch-to-hm_$stamp.log"
Start-Transcript -Path $log | Out-Null

Write-Host '=== 1. Backup and pre-change state ==='
if (Test-Path $bak) { throw "Backup already exists: $bak" }
bcdedit.exe /export $bak
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $bak)) { throw 'BCD export failed; nothing was changed.' }
Write-Host "BCD backup: $bak"
bcdedit.exe /enum '{current}'
$features = 'Microsoft-Hyper-V-All', 'VirtualMachinePlatform', 'HypervisorPlatform'
$before = @{}
foreach ($f in $features) {
    $s = (Get-WindowsOptionalFeature -Online -FeatureName $f).State
    $before[$f] = $s
    Write-Host ('{0,-26} {1}' -f $f, $s)
}
$dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard
Write-Host ('VBS status {0}; services configured {1}; running {2}' -f $dg.VirtualizationBasedSecurityStatus, ($dg.SecurityServicesConfigured -join ','), ($dg.SecurityServicesRunning -join ','))

if (-not $Apply) {
    Write-Host "`nInventory only. Re-run with -Apply to make the changes. Log: $log"
    Stop-Transcript | Out-Null
    exit 0
}

Write-Host "`n=== 3. Applying (no reboot) ==="
foreach ($f in $features) {
    if ($before[$f] -eq 'Enabled') { Disable-WindowsOptionalFeature -Online -FeatureName $f -NoRestart | Out-Null; Write-Host "Disabled $f" }
    else { Write-Host "$f already $($before[$f]); left alone" }
}
bcdedit.exe /set '{current}' hypervisorlaunchtype off
if ($LASTEXITCODE -ne 0) { throw 'bcdedit failed; use the identifier shown by bcdedit /enum all, do not guess.' }
bcdedit.exe /enum '{current}'

Write-Host "`nDone. Remaining by hand: Memory Integrity OFF in Windows Security, stop the VM cleanly, then FULL shutdown (not Restart) and power on."
Write-Host "Log: $log"
Stop-Transcript | Out-Null
