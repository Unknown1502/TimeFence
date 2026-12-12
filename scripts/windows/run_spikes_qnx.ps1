<#
.SYNOPSIS
  Run feasibility-gate spikes A-D on the QNX guest from Windows and keep every raw byte (docs/GATE.md "How to run").

.DESCRIPTION
  Executes the deployed spike binaries over ssh, one remote shell script per spike, and writes for each:
    <OutDir>\spike-<x>[-<Tag>].log   header (UTC time, exact ssh command, remote script), STDOUT, STDERR, exit status
  and appends one line per `RESULT` row to <OutDir>\spike-results[-<Tag>].tsv.
  Nothing is filtered, retried or averaged; failed or timed-out runs are logged like any other.
  This script makes no pass/fail decision of its own: the verdicts are the programs' own RESULT lines
  (decision logic: tests/spike/spike_criteria.h, thresholds frozen in docs/GATE.md).

  Exit: 0 every requested spike ran to completion (verdicts may still be FAIL), 1 a spike timed out or ssh failed, 2 usage.

.PARAMETER Spike     A, B, C, C-nonroot, D, or All (default All = A,B,C,C-nonroot,D in the GATE.md order).
.PARAMETER Tag       Suffix for log names so repeated runs never overwrite earlier evidence.
.PARAMETER TimeoutS  Per-spike wall-clock limit on the host side (default 180 s).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [ValidateSet('A', 'B', 'C', 'C-nonroot', 'D', 'All')][string]$Spike = 'All',
    [string]$Tag = '',
    [string]$HostAlias = 'tf-qnx',
    [string]$SshConfig = 'C:\tf-qnx\keys\ssh_config',
    [string]$DestDir = '/tmp/timefence',
    [int]$TimeoutS = 180
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

if ($Tag -and $Tag -notmatch '^[A-Za-z0-9_-]+$') { [Console]::Error.WriteLine('run_spikes_qnx: bad Tag'); exit 2 }
if ($DestDir -notmatch '^/[A-Za-z0-9._/-]+$' -or $DestDir -match '\.\.') { [Console]::Error.WriteLine('run_spikes_qnx: bad DestDir'); exit 2 }
if (-not (Test-Path -LiteralPath $SshConfig)) { [Console]::Error.WriteLine("run_spikes_qnx: no ssh config $SshConfig"); exit 2 }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$sfx = if ($Tag) { "-$Tag" } else { '' }

$d = $DestDir
# Each remote script starts its hog in the background, records the hog's own exit status, and never leaves it running.
$scripts = [ordered]@{
    'A'         = "cd $d; ./spike_hog --threads 1 --seconds 12 > hog-a.out 2>&1 & HP=`$!; sleep 1; ./spike_governor `$HP --follow-s 30; echo governor_exit=`$?; wait `$HP; echo hog_exit=`$?; cat hog-a.out"
    'B'         = "cd $d; ./spike_hog --threads 1 --seconds 150 > hog-b.out 2>&1 & HP=`$!; sleep 1; ./spike_timer `$HP --trials 20 --budget-ms 20; echo timer_exit=`$?; kill `$HP; wait `$HP; echo hog_exit=`$?; cat hog-b.out"
    'C'         = "cd $d; ./spike_hog --threads 2 --seconds 60 > hog-c.out 2>&1 & HP=`$!; sleep 1; ./spike_sched `$HP --threads 2; echo sched_exit=`$?; kill `$HP; wait `$HP; echo hog_exit=`$?; cat hog-c.out"
    'C-nonroot' = "cd $d; ./spike_hog --threads 2 --seconds 60 > hog-cn.out 2>&1 & HP=`$!; sleep 1; su qnxuser -c '$d/spike_sched '`$HP' --threads 2'; echo sched_nonroot_exit=`$?; kill `$HP; wait `$HP; echo hog_exit=`$?; cat hog-cn.out"
    'D'         = "cd $d; ./spike_notify; echo notify_exit=`$?"
}
$logName = @{ 'A' = 'spike-a'; 'B' = 'spike-b'; 'C' = 'spike-c'; 'C-nonroot' = 'spike-c-nonroot'; 'D' = 'spike-d' }
$todo = if ($Spike -eq 'All') { @($scripts.Keys) } else { @($Spike) }

function Invoke-Remote([string]$script, [int]$timeoutS) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'ssh.exe'
    $psi.Arguments = "-F `"$SshConfig`" $HostAlias `"$script`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync()
    $e = $p.StandardError.ReadToEndAsync()
    $timedOut = -not $p.WaitForExit($timeoutS * 1000)
    if ($timedOut) { try { $p.Kill() } catch { } ; $p.WaitForExit() }
    [pscustomobject]@{ Out = $o.Result; Err = $e.Result; Exit = $p.ExitCode; TimedOut = $timedOut; Args = $psi.Arguments }
}

$anyBad = $false
$tsv = Join-Path $OutDir "spike-results$sfx.tsv"
foreach ($k in $todo) {
    $start = (Get-Date).ToUniversalTime()
    $r = Invoke-Remote $scripts[$k] $TimeoutS
    $end = (Get-Date).ToUniversalTime()
    $file = Join-Path $OutDir ($logName[$k] + $sfx + '.log')
    $hdr = @(
        "spike=$k tag=$Tag",
        "start_utc=$($start.ToString('o')) end_utc=$($end.ToString('o'))",
        "host_command=ssh.exe $($r.Args)",
        "ssh_exit=$($r.Exit) host_timeout=$($r.TimedOut) timeout_s=$TimeoutS",
        '----- STDOUT -----'
    )
    Set-Content -LiteralPath $file -Value $hdr -Encoding utf8
    Add-Content -LiteralPath $file -Value $r.Out -Encoding utf8
    Add-Content -LiteralPath $file -Value '----- STDERR -----' -Encoding utf8
    Add-Content -LiteralPath $file -Value $r.Err -Encoding utf8
    foreach ($line in ($r.Out -split "`r?`n")) {
        if ($line -match '^RESULT\s+(\S+)\s+(PASS|FAIL|INFO)\s*(.*)$') {
            $logFile = $logName[$k] + $sfx + '.log'
            Add-Content -LiteralPath $tsv -Value ("{0}`t{1}`t{2}`t{3}`t{4}" -f $k, $Matches[1], $Matches[2], $logFile, $Matches[3]) -Encoding utf8
        }
    }
    if ($r.TimedOut -or $r.Exit -ne 0) { $anyBad = $true }
    Write-Host ("{0,-10} ssh_exit={1} timeout={2} log={3}" -f $k, $r.Exit, $r.TimedOut, $file)
}
if ($anyBad) { exit 1 } else { exit 0 }


