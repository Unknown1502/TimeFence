<#
.SYNOPSIS
  Build the TimeFence product (timefenced, tf, workloads) and the portable unit tests for the QNX 8.0 x86_64 target
  on a Windows host. Companion of build_qnx.ps1 (which builds the gate spikes).

.DESCRIPTION
  Copies include/, src/, workloads/, tests/host and tests/spike/spike_criteria.h to a space-free staging directory
  (cc1 fails on paths with spaces) and compiles with the SDP's qcc. The repository is never modified.
  Warnings are kept and counted. Per binary the log records the source SHA-256 list and the binary SHA-256, plus an
  ELF check (64-bit, x86-64, QNX interpreter ldqnx-64.so.2).

  The portable unit tests (test_budget, test_acct, test_config, test_parser_audit, test_governor, test_spike_criteria)
  are built as target_test_<name> so they can ALSO run on the guest. They are the same sources the Linux host runs;
  on QNX they are built without sanitizers (not available) and prove the same logic on the target's libc/compiler.

  Exit: 0 all built and ELF-checked, 1 a compile or ELF check failed, 2 environment problem.
#>
[CmdletBinding()]
param(
    [string]$SdpRoot = (Join-Path $env:USERPROFILE 'qnx800'),
    [string]$OutDir,
    [string]$StageDir = 'C:\tf-qnx\build\product',
    [switch]$Werror
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $OutDir) { $OutDir = Join-Path $repo 'build\qnx\x86_64-product' }
$envBat = Join-Path $SdpRoot 'qnxsdp-env.bat'
if (-not (Test-Path -LiteralPath $envBat)) { Write-Error "build_product_qnx: $envBat not found"; exit 2 }
if ($StageDir -match '\s') { Write-Error "build_product_qnx: StageDir must not contain spaces: $StageDir"; exit 2 }

$core = @('src/core/acct.c', 'src/core/budget.c', 'src/core/config.c', 'src/core/governor.c', 'src/common/utils.c')
$targets = [ordered]@{
    'timefenced'                   = @('src/qnx/timefenced.c', 'src/qnx/platform_qnx.c') + $core
    'tf'                           = @('src/qnx/tf.c')
    'tf_hog'                       = @('workloads/tf_hog.c')
    'tf_periodic'                  = @('workloads/tf_periodic.c')
    'tf_ipc'                       = @('workloads/tf_ipc.c')
    'target_test_budget'           = @('tests/host/test_budget.c') + $core
    'target_test_acct'             = @('tests/host/test_acct.c') + $core
    'target_test_config'           = @('tests/host/test_config.c') + $core
    'target_test_parser_audit'     = @('tests/host/test_parser_audit.c') + $core
    'target_test_governor'         = @('tests/host/test_governor.c') + $core
    'target_test_spike_criteria'   = @('tests/host/test_spike_criteria.c') + $core
    'target_test_properties'       = @('tests/host/test_properties.c') + $core
}

$variant = 'gcc_ntox86_64'
$stageRoot = Join-Path $StageDir 'tree'
$stageOut = Join-Path $StageDir 'out'
foreach ($d in @($stageRoot, $stageOut)) {
    if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}
foreach ($rel in @('include', 'src', 'workloads', 'tests\host')) {
    Copy-Item -LiteralPath (Join-Path $repo $rel) -Destination (Join-Path $stageRoot $rel) -Recurse -Force
}
New-Item -ItemType Directory -Force -Path (Join-Path $stageRoot 'tests\spike') | Out-Null
Copy-Item -LiteralPath (Join-Path $repo 'tests\spike\spike_criteria.h') -Destination (Join-Path $stageRoot 'tests\spike') -Force
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$flags = "-V$variant -std=gnu11 -Wall -Wextra -O2 -g -I`"$stageRoot\include`" -I`"$stageRoot\src\qnx`" -I`"$stageRoot\tests\host`" -I`"$stageRoot\tests\spike`""
if ($Werror) { $flags += ' -Werror' }

$qccV = Join-Path $stageOut 'qcc-V.txt'
$lines = @('@echo off', "call `"$envBat`" >nul", "qcc -V > `"$qccV`" 2>&1")
foreach ($n in $targets.Keys) {
    $srcs = ($targets[$n] | ForEach-Object { "`"$stageRoot\$($_ -replace '/', '\')`"" }) -join ' '
    $lines += "qcc $flags -o `"$stageOut\$n`" $srcs > `"$stageOut\$n.compile.log`" 2>&1"
    $lines += "echo RC_$n=%ERRORLEVEL%"
}
$bat = Join-Path $StageDir 'build.bat'
Set-Content -LiteralPath $bat -Value $lines -Encoding ascii
$rcOut = & cmd.exe /c "`"$bat`"" 2>&1

$log = New-Object System.Collections.Generic.List[string]
$log.Add("build_product_qnx.ps1 at $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))")
$log.Add("SdpRoot=$SdpRoot")
$log.Add("flags: $flags")
$log.Add((Get-Content -LiteralPath $qccV -Raw))
$fail = 0
foreach ($n in $targets.Keys) {
    $rcLine = @($rcOut | Where-Object { $_ -match "^RC_$n=" })
    $rc = if ($rcLine.Count -eq 1) { [int](($rcLine[0] -split '=')[1].Trim()) } else { -1 }
    $one = Join-Path $stageOut "$n.compile.log"
    $text = if (Test-Path -LiteralPath $one) { Get-Content -LiteralPath $one -Raw } else { '' }
    if ($null -eq $text) { $text = '' }
    $warns = ([regex]::Matches($text, 'warning:')).Count
    $errs = ([regex]::Matches($text, 'error:')).Count
    $bin = Join-Path $stageOut $n
    $status = 'OK  '
    $elf = ''
    if ($rc -ne 0 -or -not (Test-Path -LiteralPath $bin)) {
        $status = 'FAIL'; $fail = 1
        if (Test-Path -LiteralPath $bin) { Remove-Item -LiteralPath $bin -Force }
    } else {
        $b = [IO.File]::ReadAllBytes($bin)
        $isElf = ($b.Length -gt 64 -and $b[0] -eq 0x7F -and $b[1] -eq 0x45 -and $b[2] -eq 0x4C -and $b[3] -eq 0x46)
        $is64 = $isElf -and $b[4] -eq 2
        $machine = if ($isElf) { [BitConverter]::ToUInt16($b, 18) } else { 0 }
        $interp = [Text.Encoding]::ASCII.GetString($b) -match 'ldqnx-64\.so\.2'
        $elf = "elf64=$is64 machine=0x{0:X} qnx_interp=$interp" -f $machine
        if (-not ($is64 -and $machine -eq 0x3E -and $interp)) { $status = 'FAIL'; $fail = 1; $elf += ' (ELF CHECK FAILED)' }
        else { Copy-Item -LiteralPath $bin -Destination (Join-Path $OutDir $n) -Force }
    }
    Copy-Item -LiteralPath $one -Destination (Join-Path $OutDir "$n.compile.log") -Force -ErrorAction SilentlyContinue
    $srcHashes = ($targets[$n] | ForEach-Object { "$_=" + (Get-FileHash -LiteralPath (Join-Path $repo ($_ -replace '/', '\')) -Algorithm SHA256).Hash.Substring(0, 12) }) -join ','
    $binHash = if (Test-Path -LiteralPath (Join-Path $OutDir $n)) { (Get-FileHash -LiteralPath (Join-Path $OutDir $n) -Algorithm SHA256).Hash } else { 'none' }
    $log.Add("--- $n rc=$rc")
    $log.Add($text)
    $line = "$status $n  rc=$rc warnings=$warns errors=$errs  $elf  bin_sha256=$binHash"
    $log.Add($line)
    $log.Add("    sources(sha256[0..12]): $srcHashes")
    Write-Host $line
}
Set-Content -LiteralPath (Join-Path $OutDir 'build.log') -Value $log -Encoding utf8
exit $fail
