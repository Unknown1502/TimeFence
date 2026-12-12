#!/usr/bin/env bash
# Start / inspect / stop the QNX 8.0 x86_64 QEMU target with mkqnximage.
#
# STATUS: NOT EXECUTED. No QNX SDP on the development machine (docs/ENVIRONMENT_AUDIT.md).
# Do not read this script's existence as evidence that a guest boots.
#
# Facts used, from the QNX 8.0 mkqnximage reference (verified from documentation, not by execution):
#   - --type is mandatory; --arch=x86_64 is the default; options are preserved in local/options.
#   - --run starts the image in the current directory and rebuilds first if the options differ
#     from the ones the image was built with; otherwise it just runs it.
#   - --run=-h runs headless in the background; console output goes to output/qemu.out.
#   - --getip waits for the image to be up and returns its IP; scp/sftp/ssh can reach the guest.
#   - users root, qnxuser, user1..user6 exist; each password equals the user name.
#   - QEMU images are supported on Ubuntu hosts only.
# Not verified: whether KVM is used, the guest CPU count/RAM defaults, the network mode, boot time.
# Extra mkqnximage options (CPU count, RAM, ...) are NOT hardcoded here. Look them up with
# `mkqnximage --help=brief` on your SDP and pass them via TF_MKQNX_OPTS, e.g. TF_MKQNX_OPTS="--cpu=2".
#
# Usage: scripts/run_qemu.sh start|ip|stop|options|log
#   TF_IMAGE_DIR       image directory (default ~/timefence-qemu). One image per directory.
#                      Refused if it holds files but is not an mkqnximage directory.
#   TF_SSH_IDENT       optional ssh identity file for passwordless root login (passed as --ssh-ident)
#   TF_MKQNX_OPTS      optional extra mkqnximage options, whitespace separated (see above)
#   TF_GETIP_TIMEOUT   seconds to wait for the guest IP (default 180)
set -euo pipefail

die() { echo "run_qemu: $*" >&2; exit "${2:-2}"; }

command -v mkqnximage >/dev/null 2>&1 || die "mkqnximage not on PATH. Run: source <sdp>/qnxsdp-env.sh"
cmd="${1:-start}"
[[ $# -le 1 ]] || die "usage: $0 start|ip|stop|options|log"

dir="${TF_IMAGE_DIR:-$HOME/timefence-qemu}"
[[ -n "$dir" ]] || die "TF_IMAGE_DIR is empty"
mkdir -p -- "$dir"
cd -- "$dir"
# Never write into a directory that already holds somebody else's files.
if [[ ! -f local/options ]] && [[ -n "$(ls -A .)" ]]; then
    die "$dir is not empty and has no local/options: refusing to use it as an image directory"
fi

getip() {
    local t="${TF_GETIP_TIMEOUT:-180}" ip rc
    [[ "$t" =~ ^[0-9]{1,5}$ ]] || die "TF_GETIP_TIMEOUT must be a number of seconds"
    set +e
    ip="$(timeout "$t" mkqnximage --getip)"
    rc=$?
    set -e
    if [[ $rc -ne 0 || -z "$ip" ]]; then
        echo "run_qemu: no guest IP after ${t}s (rc=$rc). The guest probably did not boot." >&2
        echo "          Look at $dir/output/qemu.out for the console output." >&2
        return 1
    fi
    echo "$ip"
}

case "$cmd" in
start)
    args=(--type=qemu --arch=x86_64)
    if [[ -n "${TF_SSH_IDENT:-}" ]]; then
        [[ -f "$TF_SSH_IDENT" ]] || die "TF_SSH_IDENT file not found: $TF_SSH_IDENT"
        args+=("--ssh-ident=$TF_SSH_IDENT")
    fi
    if [[ -n "${TF_MKQNX_OPTS:-}" ]]; then
        read -r -a extra <<<"$TF_MKQNX_OPTS"
        args+=("${extra[@]}")
    fi
    mkqnximage "${args[@]}" --run=-h
    ip="$(getip)" || exit 1
    echo "target ip: $ip"
    echo "NOTE: an IP address proves the guest answered mkqnximage, not that TimeFence runs on it."
    ;;
ip) getip ;;
stop) mkqnximage --stop ;;
options) mkqnximage --options ;;
log)
    [[ -f output/qemu.out ]] || die "no output/qemu.out (only written for headless runs)" 1
    tail -n 50 output/qemu.out
    ;;
*) die "usage: $0 start|ip|stop|options|log" ;;
esac
