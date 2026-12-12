# Read-only VirtualBox backend check (HM vs NEM/WHP). Changes nothing.
# Usage: powershell -NoProfile -File verify_hm_backend.ps1 [-VmName timefence-qnx]
# Exit codes: 0 = affirmative HM evidence, 1 = NEM/WHP active, 2 = inconclusive (read the log by hand).
param([string]$VmName = 'timefence-qnx')

$ErrorActionPreference = 'Stop'
$vbm = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'

Write-Host '=== 1. Host: hypervisor / VBS / HVCI ==='
$hv = (Get-CimInstance Win32_ComputerSystem).HypervisorPresent
Write-Host ('HypervisorPresent                 : {0}' -f $hv)
$dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard
Write-Host ('VBS status (0 off, 1 on, 2 run)   : {0}' -f $dg.VirtualizationBasedSecurityStatus)
Write-Host ('SecurityServicesConfigured        : {0}  (1 = Credential Guard, 2 = HVCI)' -f ($dg.SecurityServicesConfigured -join ','))
Write-Host ('SecurityServicesRunning           : {0}' -f ($dg.SecurityServicesRunning -join ','))
$bcd = & bcdedit.exe /enum 2>&1 | Select-String 'hypervisorlaunchtype'
if ($bcd) { Write-Host ('bcdedit                           : {0}' -f ($bcd.Line.Trim())) }
else { Write-Host 'bcdedit                           : no hypervisorlaunchtype shown (needs elevation, or value absent)' }

Write-Host ''
Write-Host '=== 2. VM and its current VBox.log ==='
$info = & $vbm showvminfo $VmName --machinereadable
$state = ($info | Select-String '^VMState="(.*)"').Matches[0].Groups[1].Value
$logDir = ($info | Select-String '^LogFldr="(.*)"').Matches[0].Groups[1].Value -replace '\\\\', '\'
Write-Host ('VMState                           : {0}' -f $state)
if ($state -ne 'running') { Write-Host 'VM is not running: start it, then re-run (the log only reflects the latest start).'; exit 2 }
$log = Join-Path $logDir 'VBox.log'
Write-Host ('Log                               : {0}' -f $log)
Write-Host ('Log opened                        : {0}' -f ((Select-String -Path $log -Pattern 'Log opened' -List).Line))

$nemFallback = Select-String -Path $log -Pattern 'Attempting fall back to NEM'
$snail       = Select-String -Path $log -Pattern 'Snail execution mode is active'
$gip         = Select-String -Path $log -Pattern 'TM: GIP - u32Mode' -List
$hmLines     = Select-String -Path $log -Pattern 'HM:.*(VT-x|AMD-V)' | Where-Object { $_.Line -notmatch 'not available|fall back' }

if ($gip) { Write-Host ('GIP                               : {0}' -f ($gip.Line -replace '^\S+\s+', '')) }

Write-Host ''
Write-Host '=== 3. Verdict ==='
if ($nemFallback -or $snail) {
    Write-Host 'NEM/WHP ACTIVE (not HM). Acceptance tests must NOT be treated as HM runs.' -ForegroundColor Red
    $nemFallback | ForEach-Object { Write-Host ('  ' + $_.Line) }
    $snail       | ForEach-Object { Write-Host ('  ' + $_.Line) }
    exit 1
}
if ($hmLines) {
    Write-Host 'No NEM markers and affirmative HM lines found:' -ForegroundColor Green
    $hmLines | Select-Object -First 5 | ForEach-Object { Write-Host ('  ' + $_.Line) }
    Write-Host 'Still confirm by eye, then run the TimeFence-free timer probe before any acceptance test.'
    exit 0
}
Write-Host 'INCONCLUSIVE: no NEM markers, but no affirmative HM line either. Read the log by hand.' -ForegroundColor Yellow
exit 2
