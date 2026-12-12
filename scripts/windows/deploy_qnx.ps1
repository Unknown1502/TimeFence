<#
.SYNOPSIS
  Copy TimeFence QNX binaries from Windows to the running QNX guest and verify them there.

.DESCRIPTION
  PowerShell counterpart of scripts/deploy_qemu.sh. Uses the Windows OpenSSH client with an ssh_config file
  that names the guest (default C:\tf-qnx\keys\ssh_config, host alias tf-qnx; key-based, no password is ever
  read, stored or logged). Success is NOT "scp returned 0": every file's SHA-256 is computed on Windows and
  again on the guest (openssl dgst -sha256 inside QNX) and the two must match, and the file must be executable.

  The config file pins the cipher/MAC (aes128-ctr, hmac-sha2-256) because the guest's sshd offers CTR
  ciphers only and the default MAC negotiation produced "Corrupted MAC on input" in this setup.

  Exit: 0 all files transferred and verified, 1 a verification failed, 2 usage/environment problem.

.PARAMETER Files     Local files to deploy (regular files; names [A-Za-z0-9_][A-Za-z0-9._-]*).
.PARAMETER HostAlias Host entry in the ssh config (default tf-qnx).
.PARAMETER SshConfig ssh_config path.
.PARAMETER DestDir   Absolute guest directory (default /tmp/timefence; /tmp is /data/var/tmp on mkqnximage images).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)][string[]]$Files,
    [string]$HostAlias = 'tf-qnx',
    [string]$SshConfig = 'C:\tf-qnx\keys\ssh_config',
    [string]$DestDir = '/tmp/timefence'
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

function Fail([int]$code, [string]$msg) { [Console]::Error.WriteLine("deploy_qnx: $msg"); exit $code }

if ($HostAlias -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { Fail 2 "bad HostAlias '$HostAlias'" }
if ($DestDir -notmatch '^/[A-Za-z0-9._/-]+$' -or $DestDir -match '\.\.') { Fail 2 "DestDir must be an absolute path of [A-Za-z0-9._/-] without '..': '$DestDir'" }
if (-not (Test-Path -LiteralPath $SshConfig)) { Fail 2 "ssh config not found: $SshConfig" }
foreach ($t in 'ssh.exe', 'scp.exe') { if (-not (Get-Command $t -ErrorAction SilentlyContinue)) { Fail 2 "$t not found (Windows OpenSSH client)" } }

$items = @()
foreach ($f in $Files) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Fail 2 "not a readable regular file: $f" }
    $full = (Resolve-Path -LiteralPath $f).Path
    $name = Split-Path -Leaf $full
    if ($name -notmatch '^[A-Za-z0-9_][A-Za-z0-9._-]*$') { Fail 2 "unsupported file name: '$name'" }
    $items += [pscustomobject]@{ Full = $full; Name = $name; Sha = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLower() }
}

$sshArgs = @('-F', $SshConfig, $HostAlias)
$null = & ssh.exe @sshArgs "mkdir -p '$DestDir'" 2>&1
if ($LASTEXITCODE -ne 0) { Fail 1 "cannot create $DestDir on the guest (ssh exit $LASTEXITCODE)" }

# scp quirk: a Windows path "C:\..." would be read as host "C"; run scp from the file's directory with a bare name.
foreach ($i in $items) {
    Push-Location (Split-Path -Parent $i.Full)
    try { $o = & scp.exe -F $SshConfig $i.Name "${HostAlias}:$DestDir/" 2>&1; $rc = $LASTEXITCODE } finally { Pop-Location }
    if ($rc -ne 0) { Fail 1 "scp failed for $($i.Name) (exit $rc): $o" }
}

$chmodList = ($items | ForEach-Object { "'$DestDir/$($_.Name)'" }) -join ' '
$null = & ssh.exe @sshArgs "chmod 755 $chmodList" 2>&1
if ($LASTEXITCODE -ne 0) { Fail 1 "chmod failed (exit $LASTEXITCODE)" }

$bad = 0
foreach ($i in $items) {
    $out = & ssh.exe @sshArgs "openssl dgst -sha256 '$DestDir/$($i.Name)'; test -x '$DestDir/$($i.Name)' && echo EXEC_OK" 2>&1 | Out-String
    $remote = if ($out -match '=\s*([0-9a-fA-F]{64})') { $Matches[1].ToLower() } else { '' }
    $exec = $out -match 'EXEC_OK'
    $ok = ($remote -eq $i.Sha) -and $exec
    if (-not $ok) { $bad++ }
    '{0}  {1}  local={2} guest={3} exec={4}' -f ($(if ($ok) { 'VERIFIED' } else { 'MISMATCH' })), $i.Name, $i.Sha, $remote, $exec
}
if ($bad -gt 0) { Fail 1 "$bad file(s) failed verification" }
"deployed and verified $($items.Count) file(s) to ${HostAlias}:$DestDir"
exit 0
