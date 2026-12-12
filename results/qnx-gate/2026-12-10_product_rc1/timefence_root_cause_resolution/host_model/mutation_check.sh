#!/usr/bin/env bash
# Mutation check of the HOST MODEL's own self-test (does the test suite notice a broken model?). HOST ONLY.
# Each mutant is applied with sed to a scratch copy; the repository file is never modified.
# KILLED = the selftest failed (good). SURVIVED = the selftest passed: either a documented non-detection or a test gap.
set -u -o pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
killed=0; survived=0; invalid=0; notapplied=0; total=0
run_mutant() {  # $1 label, $2 sed expr, $3 expectation: kill|survive
  total=$((total + 1))
  cp "$here/tfmodel.c" "$work/m.c"
  sed -i "$2" "$work/m.c"
  if cmp -s "$here/tfmodel.c" "$work/m.c"; then printf 'NOT APPLIED  %s\n' "$1"; notapplied=$((notapplied + 1)); return; fi
  if ! cc -std=c11 -O2 -o "$work/m" "$work/m.c" -lm >"$work/build.log" 2>&1; then printf 'INVALID      %s\n' "$1"; invalid=$((invalid + 1)); return; fi
  if "$work/m" --selftest >"$work/run.log" 2>&1; then
    if [ "$3" = "survive" ]; then printf 'SURVIVED     %s  (expected: documented in MODEL_RESULTS.md)\n' "$1"; else printf 'SURVIVED     %s  (UNEXPECTED: test gap)\n' "$1"; fi
    survived=$((survived + 1))
  else
    if [ "$3" = "kill" ]; then printf 'KILLED       %s\n' "$1"; else printf 'KILLED       %s  (documented survivor was killed: update the note)\n' "$1"; fi
    killed=$((killed + 1))
  fi
}
cc -std=c11 -O2 -o "$work/base" "$here/tfmodel.c" -lm && "$work/base" --selftest >/dev/null || { echo "BASELINE FAILED"; exit 2; }
echo "BASELINE PASS"
run_mutant "percentile rule: floor instead of round-half-up" 's|size_t i = (n \* p + 50) / 100;|size_t i = (n * p) / 100;|' kill
run_mutant "fixed delay not applied" 's|return te + m->a;|return te;|' kill
run_mutant "idle wake not applied" 's|return te + m->idle_wake;|return te;|' kill
run_mutant "overshoot never recorded" 's|ns_t over = consumed > B ? consumed - B : 0;|ns_t over = 0;|' kill
run_mutant "enforcement threshold never reached" 's|remaining <= c->tick + look|remaining < 0|' kill
run_mutant "re-arm after every entry removed" 's|if (which != 2 \&\& dl_armed) {|if (0 \&\& which != 2 \&\& dl_armed) {|' kill
run_mutant "no guard early enforcement" 's|ns_t look = which == 3 ? c->poll_look : guard_now;|ns_t look = which == 3 ? c->poll_look : 0;|' kill
run_mutant "phase-locked deferral disabled" 's|if (chosen >= 0) {|if (0 \&\& chosen >= 0) {|' kill
run_mutant "uniform delay halved" 's|u01(&e->rng) \* (double)m->a);|u01(\&e->rng) * (double)m->a * 0.5);|' kill
run_mutant "window start = nominal boundary for A (E3 applied to the existing arch)" 's|ns_t ws_new = hh;|ns_t ws_new = ws + c->window;|' survive
printf 'SUMMARY mutants=%d killed=%d survived=%d invalid=%d not_applied=%d\n' "$total" "$killed" "$survived" "$invalid" "$notapplied"
[ "$invalid" -eq 0 ] && [ "$notapplied" -eq 0 ]
