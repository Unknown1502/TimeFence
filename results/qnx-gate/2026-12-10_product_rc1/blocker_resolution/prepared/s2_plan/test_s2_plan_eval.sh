#!/usr/bin/env bash
# Host test of s2_plan_eval.awk with synthetic data (no QNX data, nothing about QNX behaviour is claimed).
# Usage: bash test_s2_plan_eval.sh [awk-program]   (default: awk; run it with mawk and gawk where both exist)
set -u
here="$(cd "$(dirname "$0")" && pwd)"
AWK="${1:-awk}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
checks=0; fails=0
check() {  # $1 description, $2 expected substring, $3 actual text
  checks=$((checks + 1))
  if [[ "$3" != *"$2"* ]]; then fails=$((fails + 1)); echo "FAIL: $1: expected '$2' in:"; echo "$3" | sed 's/^/    /' | head -12; fi
}
# gen <events_out> <samples_out> n indep_per_window budget offset gap phase
gen() {
  "$AWK" -v n="$3" -v a="$4" -v b="$5" -v off="$6" -v gap="$7" -v phase="$8" -v E="$1" -v S="$2" 'BEGIN {
    T0 = 1000000000000; W = 10000000
    for (k = 1; k <= n; k++) printf "seq=%d t=%.0f ev=WINDOW part=hogs pid=0 err=0 a=%.0f b=%.0f c=2\n", k, T0 + k * W + phase, a + off, b > E
    for (s = 0; T0 + s * gap <= T0 + (n + 2) * W; s++) { t = T0 + s * gap; printf "S t=%.0f cpu=%.0f\n", t, int(a * (t - T0) / W + 0.5) > S }
  }'
}
ev="$tmp/e.txt"; sm="$tmp/s.txt"
run() { "$AWK" -v tick_ns=1000000 -v ncpu="${NCPU:-1}" -v extra_ns=1000000 -v maxgap_ns="${MAXGAP:-500000}" -v minwin="${MINWIN:-20}" -f "$here/s2_plan_eval.awk" "$ev" "$sm" 2>&1; }

# T1 perfect agreement, interpolation exercised (windows are not aligned with the samples)
gen "$ev" "$sm" 100 2500000 2500000 0 500000 123456; out=$(run)
check "T1 accuracy pass" "VERDICT_ACCURACY PASS" "$out"; check "T1 overshoot pass" "VERDICT_OVERSHOOT PASS" "$out"; check "T1 overall" "VERDICT_S2 PASS" "$out"
check "T1 first window has no start boundary" "outside_or_first=1" "$out"; check "T1 windows" "windows=100" "$out"
# T2 difference of exactly one tick agrees; T3 one nanosecond more disagrees
gen "$ev" "$sm" 100 2500000 2500000 1000000 500000 123456; out=$(run)
check "T2 exactly one tick agrees" "disagree=0" "$out"; check "T2 pass" "VERDICT_ACCURACY PASS" "$out"
gen "$ev" "$sm" 100 2500000 2500000 1000001 500000 123456; out=$(run)
check "T3 one tick + 1 ns disagrees" "VERDICT_ACCURACY FAIL" "$out"; check "T3 overall fail" "VERDICT_S2 FAIL" "$out"
gen "$ev" "$sm" 100 2500000 2500000 -1000000 500000 123456; out=$(run)
check "T3b negative difference of one tick agrees" "VERDICT_ACCURACY PASS" "$out"
gen "$ev" "$sm" 100 2500000 2500000 -1000001 500000 123456; out=$(run)
check "T3c negative difference beyond one tick disagrees" "VERDICT_ACCURACY FAIL" "$out"
# T4 sampler too coarse: never a PASS, never a FAIL
gen "$ev" "$sm" 100 2500000 2500000 0 2000000 123456; out=$(run)
check "T4 undetermined" "VERDICT_ACCURACY INCONCLUSIVE" "$out"; check "T4 overall inconclusive" "VERDICT_S2 INCONCLUSIVE" "$out"
check "T4 windows marked" "status=UNDETERMINED" "$out"
out=$(MAXGAP=2000000; run)
check "T4b same data passes when the validity limit is raised explicitly" "VERDICT_ACCURACY PASS" "$out"
# T4c: a sampler gap exactly at the limit is acceptable, one more nanosecond is not
gen "$ev" "$sm" 100 2500000 2500000 0 500000 123456
out=$(MAXGAP=500000; run); check "T4c gap == limit ok" "VERDICT_ACCURACY PASS" "$out"
out=$(MAXGAP=499999; run); check "T4d gap > limit undetermined" "VERDICT_ACCURACY INCONCLUSIVE" "$out"
# T5 overshoot limit ncpu x (tick + 1 ms) = 2 ms on 1 CPU: exactly 2 ms passes, a little more fails (accuracy still PASS: the data are consistent)
gen "$ev" "$sm" 100 4500000 2500000 0 500000 123456; out=$(run)
check "T5a p99 overshoot == limit passes" "VERDICT_OVERSHOOT PASS" "$out"
gen "$ev" "$sm" 100 4500020 2500000 0 500000 123456; out=$(run)
check "T5b p99 overshoot > limit fails" "VERDICT_OVERSHOOT FAIL" "$out"; check "T5b accuracy still consistent" "VERDICT_ACCURACY PASS" "$out"; check "T5b overall fail" "VERDICT_S2 FAIL" "$out"
out=$(NCPU=2; run); check "T5c limit scales with ncpu" "VERDICT_OVERSHOOT PASS" "$out"
# T6 incomplete windows are excluded, not judged
gen "$ev" "$sm" 100 2500000 2500000 0 500000 123456
sed -i '5s/a=[0-9]* b=\([0-9]*\) c=2/a=999 b=\1 c=3/' "$ev"
out=$(run); check "T6 incomplete excluded" "incomplete=1" "$out"; check "T6 excluded window does not fail" "VERDICT_ACCURACY PASS" "$out"
# T6b overrun flag (2) is a normal, evaluated window
check "T6b overrun-flag windows are evaluated" "evaluable=" "$out"
# T7 unusable input: samples going backwards, missing fields
gen "$ev" "$sm" 100 2500000 2500000 0 500000 123456
sed -i '10s/cpu=[0-9]*/cpu=1/' "$sm"
out=$(run); rc=$?; check "T7 backwards cpu clock is unusable input" "unusable_input" "$out"; check "T7 verdict" "VERDICT_S2 INCONCLUSIVE" "$out"
gen "$ev" "$sm" 100 2500000 2500000 0 500000 123456
sed -i '3s/ t=[0-9]*//' "$ev"
out=$(run); check "T7b event without t is unusable input" "bad_events=1" "$out"
# T8 too few windows for a verdict
gen "$ev" "$sm" 10 2500000 2500000 0 500000 123456; out=$(run)
check "T8 too few windows: no PASS" "VERDICT_S2 INCONCLUSIVE" "$out"; check "T8 overshoot incomplete" "VERDICT_OVERSHOOT INCOMPLETE" "$out"
out=$(MINWIN=5; run); check "T8b enough windows for a smaller minimum" "VERDICT_S2 PASS" "$out"
# T9 missing variables are refused
out=$("$AWK" -v tick_ns=1000000 -f "$here/s2_plan_eval.awk" "$ev" "$sm" 2>&1); check "T9 missing variables refused" "ERROR missing" "$out"
out=$("$AWK" -v tick_ns=0 -v ncpu=1 -v extra_ns=1 -v maxgap_ns=1 -v minwin=1 -f "$here/s2_plan_eval.awk" "$ev" "$sm" 2>&1); check "T9b zero tick refused" "ERROR bad" "$out"
# T10 windows outside the sample range are reported, not guessed
gen "$ev" "$sm" 100 2500000 2500000 0 500000 123456
head -n 100 "$sm" > "$tmp/short.txt"; sm="$tmp/short.txt"; out=$(run)
check "T10 windows beyond the samples are outside" "status=OUTSIDE_SAMPLES" "$out"

echo "test_s2_plan_eval ($AWK): $checks checks, $fails failed"
[ $fails -eq 0 ]
