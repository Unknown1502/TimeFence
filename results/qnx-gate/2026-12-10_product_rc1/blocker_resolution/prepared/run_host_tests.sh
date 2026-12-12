#!/usr/bin/env bash
# Host-only validation of everything prepared in the blocker-resolution mission. Nothing here touches the QNX guest.
#   1. compile + run the unit tests of each pure-logic header with ASan + UBSan, -Wall -Wextra -Werror
#   2. run the mutation checks (mutation_check_prepared.sh c4|p2)
# Usage: bash run_host_tests.sh [logfile]      Exit 0 only if every stage passes.
set -u -o pipefail
here="$(cd "$(dirname "$0")" && pwd)"
log="${1:-/dev/stdout}"
rc=0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
{
  echo "run_host_tests.sh at $(date -u +%Y-%m-%dT%H:%M:%SZ)  gcc: $(gcc --version | head -1)"
  for pair in "c4_schedset_matrix test_c4_expect.c" "timer_probe2 test_p2_core.c" "s11_sporadic test_s11_params.c"; do
    set -- $pair
    if gcc -std=c11 -g -O0 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all -I"$here/$1" -o "$tmp/$2.bin" "$here/$1/$2"; then
      "$tmp/$2.bin" || rc=1
    else
      echo "COMPILE FAILED: $2"; rc=1
    fi
  done
  for s in c4 p2 s11; do bash "$here/mutation_check_prepared.sh" "$s" || rc=1; done
  for a in mawk gawk; do
    if command -v "$a" >/dev/null 2>&1; then bash "$here/s2_plan/test_s2_plan_eval.sh" "$a" || rc=1; else echo "SKIPPED s2 evaluator test: $a not installed"; fi
  done
  echo "OVERALL rc=$rc"
} >"$log" 2>&1
exit $rc
