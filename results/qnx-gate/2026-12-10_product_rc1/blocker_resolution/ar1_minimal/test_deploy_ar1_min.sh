#!/bin/bash
# HOST-ONLY test of deploy_ar1_min.sh with FAKE ssh/scp and FIXTURE files in a temp directory (removed at the end).
# It never calls the real ssh/scp, never reads the real binaries, and never uses the real build directory.
# usage: bash test_deploy_ar1_min.sh        (prints AR1_MIN_TESTS checks=N failed=M)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="${AR1_SUT:-$HERE/deploy_ar1_min.sh}"
CANONICAL_PR="$HERE/../prepared/target_scripts/probe_remote.sh"
T=$(mktemp -d /tmp/ar1min.XXXXXX) || exit 9
trap 'rm -rf "$T"; [ -e "$T" ] && echo TEMP_DIR_REMOVED=no || echo TEMP_DIR_REMOVED=yes' EXIT
checks=0; failed=0
ok()   { checks=$((checks+1)); }
bad()  { checks=$((checks+1)); failed=$((failed+1)); echo "FAIL: $1"; }
eq()   { if [ "$2" = "$3" ]; then ok; else bad "$1 (got '$2' want '$3')"; fi; }
has()  { if printf '%s' "$2" | grep -qF -- "$3"; then ok; else bad "$1 (missing '$3')"; fi; }
hasnt(){ if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1 (unexpected '$3')"; else ok; fi; }

# The production wrapper must be exactly the version pinned by the deploy script.
PINNED_PR=$(sed -n 's/^SHA_PR="${AR1_SHA_PROBE_REMOTE:-\([0-9a-f]*\)}"$/\1/p' "$SUT")
ACTUAL_PR=$(sha256sum < "$CANONICAL_PR" | awk '{print $1}')
eq "deployed wrapper sha matches deployment pin" "$ACTUAL_PR" "$PINNED_PR"

# fixtures
B="$T/build"; P="$T/prd"; BIN="$T/bin"; mkdir -p "$B" "$P" "$BIN" "$T/w"
printf 'FIXTURE_TIMER_PROBE2_NOT_A_BINARY\n' > "$B/timer_probe2"
printf '#!/bin/sh\n# FIXTURE probe_remote\n' > "$P/probe_remote.sh"
H1=$(sha256sum < "$B/timer_probe2" | awk '{print $1}'); H2=$(sha256sum < "$P/probe_remote.sh" | awk '{print $1}')
set -- $(cksum < "$B/timer_probe2"); CK1="$1 $2"
set -- $(cksum < "$P/probe_remote.sh"); CK2="$1 $2"
export AR1_SHA_TIMER_PROBE2=$H1 AR1_SHA_PROBE_REMOTE=$H2 AR1_PROBE_REMOTE_DIR=$P
export FAKE_CK1="$CK1" FAKE_CK2="$CK2" LOG="$T/calls.log"

cat > "$BIN/ssh" <<'EOF'
#!/bin/bash
echo "ssh|$*" >> "$LOG"
last="${@: -1}"
case "$last" in
  *AR1_MKDIR_OK*)
    case "${FAKE_MODE:-ok}" in
      exists)   echo AR1_TARGET_EXISTS; exit 3 ;;
      mkfail)   echo "ssh: connect failed"; exit 255 ;;
      nomarker) exit 0 ;;
      *)        echo AR1_MKDIR_OK; exit 0 ;;
    esac ;;
  *chmod*)
    case "${FAKE_MODE:-ok}" in
      s3fail)  echo "chmod: failed"; exit 1 ;;
      ckbad1)  echo "1 2 /tmp/tf-blocker/timer_probe2"; echo "$FAKE_CK2 /tmp/tf-blocker/probe_remote.sh" ;;
      ckbad2)  echo "$FAKE_CK1 /tmp/tf-blocker/timer_probe2"; echo "1 2 /tmp/tf-blocker/probe_remote.sh" ;;
      cknone)  echo "total 0" ;;
      cksize)  echo "${FAKE_CK1% *} 1 /tmp/tf-blocker/timer_probe2"; echo "$FAKE_CK2 /tmp/tf-blocker/probe_remote.sh" ;;
      crlf)    printf '%s /tmp/tf-blocker/timer_probe2\r\n%s /tmp/tf-blocker/probe_remote.sh\r\n' "$FAKE_CK1" "$FAKE_CK2" ;;
      *)       echo "$FAKE_CK1 /tmp/tf-blocker/timer_probe2"; echo "$FAKE_CK2 /tmp/tf-blocker/probe_remote.sh"; echo "total 2" ;;
    esac ;;
esac
exit 0
EOF
cat > "$BIN/scp" <<'EOF'
#!/bin/bash
echo "scp|cwd=$(basename "$PWD")|$*" >> "$LOG"
n=$(grep -c '^scp|' "$LOG")
[ "${FAKE_SCP_FAIL_AT:-0}" = "$n" ] && { echo "scp: failure"; exit 1; }
exit 0
EOF
chmod +x "$BIN/ssh" "$BIN/scp"
export PATH="$BIN:$PATH"

reset() { rm -f "$LOG"; unset FAKE_MODE FAKE_SCP_FAIL_AT AR1_APPROVED TF_GUEST; }
calls() { [ -f "$LOG" ] && wc -l < "$LOG" | tr -d ' ' || echo 0; }
run() { OUT=$(cd "$T/w" && bash "$SUT" "$@" 2>&1); RC=$?; }

# --- 1. dry-run (default and explicit): no ssh/scp, nothing created
reset; before=$(find "$T" -mindepth 1 | LC_ALL=C sort | md5sum)
run --build-dir "$B"
eq "dry default rc" $RC 0; eq "dry default calls" "$(calls)" 0
has "dry banner" "$OUT" "DRY RUN COMPLETE: nothing executed. ssh and scp were NOT called"
has "dry lists timer_probe2" "$OUT" "timer_probe2     (cksum $CK1)"
has "dry lists probe_remote" "$OUT" "probe_remote.sh  (cksum $CK2)"
has "dry says not copied" "$OUT" "NOT copied: c4_matrix, s11_apply."
has "dry step1 cmd" "$OUT" "mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK"
has "dry chmod cmd" "$OUT" "chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum"
has "dry scp1" "$OUT" "timer_probe2 tf-qnx:/tmp/tf-blocker/)"
has "dry scp2" "$OUT" "probe_remote.sh tf-qnx:/tmp/tf-blocker/)"
has "dry privileges" "$OUT" "no sudo, no new user, no system setting"
has "dry cleanup" "$OUT" "rm /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; rmdir /tmp/tf-blocker"
has "dry evidence note" "$OUT" "<evidence-dir>/deploy.txt"
hasnt "dry no c4_matrix copy" "$OUT" "c4_matrix tf-qnx"
after=$(find "$T" -mindepth 1 | LC_ALL=C sort | md5sum); eq "dry creates nothing" "$before" "$after"
run --dry-run --build-dir "$B"; eq "dry explicit rc" $RC 0; eq "dry explicit calls" "$(calls)" 0
run --dry-run --execute --build-dir "$B"; eq "dry+exec rc" $RC 9; eq "dry+exec calls" "$(calls)" 0
TF_GUEST=other-alias run --build-dir "$B"; has "TF_GUEST shown" "$OUT" "guest alias: other-alias"

# --- 2. usage and host-file problems (all before any call)
reset
run; eq "no args rc" $RC 9
run --build-dir; eq "build-dir no value" $RC 9
run --bogus --build-dir "$B"; eq "unknown arg" $RC 9
run --build-dir "$B" extra; eq "extra positional" $RC 9
TF_GUEST='a b' run --build-dir "$B"; eq "bad alias space" $RC 9
TF_GUEST='a;b' run --build-dir "$B"; eq "bad alias semicolon" $RC 9
run --build-dir "$T/nonexistent"; eq "missing build dir" $RC 9; has "missing msg" "$OUT" "missing file"
mv "$P/probe_remote.sh" "$P/pr.moved"; run --build-dir "$B"; eq "missing probe_remote" $RC 9; mv "$P/pr.moved" "$P/probe_remote.sh"
echo tamper >> "$B/timer_probe2"; run --build-dir "$B"; eq "hash mismatch tp2 rc" $RC 9; has "hash msg" "$OUT" "HASH MISMATCH timer_probe2"
AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/ev_x"; eq "hash mismatch exec rc" $RC 9; eq "no evidence dir on mismatch" "$([ -e "$T/ev_x" ] && echo y || echo n)" n
printf 'FIXTURE_TIMER_PROBE2_NOT_A_BINARY\n' > "$B/timer_probe2"
echo tamper >> "$P/probe_remote.sh"; run --build-dir "$B"; eq "hash mismatch pr rc" $RC 9; has "hash msg pr" "$OUT" "HASH MISMATCH probe_remote.sh"
printf '#!/bin/sh\n# FIXTURE probe_remote\n' > "$P/probe_remote.sh"
eq "usage no calls" "$(calls)" 0
run --build-dir "$B"; eq "restored fixtures dry ok" $RC 0

# --- 3. approval and evidence directory gates
reset
run --execute --build-dir "$B" --evidence-dir "$T/ev1"; eq "no approval rc" $RC 30; eq "no approval calls" "$(calls)" 0; eq "no approval no dir" "$([ -e "$T/ev1" ] && echo y || echo n)" n
for v in CI-1 CI-2 AR-3 ar-1 AR-1x "" ; do AR1_APPROVED="$v" run --execute --build-dir "$B" --evidence-dir "$T/ev1"; eq "wrong approval '$v'" $RC 30; done
eq "wrong approvals no calls" "$(calls)" 0
AR1_APPROVED=AR-1 run --execute --build-dir "$B"; eq "no evidence arg rc" $RC 31; eq "no evidence arg calls" "$(calls)" 0
mkdir "$T/ev_exist"; echo keep > "$T/ev_exist/keep.txt"
AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/ev_exist"; eq "existing evidence rc" $RC 31; has "existing evidence message" "$OUT" "already exists (never overwritten)"; eq "existing evidence untouched" "$(cat "$T/ev_exist/keep.txt")" keep; eq "existing evidence no calls" "$(calls)" 0
AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/nopar/ev"; eq "missing parent rc" $RC 31; eq "missing parent calls" "$(calls)" 0

# --- 4. successful execution (fake guest): exact call sequence
reset
AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/ev_ok"
eq "exec ok rc" $RC 0; if printf "%s\n" "$OUT" | grep -qx "DEPLOY OK"; then ok; else bad "exec ok marker line"; fi
eq "exec ok call count" "$(calls)" 4
eq "call 1 is ssh" "$(sed -n 1p "$LOG" | cut -d'|' -f1)" ssh
eq "call 2 is scp" "$(sed -n 2p "$LOG" | cut -d'|' -f1)" scp
eq "call 3 is scp" "$(sed -n 3p "$LOG" | cut -d'|' -f1)" scp
eq "call 4 is ssh" "$(sed -n 4p "$LOG" | cut -d'|' -f1)" ssh
eq "scp1 args" "$(sed -n 2p "$LOG" | cut -d'|' -f3)" '-F C:/tf-qnx/keys/ssh_config -o ConnectTimeout=15 -o BatchMode=yes timer_probe2 tf-qnx:/tmp/tf-blocker/'
eq "scp2 args" "$(sed -n 3p "$LOG" | cut -d'|' -f3)" '-F C:/tf-qnx/keys/ssh_config -o ConnectTimeout=15 -o BatchMode=yes probe_remote.sh tf-qnx:/tmp/tf-blocker/'
eq "scp1 cwd is build dir" "$(sed -n 2p "$LOG" | cut -d'|' -f2)" "cwd=build"
eq "scp2 cwd is script dir" "$(sed -n 3p "$LOG" | cut -d'|' -f2)" "cwd=prd"
eq "ssh1 cmd" "$(sed -n 1p "$LOG" | cut -d'|' -f2-)" '-F C:/tf-qnx/keys/ssh_config -o ConnectTimeout=15 -o BatchMode=yes tf-qnx if [ -e /tmp/tf-blocker/timer_probe2 ] || [ -e /tmp/tf-blocker/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK'
eq "ssh2 cmd" "$(sed -n 4p "$LOG" | cut -d'|' -f2-)" '-F C:/tf-qnx/keys/ssh_config -o ConnectTimeout=15 -o BatchMode=yes tf-qnx chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && ls -l /tmp/tf-blocker'
hasnt "log has no c4_matrix" "$(cat "$LOG")" c4_matrix
hasnt "log has no s11_apply" "$(cat "$LOG")" s11_apply
hasnt "log has no out dir" "$(cat "$LOG")" "tf-blocker/out"
hasnt "log has no drive-letter source" "$(grep '^scp' "$LOG" | sed 's/-F C:[^ ]*//')" "C:"
eq "evidence file count" "$(ls "$T/ev_ok" | wc -l | tr -d ' ')" 2
eq "deploy evidence exists" "$([ -f "$T/ev_ok/deploy.txt" ] && echo yes)" yes
eq "checksum evidence exists" "$([ -f "$T/ev_ok/SHA256SUMS" ] && echo yes)" yes
(cd "$T/ev_ok" && sha256sum -c SHA256SUMS >/dev/null 2>&1) && ok || bad "SHA256SUMS verifies"
has "deploy.txt has plan" "$(cat "$T/ev_ok/deploy.txt")" "AR-1 MINIMAL deployment plan"
has "deploy.txt has DEPLOY OK" "$(cat "$T/ev_ok/deploy.txt")" "DEPLOY OK"
reset; FAKE_MODE=crlf AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/ev_crlf"; eq "CRLF guest output rc" $RC 0
reset; TF_GUEST=clone1 AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/ev_g"; eq "TF_GUEST exec rc" $RC 0
has "TF_GUEST in scp" "$(cat "$LOG")" "clone1:/tmp/tf-blocker/"

# --- 5. failure modes: stop at the first anomaly, never retry
fm() { # name mode scpfail expect_calls
  reset; FAKE_MODE=$2 FAKE_SCP_FAIL_AT=$3 AR1_APPROVED=AR-1 run --execute --build-dir "$B" --evidence-dir "$T/ev_$1"
  eq "$1 rc" $RC 1; has "$1 failed marker" "$OUT" "DEPLOY FAILED"; eq "$1 call count (no retry)" "$(calls)" "$4"
  if printf "%s\n" "$OUT" | grep -qx "DEPLOY OK"; then bad "$1 must not print DEPLOY OK"; else ok; fi; eq "$1 evidence kept" "$([ -f "$T/ev_$1/deploy.txt" ] && echo y || echo n)" y
}
fm exists exists 0 1
fm mkfail mkfail 0 1
fm nomarker nomarker 0 1
fm scp1 ok 1 2
fm scp2 ok 2 3
fm s3fail s3fail 0 4
fm ckbad1 ckbad1 0 4
fm ckbad2 ckbad2 0 4
fm cknone cknone 0 4
fm cksize cksize 0 4
has "ckbad1 names file" "$(cat "$T/ev_ckbad1/deploy.txt")" "CKSUM MISMATCH: timer_probe2"
has "ckbad2 names file" "$(cat "$T/ev_ckbad2/deploy.txt")" "CKSUM MISMATCH: probe_remote.sh"
has "exists names reason" "$(cat "$T/ev_exists/deploy.txt")" "AR1_TARGET_EXISTS"

# --- 6. static properties of the script itself
code=$(grep -v '^[[:space:]]*#' "$SUT")
eq "no c4_matrix outside the NOT-copied note and comments" "$(printf '%s\n' "$code" | grep -c 'c4_matrix' )" 1
eq "that one line is the note" "$(printf '%s\n' "$code" | grep 'c4_matrix' | grep -c 'NOT copied')" 1
eq "no s11_apply outside the note" "$(printf '%s\n' "$code" | grep -c 's11_apply')" 1
eq "exactly 2 ssh invocations in deploy" "$(printf '%s\n' "$code" | grep -c 'o=$(timeout 60 ssh ')" 2
eq "exactly 2 scp invocations in deploy" "$(printf '%s\n' "$code" | grep -c 'o=$(.*timeout 120 scp ')" 2
for w in 'rm -r' 'rm -f' reboot shutdown slay pkill killall nohup timefenced tracelogger 'on -p' ' kill '; do
  eq "forbidden '$w' absent from code" "$(printf '%s\n' "$code" | grep -c -- "$w")" 0
done
eq "remote commands use only allowed verbs" "$(printf '%s\n' "$code" | grep -E '^R[13]=' | grep -Eo '\b(chmod|cksum|ls|mkdir|echo|exit|if|then|fi)\b' | sort -u | tr '\n' ' ')" "chmod cksum echo exit fi if ls mkdir then "
eq "script syntax" "$(bash -n "$SUT" && echo ok)" ok

echo "AR1_MIN_TESTS checks=$checks failed=$failed"
[ $failed -eq 0 ]
