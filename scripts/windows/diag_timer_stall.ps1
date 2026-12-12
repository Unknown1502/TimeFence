<#
.SYNOPSIS
  Bounded diagnostic for the "2 vCPU: sleeping thread is not woken while another CPU spins" defect.

.DESCRIPTION
  Runs ONLY on a throw-away clone VM (never the known-good 1-vCPU VM). For each variant it powers the clone off,
  applies exactly ONE VBoxManage change on top of the base 2-vCPU settings, boots, and runs the diagnostic probe
  `clkprobe` (main thread spins 3 s, a second thread sleeps 8 x 100 ms). Every step has a time limit; the probe itself ends
  after 3 s even if the defect is present, so nothing can hang the guest indefinitely.

  Expected result for a healthy guest: the first sleep takes about 100 ms (< 500 ms). Defect: it takes about 3 s.
  Output: <OutDir>\diag-<variant>.txt (raw) and <OutDir>\diag-summary.tsv. Nothing is retried; every variant runs once.

.PARAMETER Vm       Name of the diagnostic clone (must not be 'timefence-qnx' or the baseline clone).
.PARAMETER Port     Host port forwarded to the clone's sshd (default 2223).
.PARAMETER Variants Names from the table below.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$Vm = 'timefence-qnx-2vcpu-diag',
    [int]$Port = 2223,
    [string[]]$Variants = @('base2', 'nested-off', 'hpet-on', 'x2apic-off'),
    [string]$Key = 'C:\tf-qnx\keys\tf_ed25519'
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$vb = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'
if ($Vm -in @('timefence-qnx', 'timefence-qnx-baseline-1vcpu', 'SIFT-Workstation')) { [Console]::Error.WriteLine("diag: refusing to touch $Vm"); exit 2 }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# one change on top of the base (2 vCPU, nested HW virt as cloned) per variant; 'undo' restores the base for the next one
$table = @{
    'base2'      = @{ apply = @('--cpus', '2'); undo = @() }
    'nested-off' = @{ apply = @('--nested-hw-virt', 'off'); undo = @('--nested-hw-virt', 'on') }
    'hpet-on'    = @{ apply = @('--hpet', 'on'); undo = @('--hpet', 'off') }
    'x2apic-off' = @{ apply = @('--x2apic', 'off'); undo = @('--x2apic', 'on') }
    'pv-hyperv'  = @{ apply = @('--paravirt-provider', 'hyperv'); undo = @('--paravirt-provider', 'kvm') }
    'pv-legacy'  = @{ apply = @('--paravirt-provider', 'legacy'); undo = @('--paravirt-provider', 'kvm') }
    'pv-minimal' = @{ apply = @('--paravirt-provider', 'minimal'); undo = @('--paravirt-provider', 'kvm') }
}
function Ssh([string]$cmd, [int]$t) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'ssh.exe'
    $psi.Arguments = "-i $Key -p $Port -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=5 -o Ciphers=aes128-ctr -o MACs=hmac-sha2-256 root@127.0.0.1 `"$cmd`""
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $to = -not $p.WaitForExit($t * 1000)
    if ($to) { try { $p.Kill() } catch { }; $p.WaitForExit() }
    [pscustomobject]@{ Out = $o.Result; Err = $e.Result; Exit = $p.ExitCode; TimedOut = $to; Ms = [int]$sw.Elapsed.TotalMilliseconds }
}
function Boot { & $vb startvm $Vm --type headless | Out-Null; for ($i = 0; $i -lt 10; $i++) { Start-Sleep 4; if ((Ssh 'echo up' 8).Out -match 'up') { return $true } }; $false }
function Off { try { & $vb controlvm $Vm poweroff 2>&1 | Out-Null } catch { }; Start-Sleep 3 }  # 'not running' is fine

$null = & $vb showvminfo $Vm --machinereadable
if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine("diag: VM $Vm not found (clone the baseline first)"); exit 2 }
$tsv = Join-Path $OutDir 'diag-summary.tsv'
foreach ($v in $Variants) {
    if (-not $table.ContainsKey($v)) { [Console]::Error.WriteLine("diag: unknown variant $v"); exit 2 }
    Off
    if ($table[$v].apply.Count -gt 0) { & $vb modifyvm $Vm @($table[$v].apply) }
    $cfg = (& $vb showvminfo $Vm --machinereadable | Select-String '^(cpus|nestedhwvirt|hpet|x2apic|paravirtprovider)=' | ForEach-Object Line) -join ' '
    $up = Boot
    $file = Join-Path $OutDir "diag-$v.txt"
    "variant=$v utc=$((Get-Date).ToUniversalTime().ToString('o'))`nconfig: $cfg`nbooted=$up" | Set-Content $file -Encoding utf8
    $verdict = 'NOBOOT'
    if ($up) {
        $r = Ssh 'cd /tmp/timefence; ./clkprobe 3 1' 30
        Add-Content $file -Value "host_ms=$($r.Ms) timeout=$($r.TimedOut) exit=$($r.Exit)`n$($r.Out)`n$($r.Err)" -Encoding utf8
        $m = [regex]::Match($r.Out, 'sleep100ms #0 actual=(\d+) ns')
        $verdict = if ($r.TimedOut -or -not $m.Success) { 'HANG-OR-NO-OUTPUT' } elseif ([int64]$m.Groups[1].Value -lt 500000000) { 'OK' } else { 'STALL' }
    }
    Add-Content $tsv -Value "$v`t$verdict`t$cfg" -Encoding utf8
    Write-Host "$v -> $verdict ($cfg)"
    if ($table[$v].undo.Count -gt 0) { Off; & $vb modifyvm $Vm @($table[$v].undo) }
}
Off
exit 0
