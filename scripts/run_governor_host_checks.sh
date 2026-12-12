#!/usr/bin/env bash
# Runs the governor-specific host checks and records REAL exit statuses (wsl.exe re-parses inline `$?`, so this lives in a file).
#   1. make test            (all host unit tests, ASan+UBSan, -Werror)
#   2. static_check_core.sh (strict gcc + -fanalyzer)
#   3. mutation_check_governor.sh
# Writes results/host/governor_checks_summary.txt. Exit 0 only if all three pass.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"; cd "$root" || exit 2
out=results/host; mkdir -p "$out"
s="$out/governor_checks_summary.txt"
{ echo "governor host checks $(date -u +%FT%TZ)"; } > "$s"
make test > "$out/make_test_governor_run.log" 2>&1; r1=$?; echo "make_test exit=$r1 $(grep -E '^test_governor:' "$out/make_test_governor_run.log")" >> "$s"
bash scripts/static_check_core.sh "$out/static_check.log" > /dev/null 2>&1; r2=$?; echo "static_check_core exit=$r2" >> "$s"
bash tests/host/mutation_check_governor.sh > "$out/governor_mutation.log" 2>&1; r3=$?; echo "mutation_check_governor exit=$r3 $(grep '^SUMMARY' "$out/governor_mutation.log")" >> "$s"
rc=0; [ $r1 -ne 0 ] || [ $r2 -ne 0 ] || [ $r3 -ne 0 ] && rc=1
echo "OVERALL exit=$rc" >> "$s"; cat "$s"; exit $rc
