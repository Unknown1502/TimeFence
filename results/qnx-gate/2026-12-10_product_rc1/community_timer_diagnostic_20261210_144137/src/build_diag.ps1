<#
.SYNOPSIS  Compile src/timer_diag.c with the QNX SDP qcc (same variant and warning flags as scripts/windows/build_product_qnx.ps1, plus -Werror).
           Stages the source in a path without spaces (qcc's cc1 fails on paths with spaces). Does not touch the repository or any guest.
#>
param(
    [string]$SdpRoot = (Join-Path $env:USERPROFILE 'qnx800'),
    [string]$StageDir = 'C:\tf-qnx\build\diag',
    [Parameter(Mandatory = $true)][string]$EvidenceDir
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$envBat = Join-Path $SdpRoot 'qnxsdp-env.bat'
if (-not (Test-Path -LiteralPath $envBat)) { Write-Error "qnxsdp-env.bat not found: $envBat"; exit 2 }
if ($StageDir -match '\s') { Write-Error "StageDir must not contain spaces"; exit 2 }
if (Test-Path -LiteralPath $StageDir) { Remove-Item -LiteralPath $StageDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null
Copy-Item -LiteralPath (Join-Path $EvidenceDir 'src\timer_diag.c') -Destination $StageDir
$bat = Join-Path $StageDir 'build.bat'
$lines = @('@echo off', "call `"$envBat`" >nul", "qcc -V > `"$StageDir\qcc-V.txt`" 2>&1",
    "qcc -Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g -o `"$StageDir\timer_diag`" `"$StageDir\timer_diag.c`" > `"$StageDir\compile.log`" 2>&1",
    'echo RC=%ERRORLEVEL%')
Set-Content -LiteralPath $bat -Value $lines -Encoding ascii
$rcOut = & cmd.exe /c "`"$bat`"" 2>&1
$out = Join-Path $EvidenceDir 'build'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$log = @("build_diag.ps1 at $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))", "flags: -Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g", (Get-Content -LiteralPath "$StageDir\qcc-V.txt" -Raw), "--- compile.log", (Get-Content -LiteralPath "$StageDir\compile.log" -Raw), "--- $rcOut")
Set-Content -LiteralPath (Join-Path $out 'build_console.txt') -Value $log -Encoding utf8
if (-not (Test-Path -LiteralPath "$StageDir\timer_diag")) { Write-Output "BUILD FAILED"; Get-Content -LiteralPath "$StageDir\compile.log"; exit 1 }
Copy-Item -LiteralPath "$StageDir\timer_diag" -Destination (Join-Path $out 'timer_diag') -Force
$b = [IO.File]::ReadAllBytes((Join-Path $out 'timer_diag'))
$isElf = ($b.Length -gt 64 -and $b[0] -eq 0x7F -and $b[1] -eq 0x45 -and $b[2] -eq 0x4C -and $b[3] -eq 0x46)
$sha = (Get-FileHash -LiteralPath (Join-Path $out 'timer_diag') -Algorithm SHA256).Hash.ToLower()
$ct = Get-Content -LiteralPath "$StageDir\compile.log" -Raw; if ($null -eq $ct) { $ct = '' }
$warns = ([regex]::Matches($ct, 'warning:')).Count
"BUILD OK  size=$($b.Length) elf=$isElf warnings=$warns sha256=$sha"
