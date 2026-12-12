<#
.SYNOPSIS
  Check, from Windows, that the QNX guest is up and that the deployed binaries are the ones that were built.

.DESCRIPTION
  Read-only. Connects with the ssh_config used by deploy_qnx.ps1 and reports: QNX uname, online CPU count (pidin),
  guest IP (vtnet0), and for every file in -BuildDir named spike_* the local SHA-256 versus the SHA-256 computed
  inside QNX (openssl dgst) plus the executable bit. Exit: 0 all match, 1 mismatch/missing/unreachable, 2 usage.
#>
[CmdletBinding()]
param(
    [string]$BuildDir,
    [string]$HostAlias = 'tf-qnx',
    [string]$SshConfig = 'C:\tf-qnx\keys\ssh_config',
    [string]$DestDir = '/tmp/timefence'
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $BuildDir) { $BuildDir = Join-Path $repo 'build\qnx\x86_64' }
if ($DestDir -notmatch '^/[A-Za-z0-9._/-]+$' -or $DestDir -match '\.\.') { [Console]::Error.WriteLine('verify_qnx: bad DestDir'); exit 2 }
if (-not (Test-Path -LiteralPath $SshConfig)) { [Console]::Error.WriteLine("verify_qnx: no ssh config $SshConfig"); exit 2 }

$info = & ssh.exe -F $SshConfig $HostAlias 'uname -a; pidin info | head -4; ifconfig vtnet0 | grep "inet "' 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { Write-Host $info; [Console]::Error.WriteLine('verify_qnx: guest not reachable'); exit 1 }
Write-Host $info.TrimEnd()

$bad = 0
$files = @(Get-ChildItem -LiteralPath $BuildDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^spike_[a-z]+$' })
if ($files.Count -eq 0) { [Console]::Error.WriteLine("verify_qnx: no spike_* binaries in $BuildDir"); exit 1 }
foreach ($f in $files) {
    $local = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower()
    $out = & ssh.exe -F $SshConfig $HostAlias "openssl dgst -sha256 '$DestDir/$($f.Name)' 2>&1; test -x '$DestDir/$($f.Name)' && echo EXEC_OK" 2>&1 | Out-String
    $remote = if ($out -match '=\s*([0-9a-fA-F]{64})') { $Matches[1].ToLower() } else { '' }
    $ok = ($remote -eq $local) -and ($out -match 'EXEC_OK')
    if (-not $ok) { $bad++ }
    '{0}  {1}  local={2} guest={3}' -f ($(if ($ok) { 'MATCH   ' } else { 'MISMATCH' })), $f.Name, $local, $remote
}
exit ([int]($bad -gt 0))
