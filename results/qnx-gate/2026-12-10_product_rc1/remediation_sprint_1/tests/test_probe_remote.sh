#!/bin/bash
# HOST-ONLY tests of probe_remote.sh v2 (remediation sprint 1).  Never contacts a guest; never runs a real probe.
# The wrapper is run from a sandbox copy in which ONLY the line "BASE=/tmp/tf-blocker" is replaced (verified below),
# with fake pidin / on / sleep / probe binaries first on PATH.  Synthetic listings are derived from the real guest
# listing (see make_fixtures.sh).  These tests show host-side logic only; they are NOT target validation.
# usage: TEST_SH=/bin/dash TEST_AWK=mawk bash test_probe_remote.sh     (PR_SUT=<other wrapper> for mutation runs)
# prints: PROBE_REMOTE_TESTS sh=<..> awk=<..> checks=N failed=M
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="${PR_SUT:-$HERE/../../blocker_resolution/prepared/target_scripts/probe_remote.sh}"
V2="$HERE/../scripts/target/probe_remote.sh"
FX="$HERE/fixtures"
TEST_SH="${TEST_SH:-/bin/sh}"; TEST_AWK="${TEST_AWK:-awk}"
T=$(mktemp -d /tmp/prtest.XXXXXX) || exit 9
trap 'rm -rf "$T"' EXIT
checks=0; failed=0
ok()   { checks=$((checks+1)); }
bad()  { checks=$((checks+1)); failed=$((failed+1)); echo "FAIL: $1"
         [ -n "${PFX:-}" ] && echo "   [status: $(tr '\n' '|' < "$PFX.status" 2>/dev/null)] [ar_log: $(tr '\n' '|' < "$T/ar_log" 2>/dev/null)] [out: $(head -c 300 "$T/last.out" 2>/dev/null | tr '\n' '|')]"; }
eq()   { if [ "$2" = "$3" ]; then ok; else bad "$1 (got '$2' want '$3')"; fi; }
has()  { if printf '%s' "$2" | grep -qF -- "$3"; then ok; else bad "$1 (missing '$3')"; fi; }
hasnt(){ if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1 (unexpected '$3')"; else ok; fi; }
exists(){ if [ -e "$2" ]; then ok; else bad "$1 (missing file $2)"; fi; }
absent(){ if [ -e "$2" ]; then bad "$1 (unexpected file $2)"; else ok; fi; }

B="$T/bin"; S="$T/tfb"; mkdir -p "$B" "$S" "$T/w"
export FAKE_T="$T" FAKE_FX="$FX"

# ---- shims and fakes
printf '#!/bin/sh\nexec %s "$@"\n' "$TEST_SH" > "$B/sh"
printf '#!/bin/sh\nexec %s "$@"\n' "$TEST_AWK" > "$B/awk"
cat > "$B/pidin" <<'EOF'
#!/bin/sh
if [ "${1:-}" = info ]; then
  printf 'CPU:X86_64 Release:8.0.0  FreeMem:860MB/1023MB BootTime:Dec 09 17:28:17 UTC 2026\nProcessor1: 524974 Intel 686 F6M140S1 2416MHz FPU \n'; exit 0
fi
[ "${1:-}" = ar ] || { echo "fake pidin: unsupported $*" >&2; exit 9; }
n=$(cat "$FAKE_T/ar_count" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$FAKE_T/ar_count"
set -- $FAKE_AR_SEQ; i=1; beh=$1
while [ $i -lt $n ] && [ $# -gt 1 ]; do shift; i=$((i + 1)); beh=$1; done
echo "$n $beh" >> "$FAKE_T/ar_log"
dynlist() { # $1 = argv0 to report for a live recorded probe pid
  cat "$FAKE_FX/real_busy_rep1_procs_before.txt"
  for f in "$FAKE_T"/tfb/out/*/*.probe_pid; do
    [ -f "$f" ] || continue
    read p tool < "$f"
    kill -0 "$p" 2>/dev/null && printf '%8s %s --label x \n' "$p" "${1:-/tmp/tf-blocker/$tool}"
  done
  return 0
}
case "$beh" in
  file:*) cat "$FAKE_FX/${beh#file:}" ;;
  fail) echo "pidin: fake failure" >&2; exit 1 ;;
  dyn) dynlist ;;
  impostor) dynlist /bin/ksh ;;
  *) echo "fake pidin: bad behaviour $beh" >&2; exit 9 ;;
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
# FAKE_SLEEP_FAIL_ON=<arg>: that sleep always fails.  FAKE_SLEEP5_FAIL_NTH=<n>: the n-th (and later) "sleep 5" fails.
[ -n "${FAKE_SLEEP_FAIL_ON:-}" ] && [ "$1" = "$FAKE_SLEEP_FAIL_ON" ] && exit 1
if [ "$1" = 5 ]; then
  if [ -n "${FAKE_SLEEP5_FAIL_NTH:-}" ]; then
    c=$(cat "$FAKE_T/s5_count" 2>/dev/null || echo 0); c=$((c + 1)); echo "$c" > "$FAKE_T/s5_count"
    [ "$c" -ge "$FAKE_SLEEP5_FAIL_NTH" ] && exit 1
  fi
  exec /bin/sleep "${FAKE_SLEEP5:-0.1}"
fi
# "sleep 1" is modelled as 0.2 s so the wrapper's 5 x sleep 1 ready-wait keeps a realistic 1 s budget
exec /bin/sleep 0.2
EOF
for tool in timer_probe2 c4_matrix; do
cat > "$S/$tool" <<'EOF'
#!/bin/sh
echo "# fake probe args=$*"
case "${FAKE_PROBE:-ok}" in
  ok) echo "S mono_pulse_1000us 0 1000000 1 2 1 -1 OK_0"; echo "D mono_pulse_1000us_lateness_receipt_minus_target n=1 min=1 p50=1 p95=1 p99=1 max=1 missed=0"; echo "# EXIT_STATUS=0"; exit 0 ;;
  hang) i=0; while [ $i -lt 400 ]; do /bin/sleep 0.05; i=$((i + 1)); done; exit 0 ;;
  short) /bin/sleep 1.5; echo "# EXIT_STATUS=0"; exit 0 ;;
  fail) exit 3 ;;
esac
EOF
done
chmod +x "$B"/* "$S/timer_probe2" "$S/c4_matrix"

# ---- sandbox copy: only the BASE line may differ
sed -e "s#^BASE=/tmp/tf-blocker\$#BASE=$S#" -e "s#^DEVTF=/dev/timefence\$#DEVTF=$T/no_such_dev_timefence#" "$SUT" > "$S/probe_remote.sh"
eq "sandbox copy differs only in BASE and DEVTF" "$(diff <(grep -vE '^(BASE|DEVTF)=' "$SUT") <(grep -vE '^(BASE|DEVTF)=' "$S/probe_remote.sh") >/dev/null && echo same)" same
eq "exactly one BASE line in SUT" "$(grep -c '^BASE=/tmp/tf-blocker$' "$SUT")" 1
eq "exactly one DEVTF line in SUT" "$(grep -c "^DEVTF=/dev/timefence\$" "$SUT")" 1
eq "syntax ($TEST_SH -n)" "$("$TEST_SH" -n "$SUT" 2>&1 && echo ok)" ok
if [ -z "${PR_SUT:-}" ]; then
  eq "deployed wrapper matches remediation wrapper" "$(cmp -s "$SUT" "$V2" && echo same)" same
fi
sed -n '/^field() {$/,/^}/p' "$SUT" > "$T/field.sh"
field_value=$(PATH="$B:$PATH" "$TEST_SH" -c ". '$T/field.sh'; field 'STATUS=OK PROBES=- TF=- UNIDENT=-' PROBES")
eq "field extracts PROBES value" "$field_value" "-"
field_value=$(PATH="$B:$PATH" "$TEST_SH" -c ". '$T/field.sh'; field 'STATUS=OK PROBES=- TF=123:timefenced UNIDENT=-' TF")
eq "field extracts TF value" "$field_value" "123:timefenced"

reset() { unset FAKE_ON FAKE_SLEEP_FAIL_ON FAKE_SLEEP5_FAIL_NTH FAKE_PROBE; rm -f "$T/s5_count"; export FAKE_AR_SEQ="file:synth_wrapper_self.txt"; rm -f "$T/ar_count" "$T/ar_log"; }
run_w() { (cd "$T/w" && PATH="$B:$PATH" "$TEST_SH" "$S/probe_remote.sh" "$@" > "$T/last.out" 2>&1); RC=$?; }
L=0; nl() { L=$((L + 1)); LAB="t${L}_lab"; OUTD="$S/out/$LAB"; PFX="$OUTD/$LAB"; }
st() { cat "$PFX.status" 2>/dev/null; }

# ---- A. scanner unit tests on every fixture (exact output)
sed -n '/^pscan() {$/,/^}$/p' "$SUT" > "$T/pscan.sh"
has "pscan extracted" "$(cat "$T/pscan.sh")" "awk '"
while IFS='|' read -r fx want; do
  case "$fx" in '#'*|'') continue ;; esac
  got=$(PATH="$B:$PATH" "$TEST_SH" -c ". '$T/pscan.sh'; pscan < '$FX/$fx'")
  eq "pscan $fx" "$got" "$want"
done < "$FX/EXPECTED_PSCAN.txt"
eq "pscan on missing input file is EMPTY" "$(PATH="$B:$PATH" "$TEST_SH" -c ". '$T/pscan.sh'; pscan < /dev/null")" "STATUS=EMPTY PROBES=- TF=- UNIDENT=-"

# ---- B. whole-wrapper behaviour
# B1 the self-match regression: wrapper's own command line (with timer_probe2 in its arguments) is in the listing
reset; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B1 rc (self line is not stale)" $RC 0
has "B1 status exit_code" "$(st)" "exit_code=0"
hasnt "B1 no STALE" "$(st)" "STALE"
has "B1 raw end marker" "$(cat "$PFX.raw.txt")" "# EXIT_STATUS=0"
has "B1 probe got wrapper args" "$(cat "$PFX.raw.txt")" "args=--label $LAB --limit 20 --probe mono --load idle"
has "B1 polls for limit 20" "$(cat "$PFX.pids.txt")" "polls=6"
has "B1 scan before recorded" "$(cat "$PFX.scan.txt")" "scan_before STATUS=OK PROBES=- TF=- UNIDENT=-"
has "B1 scan after recorded" "$(cat "$PFX.scan.txt")" "scan_after STATUS=OK"
eq "B1 exact file set" "$(cd "$OUTD" && ls | tr '\n' ' ')" "$LAB.identity.txt $LAB.pids.txt $LAB.probe_pid $LAB.procs_after.txt $LAB.procs_before.txt $LAB.raw.txt $LAB.scan.txt $LAB.status $LAB.stderr.txt $LAB.watchdog_out.txt $LAB.wd_ready "
has "B1 identity marks v2" "$(cat "$PFX.identity.txt")" "wrapper=probe_remote.sh v2"
has "B1 probe_pid names tool" "$(cat "$PFX.probe_pid")" " timer_probe2"
absent "B1 stop file removed" "$PFX.wdstop"
absent "B1 watchdog did not fire" "$PFX.watchdog_fired"
reset; nl; run_w timer_probe2 "$LAB" 120 "$OUTD" --probe mono --load idle
eq "B2 rc limit 120" $RC 0; has "B2 polls for limit 120 (26 x 5 s = 130 s)" "$(cat "$PFX.pids.txt")" "polls=26"
reset; nl; run_w c4_matrix "$LAB" 20 "$OUTD"
eq "B2c c4_matrix rc" $RC 0; has "B2c c4 args (no --label)" "$(cat "$PFX.raw.txt")" "args=--limit 20"

# B3-B6 stale probe / TimeFence detection before start
reset; export FAKE_AR_SEQ="file:synth_probe_running.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B3 probe running rc" $RC 4; eq "B3 status" "$(st)" "STALE_PROBE_PROCESS 48590001:timer_probe2"
absent "B3 probe not started" "$PFX.raw.txt"; absent "B3 no probe_pid" "$PFX.probe_pid"; absent "B3 no watchdog" "$PFX.wd_ready"
reset; export FAKE_AR_SEQ="file:synth_multiple.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B4 multiple rc" $RC 4; eq "B4 status lists all" "$(st)" "STALE_PROBE_PROCESS 48610001:timer_probe2,48610002:timer_probe2,48610003:c4_matrix,48610004:timer_probe2"
reset; export FAKE_AR_SEQ="file:synth_similar_text.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B5 similar text is not a probe rc" $RC 0
reset; export FAKE_AR_SEQ="file:synth_timefence_present.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B6 timefence rc" $RC 5; eq "B6 status" "$(st)" "TIMEFENCE_PROCESS_PRESENT 48620001:timefenced,48620002:tf_hog"; absent "B6 probe not started" "$PFX.raw.txt"
reset; export FAKE_AR_SEQ="file:synth_crlf.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B6c CRLF listing accepted" $RC 0
# B20 a /dev/timefence node (here: a regular file standing in for it) makes the run refuse before any watchdog or probe
reset; : > "$T/no_such_dev_timefence"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B20 /dev/timefence present rc" $RC 5; eq "B20 status" "$(st)" "DEV_TIMEFENCE_PRESENT"; absent "B20 probe not started" "$PFX.raw.txt"; absent "B20 no watchdog" "$PFX.wd_ready"
rm -f "$T/no_such_dev_timefence"

# B7-B8 unusable listings fail closed (no watchdog, no probe)
for fx in synth_no_header synth_garbage_line synth_no_pid1 synth_dup_pid synth_pid_no_args synth_empty synth_header_only; do
  reset; export FAKE_AR_SEQ="file:$fx.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
  eq "B7 $fx rc" $RC 6; has "B7 $fx status" "$(st)" "PROCESS_LISTING_UNUSABLE STATUS="
  absent "B7 $fx probe not started" "$PFX.raw.txt"; absent "B7 $fx no watchdog" "$PFX.wd_ready"
done
reset; export FAKE_AR_SEQ="fail"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B8 pidin failure rc" $RC 6; has "B8 status" "$(st)" "PROCESS_LISTING_UNUSABLE STATUS=PIDIN_FAILED_rc1"; absent "B8 probe not started" "$PFX.raw.txt"

# B9 watchdog start failure is fatal BEFORE the probe starts
reset; export FAKE_ON=missing; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B9 watchdog start failure rc" $RC 7; has "B9 status" "$(st)" "WATCHDOG_START_FAILED"; has "B9 cause captured" "$(st)" "on: not found"
absent "B9 probe never started" "$PFX.raw.txt"; absent "B9 no probe_pid" "$PFX.probe_pid"
reset; export FAKE_SLEEP_FAIL_ON=1; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B9b watchdog whose sleep fails never becomes ready" $RC 7; absent "B9b probe never started" "$PFX.raw.txt"

# B10 watchdog fires on a hung probe, after verifying identity
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt dyn file:real_busy_rep1_procs_before.txt" FAKE_PROBE=hang
nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
pp=$(cut -d' ' -f1 "$PFX.probe_pid" 2>/dev/null)
eq "B10 killed probe exit" "$(head -1 "$PFX.status" 2>/dev/null)" "exit_code=137"
has "B10 fired with verified identity" "$(st)" "WATCHDOG_FIRED fired pid=$pp tool=timer_probe2"
exists "B10 watchdog listing kept" "$PFX.wd_procs.txt"
# B11 PID reuse simulation: the recorded PID is listed, but argv[0] is another program -> nothing is signalled
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt impostor file:real_busy_rep1_procs_before.txt" FAKE_PROBE=short
nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B11 impostor: probe not killed" "$(head -1 "$PFX.status")" "exit_code=0"
has "B11 note" "$(st)" "WATCHDOG_NOTE WD_TARGET_GONE_OR_NOT_THE_PROBE pid="; hasnt "B11 no fire" "$(st)" "WATCHDOG_FIRED"
# B12 listing unusable at fire time -> nothing is signalled
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt fail file:real_busy_rep1_procs_before.txt" FAKE_PROBE=short
nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B12 unverifiable: probe not killed" "$(head -1 "$PFX.status")" "exit_code=0"
has "B12 note" "$(st)" "WATCHDOG_NOTE WD_IDENTITY_UNVERIFIABLE"; hasnt "B12 no fire" "$(st)" "WATCHDOG_FIRED"
# B13 the watchdog's "sleep 5" fails.  (a) at once, right after readiness: the wrapper sees a dead watchdog -> exit 7, probe never started.
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt dyn file:real_busy_rep1_procs_before.txt" FAKE_PROBE=short FAKE_SLEEP_FAIL_ON=5
nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B13a immediate sleep-5 failure is fatal (rc 7)" $RC 7; has "B13a status" "$(st)" "WATCHDOG_START_FAILED"; has "B13a note captured" "$(st)" "WD_SLEEP_FAILED"
absent "B13a probe never started" "$PFX.raw.txt"
# (b) the 3rd "sleep 5" fails (watchdog already accepted): it stops WITHOUT signalling anything; the probe is unprotected
#     by the watchdog (its own --limit still applies) and the run records WATCHDOG_NOTE WD_SLEEP_FAILED.  Documented limitation.
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt dyn file:real_busy_rep1_procs_before.txt" FAKE_PROBE=short FAKE_SLEEP5_FAIL_NTH=3 FAKE_SLEEP5=0.3
nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B13b mid-run sleep failure: probe not killed" "$(head -1 "$PFX.status")" "exit_code=0"; has "B13b note" "$(st)" "WATCHDOG_NOTE WD_SLEEP_FAILED"; hasnt "B13b no fire" "$(st)" "WATCHDOG_FIRED"

# B14-B16 post-run checks
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt file:synth_probe_running.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
has "B14 leftover probe reported" "$(st)" "CLEANUP_FAIL_probe_process_alive 48590001:timer_probe2"
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt fail"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
has "B15 unusable after-listing reported" "$(st)" "CLEANUP_FAIL_process_listing_unusable"
reset; export FAKE_AR_SEQ="file:real_busy_rep1_procs_before.txt file:synth_timefence_present.txt"; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
has "B16 timefence appeared reported" "$(st)" "TIMEFENCE_PROCESS_APPEARED 48620001:timefenced,48620002:tf_hog"
reset; export FAKE_PROBE=fail; nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B16b tool failure rc passed through" $RC 3; has "B16b status" "$(st)" "exit_code=3"

# B17-B19 argument validation (nothing created)
reset
chk_arg() { nl; run_w "$@"; eq "B17 $1/$2/$3 rc" $RC 2; }
nl; run_w bogus "$LAB" 20 "$OUTD"; eq "B17 unknown tool" $RC 2; absent "B17 no dir" "$OUTD"
nl; run_w timer_probe2 'a;b' 20 "$S/out/a;b"; eq "B17 bad label" $RC 2
LONG=$(printf 'x%.0s' $(seq 1 48)); run_w timer_probe2 "$LONG" 20 "$S/out/$LONG"; eq "B17 label 48 chars" $RC 2; absent "B17 no long dir" "$S/out/$LONG"
nl; run_w timer_probe2 "$LAB" 19 "$OUTD"; eq "B17 limit 19" $RC 2
nl; run_w timer_probe2 "$LAB" 601 "$OUTD"; eq "B17 limit 601" $RC 2
nl; run_w timer_probe2 "$LAB" 20 "$S/out/other"; eq "B17 out dir mismatch" $RC 2; absent "B17 no other dir" "$S/out/other"
nl; run_w timer_probe2 "$LAB" 20 /tmp; eq "B17 out dir /tmp refused" $RC 2
nl; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe 'mono;reboot'; eq "B17 bad tool argument" $RC 2; absent "B17 no dir after bad arg" "$OUTD"
nl; mkdir -p "$OUTD"; echo keep > "$OUTD/keep.txt"; run_w timer_probe2 "$LAB" 20 "$OUTD" --probe mono --load idle
eq "B18 existing out dir rc" $RC 8; eq "B18 existing dir untouched" "$(ls "$OUTD")" "keep.txt"
mv "$S/c4_matrix" "$S/c4_matrix.away"; nl; run_w c4_matrix "$LAB" 20 "$OUTD"; eq "B19 missing binary" $RC 2; mv "$S/c4_matrix.away" "$S/c4_matrix"

# B21 watchdog mode argument validation (never sleeps, never signals)
for a in "/etc/x 3 timer_probe2" "$S/out/x/y 3x timer_probe2" "$S/out/x/y 3 sh" "$S/out/../y 3 timer_probe2" "$S/out/x/y 3"; do
  (cd "$T/w" && PATH="$B:$PATH" "$TEST_SH" "$S/probe_remote.sh" --watchdog $a > /dev/null 2>&1); eq "B21 watchdog args '$a' refused" $? 2
done

# ---- C. static properties
code=$(grep -v '^[[:space:]]*#' "$SUT")
eq "C1 only kill -9 of the verified PID and kill -0 of the watchdog" "$(printf '%s\n' "$code" | grep -o 'kill [^;|]*' | sort -u | tr '\n' '|')" 'kill -0 "$WD" 2>/dev/null|kill -9 "$TPID"|'
for w in pkill killall slay reboot shutdown 'rm -r' timefenced_start tracelogger nohup; do eq "C2 no '$w'" "$(printf '%s\n' "$code" | grep -c -- "$w")" 0; done
eq "C3 every rm targets this run's prefix" "$(printf '%s\n' "$code" | grep -E '(^|[;&|] *| )rm ' | grep -vcE '^rm -f "\$STOP"$' )" 1
has "C3b the other rm removes only prefix files" "$(printf '%s\n' "$code" | grep -E '^rm -f "\$STOP" "\$P\.')" 'rm -f "$STOP" "$P.watchdog_fired" "$P.watchdog_note" "$P.wd_ready" "$P.probe_pid"'
eq "C4 no grep of pidin output (identity only via pscan)" "$(printf '%s\n' "$code" | grep -c 'pidin ar |')" 0

echo "PROBE_REMOTE_TESTS sh=$TEST_SH awk=$TEST_AWK checks=$checks failed=$failed"
[ $failed -eq 0 ]
