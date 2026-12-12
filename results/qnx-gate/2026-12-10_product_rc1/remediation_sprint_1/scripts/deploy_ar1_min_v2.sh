#!/bin/bash
# PREPARED, NOT EXECUTED.  AR-1 MINIMAL deployment v2 (remediation sprint 1).  Copies exactly TWO files to /tmp/tf-blocker:
#   timer_probe2     (from --build-dir; host sha256 must equal PIN_SHA_TP2)
#   probe_remote.sh  (from target/probe_remote.sh next to this script; host sha256 must equal PIN_SHA_PR)
# It never copies c4_matrix or s11_apply, never runs a deployed file, starts no daemon / probe / governor, and never
# deletes anything on the guest or on the host.
#
# usage: deploy_ar1_min_v2.sh [--dry-run | --execute] --build-dir DIR [--xp1-evidence DIR] [--evidence-dir NEWDIR]
#   --dry-run (default): verifies host files, host pins and (if given) the XP-1 evidence, prints the exact plan and the
#                        exact commands; calls neither ssh nor scp.  Exit 0.
#   --execute          : additionally needs AR1_APPROVED=AR-1 (set only after the owner approved AR-1-min as a separate step),
#                        --xp1-evidence (a verified XP-1 record, section "XP-1 evidence" below) and --evidence-dir (must not exist).
#
# TARGET IDENTITY IS NOT CONFIGURABLE.  Everything that decides WHICH machine is contacted is in the PINNED CONSTANTS block:
# absolute ssh/scp/timeout paths, the ssh_config path and its sha256, the known_hosts path and its sha256, alias, host, port, user.
# The script refuses to run when:
#   - any environment variable AR1_* other than AR1_APPROVED, or TF_GUEST, is set (they were test overrides in v1; removed);
#   - a pinned file is missing or its sha256 differs; ssh/scp/timeout is not executable at the pinned absolute path;
#   - the host source files do not hash to the pinned values.
# ssh/scp are always called with explicit -o HostName/Port/User/StrictHostKeyChecking/UserKnownHostsFile so that the
# pinned values win over anything else in the config.  Tests substitute the PINNED CONSTANTS block in a COPY of this file
# (everything outside the block is verified byte-identical); the shipped file has no override mechanism.
#
# XP-1 evidence (required for --execute): a directory written by xp1_run.sh containing xp1_output.txt, xp1_rc.txt,
# xp1_host.txt, SHA256SUMS.  Accepted only if: SHA256SUMS verifies; xp1_rc.txt is exactly "ssh_rc=0"; the last non-empty
# line of xp1_output.txt is "## end"; the output has "present openssl", "present chmod", "present ls", "present wc",
# the OpenSSL self-test hash of "x\n" (so the output format of `openssl dgst -sha256` is known), and "tf-blocker ABSENT";
# xp1_host.txt records the same ssh_config sha256 / known_hosts sha256 / alias / port as the pins; and it is at most
# PIN_XP1_MAX_AGE_S old.  The guest's `uname -a` and BootTime must still equal the XP-1 values when AR-1-min runs
# (guest step 1) - a reboot or a different machine on the same port makes the script stop before any file is copied.
#
# Guest steps (all through ssh with the pinned identity):
#   1  precheck + create directory:  needs `openssl` (no silent downgrade; stops with exit 14 if missing); refuses a symlink,
#      a non-directory, or a NON-EMPTY existing /tmp/tf-blocker; creates the directory (mkdir, no -p) or accepts an empty one.
#   2  scp timer_probe2 and probe_remote.sh to explicit destination file names.
#   3  chmod 755 on exactly those two files; `openssl dgst -sha256` on both; `ls -A` of the directory, which must list
#      exactly the two names (any extra file => failure).  Host compares both sha256 values with the pinned ones.
# A failure at any step stops the script (nothing is retried).  Files already copied are LEFT in place (never deleted by
# this script; a later run refuses because the directory is then not empty); the cleanup command is printed for the owner.
# Exit codes: 0 ok; 1 a deployment step failed; 9 usage / host file problem / hash mismatch; 12 forbidden environment
#   variable; 13 XP-1 evidence missing or not acceptable; 14 guest precheck refused (openssl missing, symlink, not empty,
#   identity changed since XP-1); 15 pinned target identity file / binary check failed; 30 --execute without approval
#   variable; 31 evidence directory problem.
set -u

# ===== BEGIN PINNED CONSTANTS (reviewed values; the only block a test may substitute) =====
PIN_SSH=/usr/bin/ssh
PIN_SCP=/usr/bin/scp
PIN_TIMEOUT=/usr/bin/timeout
PIN_SSHC=C:/tf-qnx/keys/ssh_config
PIN_SSHC_SHA256=fa89bf7aeca0a3e5abad4d8349ea3456e4b2a05ede0e896c1eed290679e84959
PIN_KNOWN_HOSTS=C:/tf-qnx/keys/known_hosts
PIN_KNOWN_HOSTS_SHA256=7ab4afbcca3db0057f7b178b4154adca60f178198e26da79db73a3bd2000a1c9
PIN_ALIAS=tf-qnx
PIN_HOST=127.0.0.1
PIN_PORT=2222
PIN_USER=root
PIN_GDIR=/tmp/tf-blocker
PIN_SHA_TP2=64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74
PIN_SHA_PR=0c21d874df8bccf752fd141a8ae2ff5623c7ef4017bf3898939d96d627397b64
PIN_XP1_MAX_AGE_S=86400
# ===== END PINNED CONSTANTS =====

here="$(cd "$(dirname "$0")" && pwd)"
PR_SRC="$here/target/probe_remote.sh"
SELFTEST_SHA=87428fc522803d31065e7bce3cf03fe475096631e5e07bbd7a0fde60c4cf25c7   # sha256 of the two bytes "x\n"

usage() { echo "usage: deploy_ar1_min_v2.sh [--dry-run | --execute] --build-dir DIR [--xp1-evidence DIR] [--evidence-dir NEWDIR]" >&2; exit 9; }

# ---- 1. forbidden environment (checked in BOTH modes so dry-run and execute agree)
bad_env=""
for v in $(compgen -e); do
  case "$v" in AR1_APPROVED) ;; AR1_*|TF_GUEST) bad_env="$bad_env $v" ;; esac
done
if [ -n "$bad_env" ]; then echo "REFUSED: forbidden environment variable(s):$bad_env (v1 test overrides were removed; the target is pinned)" >&2; exit 12; fi

# ---- 2. arguments
mode=dry; seen_dry=0; seen_exec=0; build=""; ev=""; xp1=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) seen_dry=1 ;;
    --execute) seen_exec=1 ;;
    --build-dir)    [ $# -ge 2 ] || usage; build=$2; shift ;;
    --evidence-dir) [ $# -ge 2 ] || usage; ev=$2; shift ;;
    --xp1-evidence) [ $# -ge 2 ] || usage; xp1=$2; shift ;;
    *) usage ;;
  esac
  shift
done
[ $seen_dry -eq 1 ] && [ $seen_exec -eq 1 ] && { echo "--dry-run and --execute are mutually exclusive" >&2; exit 9; }
[ $seen_exec -eq 1 ] && mode=exec
[ -n "$build" ] || usage

# ---- 3. pinned target identity: binaries and files
for b in "$PIN_SSH" "$PIN_SCP" "$PIN_TIMEOUT"; do
  [ -x "$b" ] || { echo "REFUSED: pinned executable $b is missing or not executable" >&2; exit 15; }
done
shaof() { sha256sum < "$1" | awk '{print $1}'; }
[ -f "$PIN_SSHC" ] || { echo "REFUSED: pinned ssh config $PIN_SSHC missing" >&2; exit 15; }
[ "$(shaof "$PIN_SSHC")" = "$PIN_SSHC_SHA256" ] || { echo "REFUSED: ssh config sha256 differs from the pin (target identity changed?)" >&2; exit 15; }
[ -f "$PIN_KNOWN_HOSTS" ] || { echo "REFUSED: pinned known_hosts $PIN_KNOWN_HOSTS missing" >&2; exit 15; }
[ "$(shaof "$PIN_KNOWN_HOSTS")" = "$PIN_KNOWN_HOSTS_SHA256" ] || { echo "REFUSED: known_hosts sha256 differs from the pin (host key changed?)" >&2; exit 15; }
[ "$(grep -c . "$PIN_KNOWN_HOSTS")" = 1 ] || { echo "REFUSED: known_hosts must hold exactly one entry" >&2; exit 15; }

# ---- 4. host source files
TP2="$build/timer_probe2"
[ -f "$TP2" ] || { echo "missing file: $TP2" >&2; exit 9; }
[ -f "$PR_SRC" ] || { echo "missing file: $PR_SRC" >&2; exit 9; }
h1=$(shaof "$TP2"); h2=$(shaof "$PR_SRC")
[ "$h1" = "$PIN_SHA_TP2" ] || { echo "HASH MISMATCH timer_probe2: host=$h1 pinned=$PIN_SHA_TP2" >&2; exit 9; }
[ "$h2" = "$PIN_SHA_PR" ]  || { echo "HASH MISMATCH probe_remote.sh: host=$h2 pinned=$PIN_SHA_PR" >&2; exit 9; }
set -- $(cksum < "$TP2"); ck1="$1 $2"
set -- $(cksum < "$PR_SRC"); ck2="$1 $2"

# ---- 5. XP-1 evidence verification (needed for --execute; verified and reported in dry-run when given)
xp_boot=""; xp_uname=""
verify_xp1() {
  local d=$1 out="$1/xp1_output.txt" last
  [ -d "$d" ] || { xp_err="XP1: $d is not a directory"; return 1; }
  for f in xp1_output.txt xp1_rc.txt xp1_host.txt SHA256SUMS; do [ -f "$d/$f" ] || { xp_err="XP1: missing $f"; return 1; }; done
  ( cd "$d" && sha256sum -c SHA256SUMS >/dev/null 2>&1 ) || { xp_err="XP1: SHA256SUMS does not verify"; return 1; }
  [ "$(tr -d '\r' < "$d/xp1_rc.txt")" = "ssh_rc=0" ] || { xp_err="XP1: xp1_rc.txt is not exactly ssh_rc=0"; return 1; }
  last=$(tr -d '\r' < "$out" | grep -v '^[[:space:]]*$' | tail -1)
  [ "$last" = "## end" ] || { xp_err="XP1: last non-empty line is not '## end' (got '$last')"; return 1; }
  for u in openssl chmod ls wc; do grep -qx "present $u" <(tr -d '\r' < "$out") || { xp_err="XP1: guest utility '$u' not recorded as present"; return 1; }; done
  grep -qE "^[^=]*\(.*\)= *$SELFTEST_SHA\$" <(tr -d '\r' < "$out") || { xp_err="XP1: openssl self-test hash of \"x\\n\" not found (openssl output format unverified)"; return 1; }
  grep -qx "ls -A OK" <(tr -d '\r' < "$out") && grep -qx "wc -l OK" <(tr -d '\r' < "$out") || { xp_err="XP1: guest flag checks (ls -A, wc -l) not recorded as OK"; return 1; }
  grep -qx "tf-blocker ABSENT" <(tr -d '\r' < "$out") || { xp_err="XP1: /tmp/tf-blocker not recorded as ABSENT"; return 1; }
  grep -qx "ssh_config_sha256=$PIN_SSHC_SHA256" <(tr -d '\r' < "$d/xp1_host.txt") || { xp_err="XP1: xp1_host.txt ssh_config sha256 differs from the pin"; return 1; }
  grep -qx "known_hosts_sha256=$PIN_KNOWN_HOSTS_SHA256" <(tr -d '\r' < "$d/xp1_host.txt") || { xp_err="XP1: xp1_host.txt known_hosts sha256 differs from the pin"; return 1; }
  grep -qx "target=$PIN_ALIAS $PIN_HOST:$PIN_PORT $PIN_USER" <(tr -d '\r' < "$d/xp1_host.txt") || { xp_err="XP1: xp1_host.txt target identity differs from the pin"; return 1; }
  local endu endt now
  endu=$(tr -d '\r' < "$d/xp1_host.txt" | sed -n 's/^end_utc=//p' | tail -1)
  endt=$(date -u -d "$endu" +%s 2>/dev/null) || { xp_err="XP1: end_utc unreadable"; return 1; }
  now=$(date -u +%s)
  [ $((now - endt)) -le "$PIN_XP1_MAX_AGE_S" ] && [ $((now - endt)) -ge -300 ] || { xp_err="XP1: evidence older than ${PIN_XP1_MAX_AGE_S}s (or dated in the future)"; return 1; }
  xp_uname=$(tr -d '\r' < "$out" | awk '/^## uname$/{getline; print; exit}')
  xp_boot=$(tr -d '\r' < "$out" | awk '/^## pidin info$/{f=1;next} /^## /{f=0} f' | sed -n 's/.*BootTime:\(.*\)$/\1/p' | head -1)
  [ -n "$xp_uname" ] && [ -n "$xp_boot" ] || { xp_err="XP1: uname / BootTime not found in the record"; return 1; }
  return 0
}
xp1_state="not provided"
xp_err=""
if [ -n "$xp1" ]; then
  if verify_xp1 "$xp1"; then xp1_state="VERIFIED ($xp1)"; else echo "REFUSED: XP-1 evidence not acceptable: $xp_err" >&2; exit 13; fi
fi

# ---- 6. command builders: shared by --dry-run and --execute (what is printed is what runs)
SSH_OPTS=(-F "$PIN_SSHC" -o "HostName=$PIN_HOST" -o "Port=$PIN_PORT" -o "User=$PIN_USER" -o IdentitiesOnly=yes
          -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$PIN_KNOWN_HOSTS" -o BatchMode=yes
          -o ConnectTimeout=15 -o ServerAliveInterval=5 -o ServerAliveCountMax=3)
G="$PIN_GDIR"
G1=$(cat <<EOF
command -v openssl >/dev/null 2>&1 || { echo AR1_NO_OPENSSL; exit 14; }
command -v chmod >/dev/null 2>&1 && command -v ls >/dev/null 2>&1 && command -v wc >/dev/null 2>&1 || { echo AR1_NO_BASIC_UTILITY; exit 14; }
echo "AR1_UNAME=\$(uname -a)"
echo "AR1_BOOT=\$(pidin info 2>&1 | sed -n 's/.*BootTime:\\(.*\\)\$/\\1/p' | head -1)"
if [ -L $G ]; then echo AR1_DIR_IS_SYMLINK; exit 14; fi
if [ -e $G ]; then
  [ -d $G ] || { echo AR1_DIR_NOT_A_DIRECTORY; exit 14; }
  n=\$(ls -A $G | wc -l)
  [ "\$n" -eq 0 ] || { echo "AR1_DIR_NOT_EMPTY \$n"; exit 14; }
  echo AR1_DIR_EXISTS_EMPTY
else
  mkdir $G || { echo AR1_MKDIR_FAILED; exit 14; }
  echo AR1_MKDIR_OK
fi
EOF
)
G3=$(cat <<EOF
chmod 755 $G/timer_probe2 $G/probe_remote.sh || { echo AR1_CHMOD_FAILED; exit 3; }
echo AR1_SHA_BEGIN
openssl dgst -sha256 $G/timer_probe2 $G/probe_remote.sh || echo AR1_OPENSSL_FAILED
echo AR1_SHA_END
echo AR1_LS_BEGIN
ls -A $G
echo AR1_LS_END
EOF
)
q() { printf '%q ' "$@"; }
plan() {
  echo "AR-1 MINIMAL deployment v2 plan"
  echo "target (pinned, not configurable): alias $PIN_ALIAS -> $PIN_HOST:$PIN_PORT user $PIN_USER"
  echo "  ssh config $PIN_SSHC sha256 $PIN_SSHC_SHA256"
  echo "  known_hosts $PIN_KNOWN_HOSTS sha256 $PIN_KNOWN_HOSTS_SHA256"
  echo "  binaries: $PIN_SSH  $PIN_SCP  $PIN_TIMEOUT"
  echo "XP-1 evidence: $xp1_state"
  echo "host files (sha256 equals the pinned value):"
  echo "  $h1  timer_probe2     (cksum $ck1)   from $build"
  echo "  $h2  probe_remote.sh  (cksum $ck2)   from $PR_SRC"
  echo "NOT copied: c4_matrix, s11_apply.  Destination directory on the guest: $G  (files: $G/timer_probe2, $G/probe_remote.sh)"
  echo "guest changes, in order (nothing is started or executed from $G):"
  echo "  1. $(q "$PIN_TIMEOUT" 60 "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "<G1>")"
  echo "     <G1> = guest precheck (needs openssl; refuses symlink / non-directory / non-empty directory; compares uname and"
  echo "     BootTime with XP-1) and creates $G with mkdir (no -p):"
  printf '%s\n' "$G1" | sed 's/^/       | /'
  echo "  2. (cd $build && $(q "$PIN_TIMEOUT" 120 "$PIN_SCP" "${SSH_OPTS[@]}" timer_probe2 "$PIN_ALIAS:$G/timer_probe2"))"
  echo "     (cd $here/target && $(q "$PIN_TIMEOUT" 120 "$PIN_SCP" "${SSH_OPTS[@]}" probe_remote.sh "$PIN_ALIAS:$G/probe_remote.sh"))"
  echo "  3. $(q "$PIN_TIMEOUT" 60 "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "<G3>")"
  echo "     <G3> = chmod 755 on exactly the two files, openssl dgst -sha256 on both, ls -A of the directory (must be exactly those two names):"
  printf '%s\n' "$G3" | sed 's/^/       | /'
  echo "  4. host: compares both guest sha256 values with the pinned ones and the listing with the two names; prints DEPLOY OK or DEPLOY FAILED"
  echo "privileges: the existing ssh login only; no sudo, no new user, no system setting.  No daemon, probe or governor is started."
  echo "host files created in --execute mode: <evidence-dir>/deploy.txt and <evidence-dir>/SHA256SUMS (directory must be new)."
  echo "failure behaviour: stop at the first failed step, retry nothing; already-copied files stay on the guest (this script never deletes)."
  echo "cleanup (NOT run by this script; owner decision; deletes exactly these two files and the then-empty directory):"
  echo "  $(q "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "rm $G/timer_probe2 $G/probe_remote.sh; rmdir $G")"
}

if [ "$mode" = dry ]; then
  plan
  echo "DRY RUN COMPLETE: nothing executed. ssh and scp were NOT called. This does not prove the guest accepts these commands."
  [ -n "$xp1" ] || echo "NOTE: --execute will additionally require --xp1-evidence DIR (a verified XP-1 record), AR1_APPROVED=AR-1 and --evidence-dir NEWDIR."
  exit 0
fi

# ---- 7. execute-mode gates
[ "${AR1_APPROVED:-}" = "AR-1" ] || { echo "REFUSED: --execute needs AR1_APPROVED=AR-1 (set only after explicit owner approval of AR-1-min)" >&2; exit 30; }
[ -n "$xp1" ] || { echo "REFUSED: --execute needs --xp1-evidence DIR (verified XP-1 record)" >&2; exit 13; }
[ -n "$ev" ] || { echo "REFUSED: --execute needs --evidence-dir (a new directory)" >&2; exit 31; }
[ ! -e "$ev" ] || { echo "REFUSED: evidence directory $ev already exists (never overwritten)" >&2; exit 31; }
[ -d "$(dirname "$ev")" ] || { echo "REFUSED: parent of $ev does not exist" >&2; exit 31; }
mkdir "$ev" || exit 31

fail() { echo "STEP FAILED: $1"; echo "DEPLOY FAILED (stopped; nothing retried; the script deletes nothing; files already copied stay on the guest; the cleanup command is printed in the plan above)"; return 1; }

deploy() {
  local o rc
  plan
  echo
  echo "xp1_evidence_sha256sums=$(sha256sum < "$xp1/SHA256SUMS" | awk '{print $1}')"
  o=$("$PIN_TIMEOUT" 60 "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$G1" 2>&1); rc=$?
  echo "[step 1 rc=$rc]"; printf '%s\n' "$o"
  o=$(printf '%s\n' "$o" | tr -d '\r')
  [ $rc -eq 0 ] || { fail "step 1 (guest precheck / mkdir; rc=$rc)"; return 14; }
  printf '%s\n' "$o" | grep -qE '^AR1_(MKDIR_OK|DIR_EXISTS_EMPTY)$' || { fail "step 1 (no AR1_MKDIR_OK / AR1_DIR_EXISTS_EMPTY marker)"; return 1; }
  [ "$(printf '%s\n' "$o" | sed -n 's/^AR1_UNAME=//p')" = "$xp_uname" ] || { fail "step 1 (guest uname differs from the XP-1 record: different machine?)"; return 14; }
  [ "$(printf '%s\n' "$o" | sed -n 's/^AR1_BOOT=//p')" = "$xp_boot" ] || { fail "step 1 (guest BootTime differs from the XP-1 record: rebooted or different machine; rerun XP-1)"; return 14; }
  o=$(cd "$build" && "$PIN_TIMEOUT" 120 "$PIN_SCP" "${SSH_OPTS[@]}" timer_probe2 "$PIN_ALIAS:$G/timer_probe2" 2>&1); rc=$?
  echo "[step 2a rc=$rc] $o"
  [ $rc -eq 0 ] || { fail "step 2a (scp timer_probe2)"; return 1; }
  o=$(cd "$here/target" && "$PIN_TIMEOUT" 120 "$PIN_SCP" "${SSH_OPTS[@]}" probe_remote.sh "$PIN_ALIAS:$G/probe_remote.sh" 2>&1); rc=$?
  echo "[step 2b rc=$rc] $o"
  [ $rc -eq 0 ] || { fail "step 2b (scp probe_remote.sh; timer_probe2 was already copied and is left in place)"; return 1; }
  o=$("$PIN_TIMEOUT" 60 "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$G3" 2>&1); rc=$?
  echo "[step 3 rc=$rc]"; printf '%s\n' "$o"
  [ $rc -eq 0 ] || { fail "step 3 (chmod / openssl dgst / ls; rc=$rc)"; return 1; }
  o=$(printf '%s\n' "$o" | tr -d '\r')
  local shab lsb ok=1 g1 g2
  shab=$(printf '%s\n' "$o" | sed -n '/^AR1_SHA_BEGIN$/,/^AR1_SHA_END$/p' | grep -v '^AR1_SHA_')
  lsb=$(printf '%s\n' "$o" | sed -n '/^AR1_LS_BEGIN$/,/^AR1_LS_END$/p' | grep -v '^AR1_LS_')
  [ "$(printf '%s\n' "$shab" | grep -c .)" = 2 ] || { echo "SHA BLOCK: expected exactly two lines"; ok=0; }
  g1=$(printf '%s\n' "$shab" | grep -F "($G/timer_probe2)=" | sed -n 's/^.*= *\([0-9a-f]\{64\}\)$/\1/p')
  g2=$(printf '%s\n' "$shab" | grep -F "($G/probe_remote.sh)=" | sed -n 's/^.*= *\([0-9a-f]\{64\}\)$/\1/p')
  [ "$g1" = "$PIN_SHA_TP2" ] || { echo "GUEST SHA MISMATCH: timer_probe2 guest='$g1' pinned=$PIN_SHA_TP2"; ok=0; }
  [ "$g2" = "$PIN_SHA_PR" ]  || { echo "GUEST SHA MISMATCH: probe_remote.sh guest='$g2' pinned=$PIN_SHA_PR"; ok=0; }
  [ "$(printf '%s\n' "$lsb" | sort | tr '\n' ' ')" = "probe_remote.sh timer_probe2 " ] || { echo "UNEXPECTED DIRECTORY CONTENT: '$(printf '%s\n' "$lsb" | tr '\n' ' ')' (want exactly probe_remote.sh timer_probe2)"; ok=0; }
  [ $ok -eq 1 ] || { fail "step 4 (verification)"; return 1; }
  echo "DEPLOY OK"
}

deploy > "$ev/deploy.txt" 2>&1; rc=$?
cat "$ev/deploy.txt"
( cd "$ev" && sha256sum deploy.txt > SHA256SUMS )
exit $rc
