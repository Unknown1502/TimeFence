#!/bin/bash
# PREPARED, NOT EXECUTED.  AR-1 MINIMAL deployment: copies exactly TWO files to /tmp/tf-blocker on the guest (Git Bash):
#   timer_probe2    (from --build-dir; sha256 must equal the canonical build_trial_6 value)
#   probe_remote.sh (the corrected wrapper; sha256 must equal the value recorded in AR1_MINIMAL_PACKET.md)
# It does NOT copy c4_matrix or s11_apply, creates no out/ directory, starts nothing, runs nothing from the guest directory.
#
# usage: deploy_ar1_min.sh [--dry-run | --execute] --build-dir DIR [--evidence-dir NEWDIR]
#   default / --dry-run : checks the host files, prints the plan and the exact commands; calls neither ssh nor scp; exit 0
#   --execute           : needs the environment variable AR1_APPROVED=AR-1 (set only after the user approved AR-1-min) and
#                         --evidence-dir (must NOT exist; receives deploy.txt and SHA256SUMS)
# Exit codes: 0 ok; 1 a deployment step failed (stop, do not retry); 9 usage / host file problem / hash mismatch;
#             30 --execute without the approval variable; 31 evidence directory exists or its parent is missing.
# The guest alias comes from TF_GUEST (default tf-qnx); key file C:/tf-qnx/keys/ssh_config (key authentication, BatchMode).
# scp is run from inside each source directory with a RELATIVE file name, so no "C:" drive letter is ever parsed as a host.
# Test-only environment (host tests use fake ssh/scp and fixture files; never set for the real run):
#   AR1_SHA_TIMER_PROBE2, AR1_SHA_PROBE_REMOTE, AR1_PROBE_REMOTE_DIR
set -u

SSHC="C:/tf-qnx/keys/ssh_config"
GUEST="${TF_GUEST:-tf-qnx}"
GDIR=/tmp/tf-blocker
SHA_TP2="${AR1_SHA_TIMER_PROBE2:-64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74}"
SHA_PR="${AR1_SHA_PROBE_REMOTE:-0c21d874df8bccf752fd141a8ae2ff5623c7ef4017bf3898939d96d627397b64}"
here="$(cd "$(dirname "$0")" && pwd)"
PRDIR="${AR1_PROBE_REMOTE_DIR:-$here/../prepared/target_scripts}"

usage() { echo "usage: deploy_ar1_min.sh [--dry-run | --execute] --build-dir DIR [--evidence-dir NEWDIR]" >&2; exit 9; }

mode=dry; seen_dry=0; seen_exec=0; build=""; ev=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) seen_dry=1 ;;
    --execute) seen_exec=1 ;;
    --build-dir)    [ $# -ge 2 ] || usage; build=$2; shift ;;
    --evidence-dir) [ $# -ge 2 ] || usage; ev=$2; shift ;;
    *) usage ;;
  esac
  shift
done
[ $seen_dry -eq 1 ] && [ $seen_exec -eq 1 ] && { echo "--dry-run and --execute are mutually exclusive" >&2; exit 9; }
[ $seen_exec -eq 1 ] && mode=exec
[ -n "$build" ] || usage
case "$GUEST" in ''|*[!A-Za-z0-9_.-]*) echo "bad TF_GUEST alias" >&2; exit 9 ;; esac

TP2="$build/timer_probe2"
PR="$PRDIR/probe_remote.sh"
[ -f "$TP2" ] || { echo "missing file: $TP2" >&2; exit 9; }
[ -f "$PR" ]  || { echo "missing file: $PR" >&2; exit 9; }
h1=$(sha256sum < "$TP2" | awk '{print $1}'); h2=$(sha256sum < "$PR" | awk '{print $1}')
[ "$h1" = "$SHA_TP2" ] || { echo "HASH MISMATCH timer_probe2: host=$h1 expected=$SHA_TP2" >&2; exit 9; }
[ "$h2" = "$SHA_PR" ]  || { echo "HASH MISMATCH probe_remote.sh: host=$h2 expected=$SHA_PR" >&2; exit 9; }
set -- $(cksum < "$TP2"); ck1="$1 $2"
set -- $(cksum < "$PR");  ck2="$1 $2"

R1="if [ -e $GDIR/timer_probe2 ] || [ -e $GDIR/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p $GDIR && echo AR1_MKDIR_OK"
R3="chmod 755 $GDIR/timer_probe2 $GDIR/probe_remote.sh && cksum $GDIR/timer_probe2 $GDIR/probe_remote.sh && ls -l $GDIR"
SSHO="-F \"$SSHC\" -o ConnectTimeout=15 -o BatchMode=yes"

plan() {
  echo "AR-1 MINIMAL deployment plan (guest alias: $GUEST)"
  echo "host files (sha256 verified against the canonical values):"
  echo "  $h1  timer_probe2     (cksum $ck1)   from $build"
  echo "  $h2  probe_remote.sh  (cksum $ck2)   from $PRDIR"
  echo "NOT copied: c4_matrix, s11_apply."
  echo "guest changes, in order (nothing is started or executed from $GDIR):"
  echo "  1. ssh $SSHO $GUEST '$R1'"
  echo "       creates directory $GDIR only if neither target file exists; stops with AR1_TARGET_EXISTS otherwise"
  echo "  2. (cd \"$build\" && timeout 120 scp $SSHO timer_probe2 $GUEST:$GDIR/)"
  echo "     (cd \"$PRDIR\" && timeout 120 scp $SSHO probe_remote.sh $GUEST:$GDIR/)"
  echo "       creates two files: $GDIR/timer_probe2 and $GDIR/probe_remote.sh (mode as created by sftp, made explicit in step 3)"
  echo "  3. ssh $SSHO $GUEST '$R3'"
  echo "       permission change: chmod 755 on exactly those two files; then cksum of both and a directory listing (read-only)"
  echo "  4. host: compares each guest 'cksum size' with the host values above; prints DEPLOY OK or DEPLOY FAILED"
  echo "privileges: the existing ssh login only (key file $SSHC); no sudo, no new user, no system setting."
  echo "host files created in --execute mode: <evidence-dir>/deploy.txt and <evidence-dir>/SHA256SUMS (directory must be new)."
  echo "cleanup (optional, NOT run by this script): ssh $SSHO $GUEST 'rm $GDIR/timer_probe2 $GDIR/probe_remote.sh; rmdir $GDIR'"
}

if [ "$mode" = dry ]; then
  plan
  echo "DRY RUN COMPLETE: nothing executed. ssh and scp were NOT called. This does not prove the guest accepts these commands."
  exit 0
fi

[ "${AR1_APPROVED:-}" = "AR-1" ] || { echo "REFUSED: --execute needs AR1_APPROVED=AR-1 (set only after explicit user approval of AR-1-min)" >&2; exit 30; }
[ -n "$ev" ] || { echo "REFUSED: --execute needs --evidence-dir (a new directory)" >&2; exit 31; }
[ ! -e "$ev" ] || { echo "REFUSED: evidence directory $ev already exists (never overwritten)" >&2; exit 31; }
[ -d "$(dirname "$ev")" ] || { echo "REFUSED: parent of $ev does not exist" >&2; exit 31; }
mkdir "$ev" || exit 31

fail() { echo "STEP FAILED: $1"; echo "DEPLOY FAILED (stopped; nothing retried; guest left as is; cleanup command is printed above)"; return 1; }

deploy() {
  local o rc
  plan
  echo
  o=$(timeout 60 ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$R1" 2>&1); rc=$?
  echo "[step 1 rc=$rc] $o"
  { [ $rc -eq 0 ] && printf '%s\n' "$o" | tr -d '\r' | grep -q '^AR1_MKDIR_OK$'; } || { fail "step 1 (mkdir / existing-target check)"; return 1; }
  o=$(cd "$build" && timeout 120 scp -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes timer_probe2 "$GUEST:$GDIR/" 2>&1); rc=$?
  echo "[step 2a rc=$rc] $o"
  [ $rc -eq 0 ] || { fail "step 2a (scp timer_probe2)"; return 1; }
  o=$(cd "$PRDIR" && timeout 120 scp -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes probe_remote.sh "$GUEST:$GDIR/" 2>&1); rc=$?
  echo "[step 2b rc=$rc] $o"
  [ $rc -eq 0 ] || { fail "step 2b (scp probe_remote.sh)"; return 1; }
  o=$(timeout 60 ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$R3" 2>&1); rc=$?
  echo "[step 3 rc=$rc]"; printf '%s\n' "$o"
  [ $rc -eq 0 ] || { fail "step 3 (chmod / cksum)"; return 1; }
  o=$(printf '%s\n' "$o" | tr -d '\r')
  local ok=1
  printf '%s\n' "$o" | grep -q "^$ck1 $GDIR/timer_probe2\$"    || { echo "CKSUM MISMATCH: timer_probe2";    ok=0; }
  printf '%s\n' "$o" | grep -q "^$ck2 $GDIR/probe_remote.sh\$" || { echo "CKSUM MISMATCH: probe_remote.sh"; ok=0; }
  [ $ok -eq 1 ] || { fail "step 4 (checksum comparison)"; return 1; }
  echo "DEPLOY OK"
}

deploy > "$ev/deploy.txt" 2>&1; rc=$?
cat "$ev/deploy.txt"
( cd "$ev" && sha256sum deploy.txt > SHA256SUMS )
exit $rc
