#!/usr/bin/env bash
# Tests of tests/host/mutation_check_spike_criteria.sh itself: it must exit non-zero for every unexpected outcome
# (survivor, invalid mutant, mutant not applied, stale equivalent claim, broken baseline) and leave the tree untouched.
# Each case runs in a scratch copy of the repository with MUT_ONLY selecting one or two mutants. Shell logic only; it
# says nothing about QNX. (The 37-mutant count check is exercised by the real run in scripts/validate_host.sh.)
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tmp"
fails=0
S=tests/host/mutation_check_spike_criteria.sh

fresh() {  # new scratch repo copy in $work/r
    rm -rf "$work/r"; mkdir -p "$work/r"
    cp -r "$root/include" "$root/src" "$root/tests" "$root/Makefile" "$work/r/"
}
inject() {  # append a run_mutant line after the first mutant section marker of the copy's script
    printf '%s\n' "$1" >"$work/snippet"
    sed -i '/^# A2 span rule/r '"$work/snippet" "$work/r/$S"
}
# check LABEL WANT_RC OUTPUT_PATTERN MUT_ONLY
check() {
    local label="$1" want="$2" pat="$3" only="$4"
    TMPDIR="$work/tmp" MUT_ONLY="$only" bash "$work/r/$S" >"$work/out" 2>&1
    local rc=$?
    if [[ $rc -eq $want ]] && grep -q -- "$pat" "$work/out"; then
        echo "PASS $label (rc=$rc)"
    else
        echo "FAIL $label: rc=$rc want $want, pattern '$pat'"; sed 's/^/    | /' "$work/out" | tail -12; fails=$((fails + 1))
    fi
}

fresh
sums_before="$(cksum "$work/r/tests/spike/spike_criteria.h" "$work/r/tests/host/test_spike_criteria.c" "$work/r/$S")"
check "a killed mutant -> exit 0" 0 "^KILLED .*A2 span >= instead" "A2 span >= instead"
grep -q "^BASELINE PASS" "$work/out" && grep -q "mutants=1 killed=1 equivalent=0 survived=0 invalid=0" "$work/out" \
    && echo "PASS baseline reported, summary counts exact" || { echo "FAIL summary line"; fails=$((fails + 1)); }
sums_after="$(cksum "$work/r/tests/spike/spike_criteria.h" "$work/r/tests/host/test_spike_criteria.c" "$work/r/$S")"
[[ "$sums_before" == "$sums_after" ]] && echo "PASS the mutated tree is a copy: header, test and script unchanged" \
    || { echo "FAIL source files changed by the run"; fails=$((fails + 1)); }
[[ -z "$(ls -A "$work/tmp")" ]] && echo "PASS scratch directory removed after the run" \
    || { echo "FAIL scratch directory left behind: $(ls "$work/tmp")"; fails=$((fails + 1)); }

check "a documented equivalent mutant -> EQUIVALENT, exit 0" 0 "^EQUIVALENT .*A2 negative CPU delta" "A2 negative CPU delta"
grep -q "equivalent=1 survived=0" "$work/out" && echo "PASS equivalent counted separately from survivors" \
    || { echo "FAIL equivalent count"; fails=$((fails + 1)); }

fresh   # vacuous suite: the tests are referenced but never run, so the baseline passes and nothing is detected
sed -i 's/^    RUN(\(.*\));/    (void)\1;/' "$work/r/tests/host/test_spike_criteria.c"
check "undetected mutant -> SURVIVED, exit 1" 1 "^SURVIVED .*A2 span >= instead" "A2 span >= instead"

fresh
inject "run_mutant \"bogus compile error\" 's/static inline int64_t sp_a2_tick_ns/static inlin int64_t sp_a2_tick_ns/'"
check "mutant that does not compile -> INVALID, exit 1" 1 "^INVALID .*bogus compile error" "bogus compile error"

fresh
inject "run_mutant \"bogus no match\" 's/ThisTextIsNotInTheHeader/x/'"
check "sed pattern that matches nothing -> NOT APPLIED, exit 1" 1 "^NOT APPLIED .*bogus no match" "bogus no match"

fresh
inject "run_mutant \"bogus stale equivalent\" 's/dwall_ns <= SP_A2_WALL_FLOOR_NS/dwall_ns < SP_A2_WALL_FLOOR_NS/' \"claimed equivalent\""
check "equivalent claim that is killed -> EQUIV-KILLED, exit 1" 1 "^EQUIV-KILLED .*bogus stale equivalent" "bogus stale equivalent"

fresh
printf '\n#error broken header\n' >>"$work/r/tests/spike/spike_criteria.h"
check "broken baseline -> exit 2" 2 "^BASELINE FAILED" "A2 span >= instead"

echo "failures: $fails"
exit $((fails != 0))
