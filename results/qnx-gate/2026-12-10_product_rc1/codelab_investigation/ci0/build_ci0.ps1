<#
.SYNOPSIS  Compile-only build (QNX SDP qcc, x86_64) of the CI-0 instrumentation query probe, instr_query.c.
           Same variant and warnings as the earlier diagnostics (-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g), built WITHOUT -DIQ_HOST_STUB,
           so it compiles against the real SDK headers (sys/neutrino.h, sys/trace.h).
           Stages the sources in a timestamped path without spaces (qcc's cc1 fails on paths with spaces), copies nothing to any guest, runs nothing:
           it only produces an ELF file and a build log under -OutDir.  Refuses an existing OutDir or StageDir (evidence is never overwritten).
           Does not start the QSC shell, does not change the SDP, the licence or any system setting: it only calls qcc from the installed SDP.
#>
param(
    [string]$SdpRoot = (Join-Path $env:USERPROFILE 'qnx800'),
    [string]$StageRoot = 'C:\tf-qnx\build',
    [Parameter(Mandatory = $true)][string]$OutDir
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$envBat = Join-Path $SdpRoot 'qnxsdp-env.bat'
if (-not (Test-Path -LiteralPath $envBat)) { Write-Error "qnxsdp-env.bat not found: $envBat"; exit 2 }
$StageDir = Join-Path $StageRoot ('ci0_' + (Get-Date).ToUniversalTime().ToString('yyyyMMddHHmmss'))
if ($StageDir -match '\s') { Write-Error "StageDir must not contain spaces: $StageDir"; exit 2 }
if (Test-Path -LiteralPath $OutDir) { Write-Error "OutDir already exists (never overwrite evidence): $OutDir"; exit 2 }
if (Test-Path -LiteralPath $StageDir) { Write-Error "StageDir already exists: $StageDir"; exit 2 }
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null
Copy-Item -LiteralPath (Join-Path $here 'instr_query.c'), (Join-Path $here 'iq_core.h') -Destination $StageDir
$flags = '-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g'
$bat = Join-Path $StageDir 'build.bat'
$lines = @('@echo off', "cd /d `"$StageDir`"", "call `"$envBat`" >nul", "qcc -V > `"$StageDir\qcc-V.txt`" 2>&1",
    "qcc $flags -o `"$StageDir\instr_query`" `"$StageDir\instr_query.c`" > `"$StageDir\compile_iq.log`" 2>&1",
    'echo RC_IQ=%ERRORLEVEL%')
Set-Content -LiteralPath $bat -Value $lines -Encoding ascii
$rcOut = & cmd.exe /c "`"$bat`"" 2>&1
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$log = @("build_ci0.ps1 at $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))", "stage: $StageDir", "flags: $flags",
    (Get-Content -LiteralPath "$StageDir\qcc-V.txt" -Raw), '--- compile_iq.log', (Get-Content -LiteralPath "$StageDir\compile_iq.log" -Raw), "--- $rcOut")
Set-Content -LiteralPath (Join-Path $OutDir 'build_console.txt') -Value $log -Encoding utf8
$p = Join-Path $StageDir 'instr_query'
if (-not (Test-Path -LiteralPath $p)) { Write-Output 'BUILD FAILED: instr_query'; Write-Output (Get-Content -LiteralPath "$StageDir\compile_iq.log" -Raw); exit 1 }
Copy-Item -LiteralPath $p -Destination (Join-Path $OutDir 'instr_query')
$b = [IO.File]::ReadAllBytes((Join-Path $OutDir 'instr_query'))
$isElf = ($b.Length -gt 64 -and $b[0] -eq 0x7F -and $b[1] -eq 0x45 -and $b[2] -eq 0x4C -and $b[3] -eq 0x46)
$sha = (Get-FileHash -LiteralPath (Join-Path $OutDir 'instr_query') -Algorithm SHA256).Hash.ToLower()
"BUILD OK  instr_query size=$($b.Length) elf=$isElf sha256=$sha  (NOT RUN, NOT COPIED ANYWHERE)"
