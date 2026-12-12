#!/bin/bash
# HOST-ONLY tests of probe_remote.sh v2 (remediation sprint 1).  Never contacts a guest; never runs a real probe.
# The wrapper is run from a sandbox copy in which ONLY the line "BASE=/tmp/tf-blocker" is replaced (verified below),
# with fake pidin / on / sleep / probe binaries first on PATH.  Synthetic listings are derived from the real guest
# listing (see make_fixtures.sh).  These tests show host-side logic only; they are NOT target validation.
# usage: TEST_SH=/bin/dash TEST_AWK=mawk bash test_probe_remote.sh     (PR_SUT=<other wrapper> for mutation runs)
# prints: PROBE_REMOTE_TESTS sh=<..> awk=<..> checks=N failed=M
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="${PR_SUT:-$HERE/../scripts/target/probe_remote.sh}"
V1="$HERE/../../blocker_resolution/prepared/target_scripts/probe_remote.sh"
FX="$HERE/fixtures"
TEST_SH="${TEST_SH:-/bin/sh}"; TEST_AWK="${TEST_AWK:-awk}"
T=$(mktemp -d /tmp/prtest.XXXXXX) || exit 9

checks=0; failed=0
ok()   { checks=$((checks+1)); }
bad()  { checks=$((checks+1)); failed=$((failed+1)); echo "FAIL: $1"; }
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
sed "s#^BASE=/tmp/tf-blocker\$#BASE=$S#" "$SUT" > "$S/probe_remote.sh"
eq "sandbox copy differs only in BASE" "$(diff <(grep -v '^BASE=' "$SUT") <(grep -v '^BASE=' "$S/probe_remote.sh") >/dev/null && echo same)" same
eq "exactly one BASE line in SUT" "$(grep -c '^BASE=/tmp/tf-blocker$' "$SUT")" 1
eq "syntax ($TEST_SH -n)" "$("$TEST_SH" -n "$SUT" 2>&1 && echo ok)" ok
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
echo "=== AFTER"
for d in "$S"/out/*; do echo "##### $d"; for f in "$d"/*.status "$d"/*note "$d"/*fired "$d"/*pids.txt "$d"/*probe_pid; do echo "--- $f"; cat "$f"; done; done
