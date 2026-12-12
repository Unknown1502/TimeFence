<#
.SYNOPSIS
  Deploy the TimeFence product to the QNX guest, run the target unit tests and the product suite N times, collect
  every log and write a combined summary. Companion of run_spikes_qnx.ps1.

.DESCRIPTION
  Steps (each failure is reported, nothing is retried automatically):
    1. deploy binaries + guest scripts with deploy_qnx.ps1 (SHA-256 verified on both sides);
    2. unit tests on the target (tests/target/unit_remote.sh): real exit status per suite;
    3. product suite (tests/target/product_suite_remote.sh) -Runs times, each run detached on the guest at priority 45
       and polled until it prints SUITE_DONE or -TimeoutSec expires (a timeout is recorded INCOMPLETE, not PASS);
    4. copy every guest log back, build summary.tsv / summary.md from the RESULT lines.
  The guest must be the 1-vCPU VM. A multi-CPU guest is refused: its results would not be comparable (see docs/LIMITS.md).
  Exit: 0 every check PASS or INFO, 1 at least one FAIL/INCOMPLETE, 2 environment problem.
#>
[CmdletBinding()]
param(
    [string]$BuildDir,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [int]$Runs = 3,
    [string[]]$Scenarios = @(),
    [string]$SshConfig = 'C:\tf-qnx\keys\ssh_config',
    [string]$HostAlias = 'tf-qnx',
    [string]$GuestDir = '/tmp/timefence-rc1',
    [int]$TimeoutSec = 900,
    [switch]$SkipDeploy
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $BuildDir) { $BuildDir = Join-Path $repo 'build\qnx\x86_64-product' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
if ($GuestDir -notmatch '^/[A-Za-z0-9_./-]+$') { Write-Error 'bad GuestDir'; exit 2 }
foreach ($s in $Scenarios) { if ($s -notmatch '^[a-z0-9_]+$') { Write-Error "bad scenario name: $s"; exit 2 } }

function Invoke-Guest([string]$cmd, [int]$limit = 120) {
    $out = & ssh -F $SshConfig -o ConnectTimeout=15 $HostAlias $cmd 2>&1
    return ,@($LASTEXITCODE, ($out -join "`n"))
}

$info = Invoke-Guest 'uname -a; pidin info | grep -i "^Processor"'
if ($info[0] -ne 0) { Write-Error "guest not reachable: $($info[1])"; exit 2 }
$cpuLines = @($info[1] -split "`n" | Where-Object { $_ -match '^Processor\d+:' })
$info[1] | Set-Content (Join-Path $OutDir 'guest-info.txt')
if ($cpuLines.Count -ne 1) { Write-Error "guest has $($cpuLines.Count) processors: only the 1-vCPU guest is accepted (docs/LIMITS.md)"; exit 2 }

if (-not $SkipDeploy) {
    $bins = Get-ChildItem -LiteralPath $BuildDir -File | Where-Object { $_.Extension -eq '' } | ForEach-Object { $_.FullName }
    $bins += (Join-Path $repo 'tests\target\product_suite_remote.sh'), (Join-Path $repo 'tests\target\unit_remote.sh'),
        (Join-Path $repo 'tests\target\s9_collect.sh'), (Join-Path $repo 'tests\target\s9_eval.awk') # S9 helpers (run only with -Scenarios s9)
    & (Join-Path $PSScriptRoot 'deploy_qnx.ps1') -Files $bins -SshConfig $SshConfig -HostAlias $HostAlias -DestDir $GuestDir *>&1 |
        Tee-Object (Join-Path $OutDir 'deploy.log')
    if ($LASTEXITCODE -ne 0) { Write-Error 'deployment verification failed'; exit 2 }
}

# 2. unit tests on the target
$u = Invoke-Guest "cd $GuestDir && sh unit_remote.sh $GuestDir" 300
$u[1] | Set-Content (Join-Path $OutDir 'target-unit-tests.log')
$unitOk = ($u[0] -eq 0) -and ($u[1] -match 'UNIT_OVERALL 0')

# 3. suite runs
$scen = $Scenarios -join ' '
$rows = New-Object System.Collections.Generic.List[object]
for ($r = 1; $r -le $Runs; $r++) {
    $tag = "run$r"
    $start = Get-Date
    $null = Invoke-Guest "cd $GuestDir && rm -rf suite_$tag; (on -p 45 sh product_suite_remote.sh $tag $scen > /dev/null 2>&1 &) ; echo started"
    $done = $false
    while (((Get-Date) - $start).TotalSeconds -lt $TimeoutSec) {
        Start-Sleep -Seconds 20
        $p = Invoke-Guest "grep -c SUITE_DONE $GuestDir/suite_$tag/suite.log 2>/dev/null"
        if ($p[0] -eq 0 -and $p[1].Trim() -eq '1') { $done = $true; break }
    }
    $local = Join-Path $OutDir "suite_$tag"
    New-Item -ItemType Directory -Force -Path $local | Out-Null
    & scp -F $SshConfig -r "${HostAlias}:$GuestDir/suite_$tag/*" $local *>&1 | Out-Null
    if (-not $done) { $rows.Add([pscustomobject]@{ run = $tag; id = 'SUITE'; status = 'INCOMPLETE'; threshold = 'finish within timeout'; measured = "timeout ${TimeoutSec}s" }) }
    $resFile = Join-Path $local 'results.txt'
    if (Test-Path $resFile) {
        foreach ($l in Get-Content $resFile) {
            if ($l -match '^RESULT (\S+) (\S+) threshold="(.*)" measured="(.*)"$') {
                $rows.Add([pscustomobject]@{ run = $tag; id = $Matches[1]; status = $Matches[2]; threshold = $Matches[3]; measured = $Matches[4] })
            }
        }
    }
}
$rows | Export-Csv -NoTypeInformation -Delimiter "`t" -Path (Join-Path $OutDir 'summary.tsv')
$md = @('| run | check | status | threshold | measured |', '|---|---|---|---|---|')
foreach ($x in $rows) { $md += "| $($x.run) | $($x.id) | $($x.status) | $($x.threshold) | $($x.measured) |" }
$md | Set-Content (Join-Path $OutDir 'summary.md')
$bad = @($rows | Where-Object { $_.status -in @('FAIL', 'INCOMPLETE') })
$sum = "unit_tests_on_target=$(if ($unitOk) {'PASS'} else {'FAIL'})  checks=$($rows.Count)  FAIL_or_INCOMPLETE=$($bad.Count)"
$sum | Set-Content (Join-Path $OutDir 'overall.txt')
Write-Host $sum
if ($bad.Count -gt 0 -or -not $unitOk) { exit 1 }
exit 0
