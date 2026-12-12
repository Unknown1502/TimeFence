#!/usr/bin/env bash
# Stop-condition checklist for one harness run (host side, bash). Reads the logs the runner copied back and asks the guest for its
# current state. Prints one line per check: "OK ..." or "STOP ...". Exit 0 = no stop condition, 1 = at least one STOP.
# Usage: bash scripts/check_run_anomalies.sh <run-dir>      (run-dir contains suite_run1/ overall.txt target-unit-tests.log)
# What it does NOT decide: PASS/FAIL of the frozen scenario criteria (that is in summary.md, applied unchanged).
set -u
d="${1:?usage: check_run_anomalies.sh <run-dir>}"
s="$d/suite_run1"
stop=0
ok() { echo "OK   $*"; }
st() { echo "STOP $*"; stop=1; }

[ -f "$s/suite.log" ] && grep -q '^SUITE_DONE' "$s/suite.log" && ok "suite finished (SUITE_DONE)" || st "suite did not report SUITE_DONE"
grep -q '^unit_tests_on_target=PASS' "$d/overall.txt" && ok "target unit tests ran and passed" || st "target unit tests not PASS"
n_inc=$(grep -c ' INCOMPLETE ' "$s/results.txt"); [ "$n_inc" = 0 ] && ok "no INCOMPLETE result" || st "INCOMPLETE results: $n_inc"

# every daemon log: clean shutdown with zero restore failures (the s8_KILL daemon is SIGKILLed by design and logs no shutdown)
for f in "$s"/*.daemon.log; do
  b=$(basename "$f")
  if [ "$b" = "s8_KILL.daemon.log" ]; then
    grep -q 'shutdown:' "$f" && st "$b: unexpected shutdown line for a SIGKILLed daemon" || ok "$b: SIGKILLed by design, no shutdown line"
    continue
  fi
  if grep -q 'shutdown: restore failures=0' "$f"; then ok "$b: clean shutdown, restore failures=0"; else st "$b: no clean 'restore failures=0' shutdown: $(tail -2 "$f" | tr '\n' '|')"; fi
done
bad=$(grep -h 'restore failures=' "$s"/*.daemon.log | grep -vc 'restore failures=0$')
[ "$bad" = 0 ] && ok "no nonzero restore-failure count in any daemon log" || st "nonzero restore failures in a daemon log"

# platform errors reported by the daemons (recorded; nonzero is listed, not by itself a stop, because ESRCH on exited test processes is expected)
pe=$(grep -h 'stats:' "$s"/*.daemon.log | sed -n 's/.*platform_errors=\([0-9]*\).*/\1/p' | awk '{s+=$1} END{print s+0}')
echo "INFO total platform_errors across daemons=$pe (details: grep platform_errors $s/*.daemon.log; ERROR events in *.events)"

# unexpected enrolment: every JOIN event pid must be the pid printed by the harness workload of the same scenario
for f in "$s"/*.events; do
  b=$(basename "$f" .events)
  hp=$(sed -n 's/^tf_hog pid=\([0-9]*\).*/\1/p' "$s/$b.hog" 2>/dev/null | head -1)
  for jp in $(grep 'ev=JOIN' "$f" | sed -n 's/.* pid=\([0-9]*\).*/\1/p'); do
    if [ -n "$hp" ] && [ "$jp" = "$hp" ]; then :; else
      if grep -q "pid=$jp" "$s/$b.periodic" 2>/dev/null; then st "$b: JOIN of the periodic victim pid $jp"; else st "$b: JOIN pid $jp is not the harness hog pid '${hp:-none}'"; fi
    fi
  done
done
grep -q 'ev=JOIN' "$s"/*.events > /dev/null 2>&1 && ok "all JOIN events are the harness-created hog (checked per scenario)" || true

# guest state now
g=$(timeout 40 ssh -F C:/tf-qnx/keys/ssh_config -o ConnectTimeout=15 tf-qnx 'pidin -F "%a %N %p" | grep -E "timefenced|tf_hog|tf_periodic|product_suite"; echo "--nodes:"; ls /dev/timefence 2>&1; echo "--cpus:"; pidin info | grep -c "^Processor"; date -u' 2>&1)
echo "$g" > "$d/guest_state_after_run.txt"
echo "$g" | grep -qE 'timefenced|tf_hog|tf_periodic|product_suite' && st "test processes still present on the guest (see guest_state_after_run.txt)" || ok "no test process left on the guest"
echo "$g" | grep -q 'No such file or directory' && ok "/dev/timefence removed" || st "/dev/timefence still present"
echo "$g" | grep -qE '^1$' && ok "guest reports exactly 1 Processor" || st "guest CPU count is not 1"
[ $stop = 0 ] && echo "RESULT anomaly_check NONE" || echo "RESULT anomaly_check STOP_CONDITION"
exit $stop
