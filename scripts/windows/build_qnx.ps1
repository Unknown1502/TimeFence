<#
.SYNOPSIS
  Build the TimeFence QNX 8.0 x86_64 spike binaries on a Windows host (PowerShell counterpart of scripts/build_qnx.sh).

.DESCRIPTION
  Uses the SDP installed by QNX Software Center (qnxsdp-env.bat + qcc). The repository path may contain
  spaces (cc1 fails on them), so the sources are copied to a space-free staging directory and compiled there;
  the repository sources are never modified. Warnings are kept and counted, never hidden.

  Output (default <repo>\build\qnx\x86_64): spike_* binaries, <name>.compile.log, build.log (with source and
  binary SHA-256 and an ELF check: 64-bit, machine x86-64, QNX interpreter ldqnx-64.so.2).
  Exit: 0 all built and ELF-checked, 1 a compile or ELF check failed, 2 environment problem.

.PARAMETER SdpRoot   SDP install root (default %USERPROFILE%\qnx800).
.PARAMETER OutDir    Where binaries and logs are written.
.PARAMETER StageDir  Space-free staging directory (default C:\tf-qnx\build\src).
.PARAMETER Werror    Treat warnings as errors (same meaning as TF_WERROR=1 in the bash script).
#>
[CmdletBinding()]
param(
    [string]$SdpRoot = (Join-Path $env:USERPROFILE 'qnx800'),
    [string]$OutDir,
    [string]$StageDir = 'C:\tf-qnx\build\src',
    [switch]$Werror
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $OutDir) { $OutDir = Join-Path $repo 'build\qnx\x86_64' }
$envBat = Join-Path $SdpRoot 'qnxsdp-env.bat'
if (-not (Test-Path -LiteralPath $envBat)) { Write-Error "build_qnx: $envBat not found (SdpRoot=$SdpRoot)"; exit 2 }
if ($StageDir -match '\s') { Write-Error "build_qnx: StageDir must not contain spaces: $StageDir"; exit 2 }
$srcDir = Join-Path $repo 'tests\spike'
$sources = @(Get-ChildItem -LiteralPath $srcDir -Filter 'spike_*.c' -File)
if ($sources.Count -eq 0) { Write-Error "build_qnx: no spike sources in $srcDir"; exit 2 }

$variant = 'gcc_ntox86_64'
$stageSrc = Join-Path $StageDir 'src'
$stageOut = Join-Path $StageDir 'out'
foreach ($d in @($stageSrc, $stageOut)) {
    if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}
Copy-Item -Path (Join-Path $srcDir 'spike_*') -Destination $stageSrc -Force
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$flags = "-V$variant -std=gnu11 -Wall -Wextra -O2 -g"
if ($Werror) { $flags += ' -Werror' }

$qccV = Join-Path $stageOut 'qcc-V.txt'
$lines = @('@echo off', "call `"$envBat`" >nul", "qcc -V > `"$qccV`" 2>&1")
foreach ($s in $sources) {
    $n = $s.BaseName
    $lines += "qcc $flags -o `"$stageOut\$n`" `"$stageSrc\$($s.Name)`" > `"$stageOut\$n.compile.log`" 2>&1"
    $lines += "echo RC_$n=%ERRORLEVEL%"
}
$bat = Join-Path $StageDir 'build.bat'
Set-Content -LiteralPath $bat -Value $lines -Encoding ascii
$rcOut = & cmd.exe /c "`"$bat`"" 2>&1

$log = New-Object System.Collections.Generic.List[string]
$log.Add("build_qnx.ps1 at $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))")
$log.Add("SdpRoot=$SdpRoot")
$log.Add("flags: $flags")
$log.Add((Get-Content -LiteralPath (Join-Path $stageOut 'qcc-V.txt') -Raw))
$fail = 0
foreach ($s in $sources) {
    $n = $s.BaseName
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
        if (Test-Path -LiteralPath $bin) { Remove-Item -LiteralPath $bin -Force }  # no stale binary that looks fresh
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
    $srcHash = (Get-FileHash -LiteralPath $s.FullName -Algorithm SHA256).Hash
    $binHash = if (Test-Path -LiteralPath (Join-Path $OutDir $n)) { (Get-FileHash -LiteralPath (Join-Path $OutDir $n) -Algorithm SHA256).Hash } else { 'none' }
    $log.Add("--- $n rc=$rc")
    $log.Add($text)
    $line = "$status $n  rc=$rc warnings=$warns errors=$errs  $elf  src_sha256=$srcHash bin_sha256=$binHash"
    $log.Add($line)
    Write-Host $line
}
$headers = Get-ChildItem -LiteralPath $srcDir -Filter 'spike_*.h' -File | ForEach-Object { "$($_.Name) $((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash)" }
$log.Add('headers: ' + ($headers -join '; '))
Set-Content -LiteralPath (Join-Path $OutDir 'build.log') -Value $log -Encoding utf8
exit $fail
