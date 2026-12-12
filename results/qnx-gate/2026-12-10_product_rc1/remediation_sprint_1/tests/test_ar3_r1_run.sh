#!/bin/bash
# HOST-ONLY end-to-end test of the AR-3 R1 chain: ar3_r1_run.sh (host side) -> ssh -> probe_remote.sh v2 (guest side) -> scp.
# No guest is contacted: the pinned ssh / scp are fakes that run the guest command text locally inside a sandbox where
# /tmp/tf-blocker is rewritten to a temp directory, `pidin`, `on`, `sleep` and the probe are fakes (the pidin listing is the
# REAL historical guest listing plus the wrapper's own command line, i.e. the exact situation that broke v1).
# The scripts under test run from COPIES in which only the PINNED CONSTANTS block (runner) or the BASE/DEVTF lines (wrapper)
# differ; both are verified.  Shows host-side logic only; it is NOT target validation.
# usage: TEST_SH=/bin/dash bash test_ar3_r1_run.sh      prints: AR3_R1_TESTS checks=N failed=M skipped=K
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
RUN="${RUN_SUT:-$HERE/../scripts/ar3_r1_run.sh}"; DEPS="$HERE/../scripts/deploy_ar1_min_v2.sh"; WRAP="$HERE/../scripts/target/probe_remote.sh"
FX="$HERE/fixtures"; TEST_SH="${TEST_SH:-/bin/sh}"
T=$(mktemp -d /tmp/r1test.XXXXXX) || exit 9
trap 'rm -rf "$T"' EXIT
checks=0; failed=0; skipped=0
ok()   { checks=$((checks+1)); }
bad()  { checks=$((checks+1)); failed=$((failed+1)); echo "FAIL: $1"; }
eq()   { if [ "$2" = "$3" ]; then ok; else bad "$1 (got '$2' want '$3')"; fi; }
has()  { if printf '%s' "$2" | grep -qF -- "$3"; then ok; else bad "$1 (missing '$3')"; fi; }
hasnt(){ if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1 (unexpected '$3')"; else ok; fi; }
skip() { skipped=$((skipped+1)); echo "SKIPPED: $1"; }
command -v openssl >/dev/null 2>&1 || { echo "no host openssl: cannot run the chain test (the guest precheck uses openssl)"; echo "AR3_R1_TESTS checks=0 failed=0 skipped=1"; exit 0; }
TIMEOUT_BIN=$(command -v timeout)
sha() { sha256sum < "$1" | awk '{print $1}'; }

S="$T/g"; B="$T/bin"; mkdir -p "$S" "$B" "$T/keys" "$T/calls" "$T/w"
printf 'Host tf-qnx\n  HostName 127.0.0.1\n' > "$T/keys/ssh_config"; printf '[127.0.0.1]:2222 ssh-ed25519 AAAAFAKE\n' > "$T/keys/known_hosts"
SSHC_SHA=$(sha "$T/keys/ssh_config"); KH_SHA=$(sha "$T/keys/known_hosts")
# the simulated guest needs an openssl that echoes POSIX paths unchanged (a native Windows openssl rewrites /tmp/...): otherwise SKIP, never pass
probe_f="$T/keys/ssh_config"
openssl dgst -sha256 "$probe_f" 2>/dev/null | grep -qF "($probe_f)= " || { echo "SKIPPED: host openssl rewrites paths (native Windows build); run this test in WSL/Linux"; echo "AR3_R1_TESTS checks=0 failed=0 skipped=1"; exit 0; }
HOST_UNAME=$(uname -a); GUEST_BOOT="Dec 09 17:28:17 UTC 2026"
export FAKE_T="$T" FAKE_FX="$FX" FAKE_S="$S" FAKE_BOOT="$GUEST_BOOT"

# ---- fake guest tools
printf '#!/bin/sh\nexec %s "$@"\n' "$TEST_SH" > "$B/sh"
cat > "$B/pidin" <<'EOF'
#!/bin/sh
if [ "${1:-}" = info ]; then printf 'CPU:X86_64 Release:8.0.0  FreeMem:860MB/1023MB BootTime:%s\nProcessor1: 524974 Intel 686 F6M140S1 2416MHz FPU \n' "${FAKE_BOOT_NOW:-$FAKE_BOOT}"; exit 0; fi
[ "${1:-}" = ar ] || exit 9
n=$(cat "$FAKE_T/ar_count" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$FAKE_T/ar_count"
set -- $FAKE_AR_SEQ; i=1; beh=$1
while [ $i -lt $n ] && [ $# -gt 1 ]; do shift; i=$((i + 1)); beh=$1; done
case "$beh" in
  file:*) cat "$FAKE_FX/${beh#file:}" ;;
  dyn) cat "$FAKE_FX/real_busy_rep1_procs_before.txt"
       for f in "$FAKE_S"/out/*/*.probe_pid; do [ -f "$f" ] || continue; read p tool < "$f"; kill -0 "$p" 2>/dev/null && printf '%8s %s --label x \n' "$p" "/tmp/tf-blocker/$tool"; done; exit 0 ;;
  fail) exit 1 ;;
esac
EOF
cat > "$B/on" <<'EOF'
#!/bin/sh
[ "${FAKE_ON:-ok}" = missing ] && { echo "on: not found" >&2; exit 127; }
[ "${1:-}" = -p ] && shift 2
exec "$@"
EOF
cat > "$B/sleep" <<'EOF'
#!/bin/sh
if [ "$1" = 5 ]; then exec /bin/sleep 0.1; fi
exec /bin/sleep 0.2
EOF
cat > "$S/timer_probe2" <<'EOF'
#!/bin/sh
echo "# fake probe args=$*"
case "${FAKE_PROBE:-ok}" in
  ok) echo "S mono_pulse_1000us 0 1000000 1 2 1 -1 OK_0"; echo "D mono_pulse_1000us_lateness_receipt_minus_target n=1 min=1 p50=1 p95=1 p99=1 max=1 missed=0"; echo "# EXIT_STATUS=0"; exit 0 ;;
  missed) echo "S mono_pulse_1000us 0 1000000 1 2 1 -1 MISSED"; echo "D x n=0 missed=1"; echo "# EXIT_STATUS=0"; exit 0 ;;
  hang) i=0; while [ $i -lt 400 ]; do /bin/sleep 0.05; i=$((i + 1)); done; exit 0 ;;
  fail) exit 3 ;;
esac
EOF
chmod +x "$B"/* "$S/timer_probe2"
# wrapper sandbox copy (only BASE and DEVTF differ)
sed -e "s#^BASE=/tmp/tf-blocker\$#BASE=$S#" -e "s#^DEVTF=/dev/timefence\$#DEVTF=$T/no_dev_timefence#" "$WRAP" > "$S/probe_remote.sh"
eq "wrapper copy differs only in BASE and DEVTF" "$(diff <(grep -vE '^(BASE|DEVTF)=' "$WRAP") <(grep -vE '^(BASE|DEVTF)=' "$S/probe_remote.sh") >/dev/null && echo same)" same

# ---- fake ssh / scp: run the guest text locally with /tmp/tf-blocker -> $S
cat > "$B/fssh" <<'EOF'
#!/bin/bash
[ "${1:-}" = -V ] && { echo fake; exit 0; }
n=$(cat "$FAKE_T/ncalls" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$FAKE_T/ncalls"
{ printf 'ssh\0'; printf '%s\0' "$@"; } > "$FAKE_T/calls/$(printf %03d $n).argv"
cmd="${!#}"; cmd="${cmd//\/tmp\/tf-blocker/$FAKE_S}"
case "$cmd" in
  *"R1_UNAME"*) cd "$FAKE_T/w" && PATH="$FAKE_T/bin:$PATH" bash -c "$cmd"; exit $? ;;
  "sh "*probe_remote.sh*)
     [ -n "${FAKE_SSH_FAIL_P2:-}" ] && { echo "ssh: connection lost" >&2; exit 255; }
     cd "$FAKE_T/w" && PATH="$FAKE_T/bin:$PATH" bash -c "$cmd"; exit $? ;;
esac
echo "fake ssh: unexpected command" >&2; exit 99
EOF
cat > "$B/fscp" <<'EOF'
#!/bin/bash
n=$(cat "$FAKE_T/ncalls" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$FAKE_T/ncalls"
{ printf 'scp\0'; printf '%s\0' "$@"; } > "$FAKE_T/calls/$(printf %03d $n).argv"
src="${@: -2:1}"; src="${src#tf-qnx:}"; src="${src//\/tmp\/tf-blocker/$FAKE_S}"
[ -n "${FAKE_SCP_FAIL:-}" ] && exit 1
case "$src" in "$FAKE_S"/out/*/\*) ;; *) echo "fake scp: unexpected source $src" >&2; exit 98 ;; esac
cp "${src%\*}"* . 2>/dev/null || exit 1
EOF
chmod +x "$B/fssh" "$B/fscp"

# ---- transformed runner copy (only the PINNED block differs)
PR_SHA=$(sha "$S/probe_remote.sh"); TP2_SHA=$(sha "$S/timer_probe2")
blk() { cat <<EOF
PIN_SSH=$B/fssh
PIN_SCP=$B/fscp
PIN_TIMEOUT=$TIMEOUT_BIN
PIN_SSHC=$T/keys/ssh_config
PIN_SSHC_SHA256=$SSHC_SHA
PIN_KNOWN_HOSTS=$T/keys/known_hosts
PIN_KNOWN_HOSTS_SHA256=$KH_SHA
PIN_ALIAS=tf-qnx
PIN_HOST=127.0.0.1
PIN_PORT=2222
PIN_USER=root
PIN_GDIR=$S
PIN_SHA_TP2=$TP2_SHA
PIN_SHA_PR=$PR_SHA
PIN_R1_LIMIT=120
PIN_DEPLOY_MAX_AGE_S=86400
EOF
}
mkdir -p "$T/r"; awk -v b="$(blk)" '/^# ===== BEGIN PINNED CONSTANTS/{print; print b; skip=1; next} /^# ===== END PINNED CONSTANTS/{skip=0} !skip{print}' "$RUN" > "$T/r/ar3_r1_run.sh"; chmod +x "$T/r/ar3_r1_run.sh"
R="$T/r/ar3_r1_run.sh"
nonblock() { sed '/^# ===== BEGIN PINNED CONSTANTS/,/^# ===== END PINNED CONSTANTS/d' "$1"; }
eq "runner copy differs only inside the PINNED block" "$(diff <(nonblock "$RUN") <(nonblock "$R") >/dev/null && echo same)" same
eq "syntax runner" "$(bash -n "$RUN" 2>&1 && echo ok)" ok
for k in PIN_SSH PIN_SCP PIN_TIMEOUT PIN_SSHC PIN_SSHC_SHA256 PIN_KNOWN_HOSTS PIN_KNOWN_HOSTS_SHA256 PIN_ALIAS PIN_HOST PIN_PORT PIN_USER PIN_GDIR PIN_SHA_TP2 PIN_SHA_PR; do
  eq "same pin $k in runner and deploy" "$(grep "^$k=" "$RUN")" "$(grep "^$k=" "$DEPS")"
done
eq "runner pins the v2 wrapper hash" "$(sed -n 's/^PIN_SHA_PR=//p' "$RUN")" "$(sha "$WRAP")"
eq "R1 constants: tool/args are literals" "$(grep -c '^R1_TOOL=timer_probe2$' "$RUN"):$(grep -c '^R1_ARGS="--probe mono --load idle"$' "$RUN")" "1:1"
hasnt "runner has no spin/cpu probe option" "$(grep -vE '^[[:space:]]*#' "$RUN")" "load spin"
hasnt "runner has no cpu-xproc option" "$(grep -vE '^[[:space:]]*#' "$RUN")" "cpu-xproc"

# ---- AR-1-min evidence fixture (what deploy_ar1_min_v2.sh --execute writes)
mkdep() { # DIR [mutation]
  local d=$1 m=${2:-none}; mkdir -p "$d"
  { echo "AR-1 MINIMAL deployment v2 plan"
    echo "target (pinned, not configurable): alias tf-qnx -> 127.0.0.1:2222 user root"
    echo "host files (sha256 equals the pinned value):"
    echo "  $TP2_SHA  timer_probe2     (cksum 1 2)   from /x"
    echo "  $PR_SHA  probe_remote.sh  (cksum 3 4)   from /y"
    echo
    echo "[step 1 rc=0]"; echo "AR1_UNAME=$HOST_UNAME"; echo "AR1_BOOT=$GUEST_BOOT"; echo AR1_MKDIR_OK
    [ "$m" = nodeploy ] && echo "DEPLOY FAILED" || echo "DEPLOY OK"; } > "$d/deploy.txt"
  case "$m" in
    wrongtarget) sed -i 's/alias tf-qnx -> 127.0.0.1:2222/alias tf-qnx-diag-recovery -> 127.0.0.1:2222/' "$d/deploy.txt" ;;
    wronghash) sed -i "s/$PR_SHA/0000000000000000000000000000000000000000000000000000000000000000/" "$d/deploy.txt" ;;
    nouname) sed -i '/^AR1_UNAME=/d' "$d/deploy.txt" ;;
    old) touch -d '3 days ago' "$d/deploy.txt" ;;
  esac
  ( cd "$d" && sha256sum deploy.txt > SHA256SUMS )
  [ "$m" = tamper ] && echo "x" >> "$d/deploy.txt"
  return 0
}
DEPOK="$T/dep_ok"; mkdep "$DEPOK"
reset() { rm -rf "$T/calls" "$S/out" "$T/dest" "$T/no_dev_timefence"; mkdir -p "$T/calls"; echo 0 > "$T/ncalls"; rm -f "$T/ar_count"
  rm -f "$S/extra" "$S/c4_matrix"; cp "$T/pr_pristine" "$S/probe_remote.sh" 2>/dev/null; cp "$T/probe_pristine" "$S/timer_probe2" 2>/dev/null; chmod +x "$S/timer_probe2" "$S/probe_remote.sh" 2>/dev/null
  unset FAKE_ON FAKE_PROBE FAKE_BOOT_NOW FAKE_SSH_FAIL_P2 FAKE_SCP_FAIL
  export FAKE_AR_SEQ="file:synth_wrapper_self.txt"; }
cp "$S/probe_remote.sh" "$T/pr_pristine"; cp "$S/timer_probe2" "$T/probe_pristine"
LAB=p2a_mono_idle_20261211_090000
ncalls() { cat "$T/ncalls"; }
argv_of() { tr '\0' '\n' < "$T/calls/$(printf %03d "$1").argv"; }
runr() { RC=0; OUT=$(cd "$T" && env "$@" 2>&1) || RC=$?; }
ARGS=(--deploy-evidence "$DEPOK" --label "$LAB" --dest-dir "$T/dest")

# ============ A. dry-run
reset; runr "$R" --dry-run "${ARGS[@]}"
eq "A1 dry-run rc" $RC 0; eq "A1 no ssh/scp call" "$(ncalls)" 0; has "A1 R1 only / not discriminating" "$OUT" "NOT a discriminating experiment"
has "A1 label shown" "$OUT" "label (unique): $LAB"; has "A1 fixed params" "$OUT" "tool timer_probe2, limit 120 s, arguments: --probe mono --load idle"
has "A1 bounds" "$OUT" "watchdog fires at 130 s"; has "A1 host timeout 180" "$OUT" "host ssh timeout 180 s"; has "A1 cleanup not run" "$OUT" "NOT run"
has "A1 deploy evidence verified" "$OUT" "AR-1-min evidence: VERIFIED"; has "A1 pinned identity" "$OUT" "alias tf-qnx -> 127.0.0.1:2222 user root"
absent_dest() { [ -e "$T/dest" ] && bad "$1 (dest dir created)" || ok; }; absent_dest "A1 dry-run creates nothing"

# ============ B. end-to-end success, with the wrapper's own command line in the process listing (the v1 defect)
reset; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"
[ "$RC" -ne 0 ] && printf '   [runner output tail]\n%s\n' "$(printf '%s\n' "$OUT" | tail -15)"
eq "B1 execute rc" $RC 0; has "B1 verdict OK" "$(cat "$T/dest/host_driver.txt")" "verdict=OK"; eq "B1 three calls (precheck, run, collect)" "$(ncalls)" 3
eq "B1 call kinds" "$(for i in 1 2 3; do argv_of $i | head -1; done | tr '\n' ' ')" "ssh ssh scp "
P2ARG=$(argv_of 2 | tail -1)
eq "B1 wrapper command" "$P2ARG" "sh $S/probe_remote.sh timer_probe2 $LAB 120 $S/out/$LAB --probe mono --load idle"
for i in 1 2 3; do a=$(argv_of $i | tr '\n' ' '); has "B1 call $i HostName" "$a" "HostName=127.0.0.1"; has "B1 call $i Port" "$a" "Port=2222"; has "B1 call $i User" "$a" "User=root"; has "B1 call $i strict" "$a" "StrictHostKeyChecking=yes"; done
eq "B1 status first line" "$(head -1 "$T/dest/$LAB.status")" "exit_code=0"
hasnt "B1 no STALE with the wrapper in the listing" "$(cat "$T/dest/$LAB.status")" "STALE"
has "B1 scan_before OK" "$(cat "$T/dest/$LAB.scan.txt")" "scan_before STATUS=OK PROBES=- TF=- UNIDENT=-"
has "B1 raw end marker" "$(cat "$T/dest/$LAB.raw.txt")" "# EXIT_STATUS=0"; has "B1 probe args" "$(cat "$T/dest/$LAB.raw.txt")" "args=--label $LAB --limit 120 --probe mono --load idle"
has "B1 polls 26" "$(cat "$T/dest/$LAB.pids.txt")" "polls=26"
eq "B1 SHA256SUMS verifies" "$(cd "$T/dest" && sha256sum -c SHA256SUMS >/dev/null 2>&1 && echo ok)" ok
has "B1 plan saved" "$(cat "$T/dest/plan.txt")" "AR-3 R1 plan"
G1="$(argv_of 1 | tail -1)"; for w in "rm " "kill" "slay" "mkdir" "touch" "reboot" "timefenced"; do hasnt "B1 precheck has no '$w'" "$G1" "$w"; done

# ============ C. gates
reset; runr "$R" --execute "${ARGS[@]}"; eq "C1 no approval" $RC 30; eq "C1 no calls" "$(ncalls)" 0
reset; runr AR3_R1_APPROVED=wrong "$R" --execute "${ARGS[@]}"; eq "C2 wrong approval" $RC 30
reset; runr AR3_R1_APPROVED=AR-3-R2 "$R" --execute "${ARGS[@]}"; eq "C2b R2 approval phrase is not accepted" $RC 30
reset; mkdir "$T/dest"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; eq "C3 existing dest refused" $RC 31; eq "C3 no calls" "$(ncalls)" 0
for e in TF_GUEST=evil AR1_SHA_PROBE_REMOTE=1 AR3_FOO=1 XP1_X=1; do reset; runr "$e" AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; eq "C4 $e refused" $RC 12; eq "C4 $e no calls" "$(ncalls)" 0; done
for l in p2a_mono_spin_20261211_090000 p1_cpu_xproc_spin_20261211_090000 p2a_mono_idle p2a_mono_idle_2026 "p2a_mono_idle_20261211_090000;x"; do
  reset; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute --deploy-evidence "$DEPOK" --label "$l" --dest-dir "$T/dest"; eq "C5 label '$l' refused (R1 only)" $RC 9; eq "C5 no calls" "$(ncalls)" 0
done
reset; runr "$R" --execute --deploy-evidence "$DEPOK" --label "$LAB" --dest-dir "$T/dest" --load spin; eq "C6 no way to pass a load" $RC 9
reset; runr "$R" --dry-run --deploy-evidence "$DEPOK" --label "$LAB" --dest-dir "$T/dest" -- --probe cpu-xproc --load spin; eq "C6b extra tool arguments refused" $RC 9
for m in nodeploy wrongtarget wronghash nouname old tamper; do
  reset; mkdep "$T/dep_$m" "$m"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute --deploy-evidence "$T/dep_$m" --label "$LAB" --dest-dir "$T/dest"; eq "C7 deploy evidence '$m' refused" $RC 13; eq "C7 '$m' no calls" "$(ncalls)" 0
done
reset; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute --deploy-evidence "$T/none" --label "$LAB" --dest-dir "$T/dest"; eq "C8 missing deploy evidence" $RC 13

# ============ D. guest precheck refusals (the wrapper must never start)
precheck_refused() { eq "D $1: verdict ANOMALY" "$(grep -c '^verdict=ANOMALY' "$T/dest/host_driver.txt")" 1; eq "D $1: exit 1" $RC 1; eq "D $1: only the precheck ran" "$(ncalls)" 1; [ -e "$S/out/$LAB" ] && bad "D $1: wrapper started" || ok; }
reset; export FAKE_BOOT_NOW="Dec 11 01:00:00 UTC 2026"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; precheck_refused "BootTime differs"; has "D boot message" "$(cat "$T/dest/host_driver.txt")" "BootTime differs"
reset; echo tampered >> "$S/timer_probe2"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; precheck_refused "guest timer_probe2 hash differs"
reset; echo junk > "$S/extra"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; precheck_refused "unexpected extra file"; has "D extra message" "$(cat "$T/dest/host_driver.txt")" "unexpected file 'extra'"
reset; mkdir -p "$S/out/$LAB"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; eq "D label exists: exit 1" $RC 1; eq "D label exists: only precheck" "$(ncalls)" 1
reset; echo junk > "$S/probe_remote.sh"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; precheck_refused "guest probe_remote.sh hash differs"; cp "$T/pr_pristine" "$S/probe_remote.sh"

# ============ E. run-time anomalies are visible (never reported OK)
anom() { [ -n "${DEBUG_R1:-}" ] && printf "   [%s] %s\n" "$1" "$(grep -E "^(verdict|ssh_rc|scp_rc)" "$T/dest/host_driver.txt" | tr "\n" " ")"; eq "E $1: exit 1" $RC 1; eq "E $1: verdict ANOMALY" "$(grep -c '^verdict=ANOMALY' "$T/dest/host_driver.txt")" 1; }
reset; export FAKE_PROBE=fail; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "tool exit 3"; has "E tool exit status shown" "$(cat "$T/dest/host_driver.txt")" "exit_code=3"
reset; export FAKE_PROBE=hang FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt dyn file:real_busy_rep1_procs_before.txt"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"
anom "hung probe killed by the watchdog"; has "E WATCHDOG_FIRED reported" "$(cat "$T/dest/host_driver.txt")" "WATCHDOG_FIRED"
reset; export FAKE_PROBE=missed; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "missed sample"; has "E missed reported" "$(cat "$T/dest/host_driver.txt")" "missed_samples=1"
reset; export FAKE_ON=missing; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "watchdog cannot start"
has "E WATCHDOG_START_FAILED visible" "$(cat "$T/dest/host_driver.txt")" "WATCHDOG_START_FAILED"; [ -e "$T/dest/$LAB.raw.txt" ] && bad "E probe must not have started" || ok
reset; export FAKE_AR_SEQ="file:synth_probe_running.txt"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "stale probe"; has "E stale reported" "$(cat "$T/dest/host_driver.txt")" "STALE_PROBE_PROCESS"
reset; export FAKE_AR_SEQ="file:synth_no_header.txt"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "unusable listing"; has "E unusable reported" "$(cat "$T/dest/host_driver.txt")" "PROCESS_LISTING_UNUSABLE"
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt file:synth_probe_running.txt"; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "leftover probe after the run"; has "E cleanup fail reported" "$(cat "$T/dest/host_driver.txt")" "CLEANUP_FAIL_probe_process_alive"
reset; export FAKE_SSH_FAIL_P2=1; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "ssh failure during the run"; has "E ssh rc recorded" "$(cat "$T/dest/host_driver.txt")" "ssh_rc=255"
reset; export FAKE_SCP_FAIL=1; runr AR3_R1_APPROVED=AR-3-R1 "$R" --execute "${ARGS[@]}"; anom "scp failure"; has "E scp rc recorded" "$(cat "$T/dest/host_driver.txt")" "scp_rc=1"

echo "AR3_R1_TESTS checks=$checks failed=$failed skipped=$skipped"
[ "$failed" -eq 0 ]
