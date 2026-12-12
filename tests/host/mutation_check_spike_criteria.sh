#!/usr/bin/env bash
# Mutation check for tests/spike/spike_criteria.h (the pure A2 / B2 / C1 decision logic).
# HOST ONLY: this exercises decision logic through tests/host/test_spike_criteria.c. It proves nothing about QNX.
#
# Every mutant below is applied with sed to a scratch copy of include/ src/ tests/ Makefile (the repository itself is
# never modified), built, and run against the suite. Outcomes, each reported on its own line:
#   KILLED        the mutant compiled and the suite failed (a crash or sanitizer abort counts as detection)
#   INVALID       the mutant did not compile; reported separately, never counted as killed
#   SURVIVED      compiled, suite still passed, NOT documented as equivalent: a test gap
#   EQUIVALENT    documented equivalent mutant (3rd argument of run_mutant gives the reason) that survived, as expected
#   EQUIV-KILLED  a documented equivalent mutant that got killed: the documentation is stale
#   NOT APPLIED   the sed expression changed nothing (the header text drifted away from the pattern)
# The unmodified copy is built and tested first; if that is not green the run stops (exit 2) because no mutant result
# would mean anything.
#
# Exit status: 0 only if the baseline is green, exactly EXPECTED_MUTANTS mutants were evaluated, and none of them
# SURVIVED / INVALID / NOT APPLIED / EQUIV-KILLED. 1 = a mutation finding. 2 = environment or baseline error.
# MUT_ONLY=<substring> runs only mutants whose label contains it (a partial run: the count check is skipped, every other
# rule still applies); used by tests/scripts/test_mutation_check_spike_criteria.sh.
# Needs bash, make, cc, GNU sed, cmp, cp, mktemp. No network. Usage: bash tests/host/mutation_check_spike_criteria.sh
set -u -o pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
H=tests/spike/spike_criteria.h
EXPECTED_MUTANTS=37
only="${MUT_ONLY:-}"
work="$(mktemp -d)" || { echo "ERROR: mktemp failed"; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
listed=0; killed=0; equivalent=0; survived=0; invalid=0; notapplied=0; equiv_killed=0

fresh_copy() {  # $1 destination directory
  rm -rf "$1"; mkdir -p "$1" && cp -r "$src/include" "$src/src" "$src/tests" "$src/Makefile" "$1/"
}
build() { make -C "$1" build/host/test_spike_criteria >"$work/build.log" 2>&1; }
run_test() { "$1/build/host/test_spike_criteria" >"$work/run.log" 2>&1; }

fresh_copy "$work/base" || { echo "ERROR: cannot copy the repository tree"; exit 2; }
if ! build "$work/base" || ! run_test "$work/base"; then
  echo "BASELINE FAILED: the unmutated test_spike_criteria does not build and pass; mutant results would be meaningless"
  tail -5 "$work/build.log" 2>/dev/null; tail -5 "$work/run.log" 2>/dev/null
  exit 2
fi
echo "BASELINE PASS (unmutated test_spike_criteria builds and passes)"

run_mutant() {  # $1 label, $2 sed expression, $3 optional: why this mutant is equivalent
  local label="$1" expr="$2" equiv="${3:-}" rc
  if [[ -n "$only" && "$label" != *"$only"* ]]; then return; fi
  listed=$((listed + 1))
  fresh_copy "$work/t" || { echo "ERROR: cannot copy the repository tree"; exit 2; }
  sed -i "$expr" "$work/t/$H" || { echo "ERROR: sed failed for: $label"; exit 2; }
  if cmp -s "$src/$H" "$work/t/$H"; then
    printf 'NOT APPLIED  %s\n' "$label"; notapplied=$((notapplied + 1)); return
  fi
  if ! build "$work/t"; then
    printf 'INVALID      %s (does not compile)\n' "$label"; invalid=$((invalid + 1)); return
  fi
  run_test "$work/t"; rc=$?
  if [[ $rc -eq 0 ]]; then
    if [[ -n "$equiv" ]]; then
      printf 'EQUIVALENT   %s -- %s\n' "$label" "$equiv"; equivalent=$((equivalent + 1))
    else
      printf 'SURVIVED     %s\n' "$label"; survived=$((survived + 1))
    fi
  else
    if [[ -n "$equiv" ]]; then
      printf 'EQUIV-KILLED %s (documented as equivalent but the suite fails: update the documentation)\n' "$label"
      equiv_killed=$((equiv_killed + 1))
    else
      printf 'KILLED       %s (exit %d)\n' "$label" "$rc"; killed=$((killed + 1))
    fi
  fi
}
# A2 span rule
run_mutant "A2 span >= instead of > (exactly 1.0 s passes)" 's/dwall_ns <= SP_A2_WALL_FLOOR_NS/dwall_ns < SP_A2_WALL_FLOOR_NS/'
run_mutant "A2 floor lowered to 0.9 s"                      's/#define SP_A2_WALL_FLOOR_NS 1000000000LL/#define SP_A2_WALL_FLOOR_NS 900000000LL/'
run_mutant "A2 floor lowered to 999,999,999 ns"             's/#define SP_A2_WALL_FLOOR_NS 1000000000LL/#define SP_A2_WALL_FLOOR_NS 999999999LL/'
run_mutant "A2 span check removed"                          's/dwall_ns <= SP_A2_WALL_FLOOR_NS/dwall_ns <= 0/'
# A2 CPU window (pre-registered numbers)
run_mutant "A2 ratio 0.8 -> 0.7"                            's/dcpu_ns \* 5 >= dwall_ns \* 4/dcpu_ns * 10 >= dwall_ns * 7/'
run_mutant "A2 ratio 0.8 -> 0.9"                            's/dcpu_ns \* 5 >= dwall_ns \* 4/dcpu_ns * 10 >= dwall_ns * 9/'
run_mutant "A2 upper bound loses the tick allowance"        's/dcpu_ns <= dwall_ns + tick_ns/dcpu_ns <= dwall_ns/'
run_mutant "A2 upper bound allows two ticks"                's/dcpu_ns <= dwall_ns + tick_ns/dcpu_ns <= dwall_ns + 2 * tick_ns/'
run_mutant "A2 negative CPU delta accepted"                 's/dcpu_ns < 0 || dwall_ns/dcpu_ns < -5000000000LL || dwall_ns/' "a negative delta already fails 5*C >= 4*T once T > 1e9, so the dcpu < 0 guard is redundant"
run_mutant "A2 zero tick accepted"                          's/|| tick_ns <= 0) {/|| tick_ns < 0) {/'
run_mutant "A2 overflow guard removed"                      's/if (dcpu_ns > SP_NS_SANE_MAX || dwall_ns > SP_NS_SANE_MAX || tick_ns > SP_NS_SANE_MAX) {/if (0) {/'
# A2 run-level
run_mutant "run accepts n < 2 (n=1)"                        's/n < 2 || n > SP_A2_MAX_SAMPLES/n < 1 || n > SP_A2_MAX_SAMPLES/' "n = 1 has a span of 0 which fails the T > 1e9 floor, so n < 2 is redundant"
run_mutant "run accepts n > max"                            's/ || n > SP_A2_MAX_SAMPLES || n != expected_n) {/ || n != expected_n) {/'
run_mutant "run ignores failed (-1) reads"                  's/if (wall_ns\[i\] < 0 || cpu_ns\[i\] < 0) {/if (0) {/'
run_mutant "run ignores failed wall read only"              's/if (wall_ns\[i\] < 0 || cpu_ns\[i\] < 0) {/if (cpu_ns[i] < 0) {/'
run_mutant "run ignores failed cpu read only"               's/if (wall_ns\[i\] < 0 || cpu_ns\[i\] < 0) {/if (wall_ns[i] < 0) {/'
run_mutant "run skips wall monotonic check"                 's/(wall_ns\[i\] < wall_ns\[i - 1\] || cpu_ns\[i\] < cpu_ns\[i - 1\])/(cpu_ns[i] < cpu_ns[i - 1])/'
run_mutant "run skips cpu monotonic check"                  's/(wall_ns\[i\] < wall_ns\[i - 1\] || cpu_ns\[i\] < cpu_ns\[i - 1\])/(wall_ns[i] < wall_ns[i - 1])/'
run_mutant "run measures span to second-to-last sample"     's/wall_ns\[n - 1\] - wall_ns\[0\]/wall_ns[n - 2] - wall_ns[0]/'
run_mutant "run measures cpu to second-to-last sample"      's/cpu_ns\[n - 1\] - cpu_ns\[0\]/cpu_ns[n - 2] - cpu_ns[0]/'
run_mutant "run starts span at second sample"               's/wall_ns\[n - 1\] - wall_ns\[0\]/wall_ns[n - 1] - wall_ns[1]/'
run_mutant "run accepts NULL arrays"                        's/wall_ns == NULL || cpu_ns == NULL || //'
# C1
run_mutant "C1 ignores ESRCH"                               's/ended_with_esrch != 0 \&\&/(ended_with_esrch | 1) \&\&/'
run_mutant "C1 counts workers without main thread"          's/found - 1 == expected_workers/found == expected_workers/'
run_mutant "C1 accepts too many tids"                       's/found - 1 == expected_workers/found - 1 >= expected_workers/'
# B2
run_mutant "B2 accepts fewer than 20 trials"                's/trials >= SP_B2_MIN_TRIALS \&\& //'
run_mutant "B2 accepts arrived > trials"                    's/arrived == trials/arrived >= trials/'
run_mutant "B2 accepts 19/19"                               's/#define SP_B2_MIN_TRIALS 20/#define SP_B2_MIN_TRIALS 19/'
# frozen-semantics additions (2026-12-09)
run_mutant "run ignores expected sample count"              's/n != expected_n/n < 0 * expected_n/'
run_mutant "run accepts fewer samples than expected"        's/n != expected_n/n > expected_n/'
run_mutant "run accepts more samples than expected"         's/n != expected_n/n < expected_n/'
run_mutant "tick ignores failed clock_getres"               's/getres_rc != 0 ||/getres_rc > 1000 ||/'
run_mutant "tick accepts zero resolution"                   's/res_ns <= 0 ||/res_ns < 0 ||/'
run_mutant "tick accepts absurd resolution"                 's/ || res_ns > SP_NS_SANE_MAX) {/) {/'
run_mutant "A2 exactly 80 percent fails (>=  ->  >)"        's/dcpu_ns \* 5 >= dwall_ns \* 4/dcpu_ns * 5 > dwall_ns * 4/'
run_mutant "A2 exactly wall + 1 tick fails (<= -> <)"       's/dcpu_ns <= dwall_ns + tick_ns/dcpu_ns < dwall_ns + tick_ns/'
run_mutant "A2 ratio computed on cpu*4 vs wall*5 (inverted)" 's/dcpu_ns \* 5 >= dwall_ns \* 4/dcpu_ns * 4 >= dwall_ns * 5/'

status=PASS
if [[ -z "$only" && $listed -ne $EXPECTED_MUTANTS ]]; then
  echo "ERROR: evaluated $listed mutants, expected $EXPECTED_MUTANTS (a mutant was added or removed without updating EXPECTED_MUTANTS)"
  status=FAIL
fi
[[ -n "$only" ]] && echo "NOTE: partial run (MUT_ONLY='$only'); the mutant-count check was skipped"
if (( survived + invalid + notapplied + equiv_killed > 0 )); then status=FAIL; fi
echo "SUMMARY mutants=$listed killed=$killed equivalent=$equivalent survived=$survived invalid=$invalid not_applied=$notapplied equivalent_killed=$equiv_killed baseline=PASS"
echo "VERDICT $status"
[[ "$status" == PASS ]] || exit 1
exit 0
