#!/usr/bin/env bash
# Copy target binaries to the running QNX guest over ssh/scp.
#
# STATUS: argument handling is tested with stub ssh/scp (tests/scripts/test_deploy_args.sh).
# The transfer itself is NOT EXECUTED against a QNX guest. The mkqnximage reference says scp and
# sftp can be used to reach the VM, but that is documentation, not a result.
#
# Usage: TF_TARGET=root@<ip> scripts/deploy_qemu.sh <file>...
#   TF_TARGET_DIR  destination directory on the guest (default /tmp/timefence).
#                  [A] /tmp being writable on the mkqnximage image is unverified.
#   TF_SSH_PORT    optional port (ssh -p and scp -P are different flags; this script sets both correctly)
#   TF_SSH_IDENT   optional identity file
#   TF_SSH_OO      optional ssh -o settings, whitespace separated Key=Value tokens, e.g.
#                  "StrictHostKeyChecking=accept-new UserKnownHostsFile=/dev/null". The host key of
#                  a throwaway VM changes whenever the image is rebuilt; relaxing the check is the
#                  caller's explicit choice and is never done by default.
# The guest's default accounts (root, qnxuser, user1..user6; password = user name) come from the
# mkqnximage reference. A password prompt is left interactive on purpose.
set -euo pipefail

die() { echo "deploy_qemu: $*" >&2; exit 2; }

[[ -n "${TF_TARGET:-}" ]] || die "set TF_TARGET=user@host (see scripts/run_qemu.sh ip)"
[[ $# -gt 0 ]] || die "usage: TF_TARGET=root@<ip> $0 <file>..."

# Everything below is validated because it ends up in an ssh command line or a remote shell.
# A TF_TARGET such as "-oProxyCommand=..." would otherwise run a command on the HOST.
[[ "$TF_TARGET" =~ ^([A-Za-z_][A-Za-z0-9_-]*@)?[A-Za-z0-9][A-Za-z0-9.-]*$ ]] \
    || die "TF_TARGET must be [user@]host (letters, digits, '.', '-'; no leading '-'): '$TF_TARGET'"
dest="${TF_TARGET_DIR:-/tmp/timefence}"
[[ "$dest" =~ ^/[A-Za-z0-9._/-]+$ && "$dest" != *..* ]] \
    || die "TF_TARGET_DIR must be an absolute path of [A-Za-z0-9._/-] without '..': '$dest'"

common=(-o ConnectTimeout=10)
if [[ -n "${TF_SSH_IDENT:-}" ]]; then
    [[ -f "$TF_SSH_IDENT" ]] || die "TF_SSH_IDENT file not found: $TF_SSH_IDENT"
    common+=(-i "$TF_SSH_IDENT")
fi
if [[ -n "${TF_SSH_OO:-}" ]]; then
    read -r -a oo <<<"$TF_SSH_OO"
    for tok in "${oo[@]}"; do
        [[ "$tok" =~ ^[A-Za-z]+=[A-Za-z0-9._/:@-]+$ ]] || die "bad TF_SSH_OO token: '$tok' (want Key=Value)"
        common+=(-o "$tok")
    done
fi
ssh_opts=("${common[@]}")
scp_opts=("${common[@]}")
if [[ -n "${TF_SSH_PORT:-}" ]]; then
    [[ "$TF_SSH_PORT" =~ ^[0-9]{1,5}$ && "$TF_SSH_PORT" -ge 1 && "$TF_SSH_PORT" -le 65535 ]] \
        || die "TF_SSH_PORT must be 1-65535"
    ssh_opts+=(-p "$TF_SSH_PORT")
    scp_opts+=(-P "$TF_SSH_PORT")
fi

files=()
names=()
for f in "$@"; do
    [[ -f "$f" && -r "$f" ]] || die "not a readable regular file: $f"
    base="$(basename -- "$f")"
    [[ "$base" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] || die "unsupported file name: '$base'"
    # absolute path: scp would read "a:b" as host a, and a leading '-' as an option
    files+=("$(cd -- "$(dirname -- "$f")" && pwd)/$base")
    names+=("$base")
done

ssh "${ssh_opts[@]}" -- "$TF_TARGET" "mkdir -p '$dest'"
scp "${scp_opts[@]}" -- "${files[@]}" "$TF_TARGET:$dest/"
# scp preserves no mode bits we can rely on; make the binaries runnable explicitly.
chmod_list=""
for n in "${names[@]}"; do chmod_list+=" '$dest/$n'"; done
ssh "${ssh_opts[@]}" -- "$TF_TARGET" "chmod 755$chmod_list"
echo "deployed $# file(s) to $TF_TARGET:$dest"
