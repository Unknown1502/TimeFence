<#
.SYNOPSIS  Compile-only build (QNX SDP qcc, x86_64) of the two target programs prepared in the blocker-resolution mission:
             c4_schedset_matrix\c4_matrix.c   and   timer_probe2\timer_probe2.c
           Same variant and warnings as the earlier diagnostics (-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g).
           Stages the sources in a path without spaces (qcc's cc1 fails on paths with spaces). Copies nothing to any guest and
           runs nothing: it only produces ELF files and a build log under -OutDir.
#>
param(
    [string]$SdpRoot = (Join-Path $env:USERPROFILE 'qnx800'),
    [string]$StageDir = 'C:\tf-qnx\build\blocker_prepared',
    [Parameter(Mandatory = $true)][string]$OutDir
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$envBat = Join-Path $SdpRoot 'qnxsdp-env.bat'
if (-not (Test-Path -LiteralPath $envBat)) { Write-Error "qnxsdp-env.bat not found: $envBat"; exit 2 }
if ($StageDir -match '\s') { Write-Error "StageDir must not contain spaces"; exit 2 }
if (Test-Path -LiteralPath $OutDir) { Write-Error "OutDir already exists (never overwrite evidence): $OutDir"; exit 2 }
if (Test-Path -LiteralPath $StageDir) { Remove-Item -LiteralPath $StageDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null
Copy-Item -LiteralPath (Join-Path $here 'c4_schedset_matrix\c4_matrix.c'), (Join-Path $here 'c4_schedset_matrix\c4_expect.h'),
    (Join-Path $here 'timer_probe2\timer_probe2.c'), (Join-Path $here 'timer_probe2\p2_core.h'),
    (Join-Path $here 's11_sporadic\s11_apply.c'), (Join-Path $here 's11_sporadic\s11_params.h') -Destination $StageDir
$flags = '-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g'
$bat = Join-Path $StageDir 'build.bat'
$lines = @('@echo off', "cd /d `"$StageDir`"", "call `"$envBat`" >nul", "qcc -V > `"$StageDir\qcc-V.txt`" 2>&1",
    "qcc $flags -o `"$StageDir\c4_matrix`" `"$StageDir\c4_matrix.c`" > `"$StageDir\compile_c4.log`" 2>&1",
    'echo RC_C4=%ERRORLEVEL%',
    "qcc $flags -o `"$StageDir\timer_probe2`" `"$StageDir\timer_probe2.c`" > `"$StageDir\compile_p2.log`" 2>&1",
    'echo RC_P2=%ERRORLEVEL%',
    "qcc $flags -o `"$StageDir\s11_apply`" `"$StageDir\s11_apply.c`" > `"$StageDir\compile_s11.log`" 2>&1",
    'echo RC_S11=%ERRORLEVEL%')
Set-Content -LiteralPath $bat -Value $lines -Encoding ascii
$rcOut = & cmd.exe /c "`"$bat`"" 2>&1
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$log = @("build_prepared.ps1 at $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))", "flags: $flags",
    (Get-Content -LiteralPath "$StageDir\qcc-V.txt" -Raw), '--- compile_c4.log', (Get-Content -LiteralPath "$StageDir\compile_c4.log" -Raw),
    '--- compile_p2.log', (Get-Content -LiteralPath "$StageDir\compile_p2.log" -Raw),
    '--- compile_s11.log', (Get-Content -LiteralPath "$StageDir\compile_s11.log" -Raw), "--- $rcOut")
Set-Content -LiteralPath (Join-Path $OutDir 'build_console.txt') -Value $log -Encoding utf8
$ok = $true
foreach ($n in 'c4_matrix', 'timer_probe2', 's11_apply') {
    $p = Join-Path $StageDir $n
    if (-not (Test-Path -LiteralPath $p)) { Write-Output "BUILD FAILED: $n"; $ok = $false; continue }
    Copy-Item -LiteralPath $p -Destination (Join-Path $OutDir $n)
    $b = [IO.File]::ReadAllBytes((Join-Path $OutDir $n))
    $isElf = ($b.Length -gt 64 -and $b[0] -eq 0x7F -and $b[1] -eq 0x45 -and $b[2] -eq 0x4C -and $b[3] -eq 0x46)
    $sha = (Get-FileHash -LiteralPath (Join-Path $OutDir $n) -Algorithm SHA256).Hash.ToLower()
    "BUILD OK  $n size=$($b.Length) elf=$isElf sha256=$sha"
}
if (-not $ok) { foreach ($l in 'c4', 'p2', 's11') { Write-Output (Get-Content -LiteralPath "$StageDir\compile_$l.log" -Raw) }; exit 1 }
