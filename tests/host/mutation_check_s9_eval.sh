#!/bin/sh
# Mutation check of the S9 verdict logic (tests/target/s9_eval.awk) against tests/scripts/test_s9_eval.sh.
# Works on a scratch copy; the real tree is never modified. Exit 0 only if the baseline passes and every mutant is KILLED.
# Mutants are plain text substitutions; a pattern that matches nothing is NOT APPLIED and fails the run (never a silent skip).
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s9mut.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/tests"
cp -r "$root/tests/target" "$root/tests/scripts" "$tmp/tests/"
if ! sh "$tmp/tests/scripts/test_s9_eval.sh" > "$tmp/base.log" 2>&1; then echo "baseline FAILS: mutation run is meaningless"; cat "$tmp/base.log"; exit 2; fi
bad=0; total=0; killed=0
# mutate <description> <awk-file-pattern (fixed string)> <replacement>
mutate() {
  total=$((total + 1))
  cp "$root/tests/target/s9_eval.awk" "$tmp/tests/target/s9_eval.awk"
  if ! grep -qF -- "$2" "$tmp/tests/target/s9_eval.awk"; then echo "NOT APPLIED: $1"; bad=$((bad + 1)); return; fi
  awk -v pat="$2" -v rep="$3" '{ i = index($0, pat); if (i > 0) { $0 = substr($0, 1, i - 1) rep substr($0, i + length(pat)) } print }' "$root/tests/target/s9_eval.awk" > "$tmp/m.awk" || exit 2
  cp "$tmp/m.awk" "$tmp/tests/target/s9_eval.awk"
  if cmp -s "$tmp/m.awk" "$root/tests/target/s9_eval.awk"; then echo "NOT APPLIED (no change): $1"; bad=$((bad + 1)); return; fi
  if sh "$tmp/tests/scripts/test_s9_eval.sh" > "$tmp/m.log" 2>&1; then echo "SURVIVED: $1"; bad=$((bad + 1)); else echo "KILLED:   $1"; killed=$((killed + 1)); fi
}
mutate "B: part_consumed > client  ->  >=" 'v["part_consumed_ns"] + 0 > v["client_cpu_ns"] + 0' 'v["part_consumed_ns"] + 0 >= v["client_cpu_ns"] + 0'
mutate "B: part_consumed > client  ->  <" 'v["part_consumed_ns"] + 0 > v["client_cpu_ns"] + 0' 'v["part_consumed_ns"] + 0 < v["client_cpu_ns"] + 0'
mutate "A: server < work  ->  <=" 'v["server_cpu_ns"] + 0 < (v["work_ms_total"] + 0) * 1000000' 'v["server_cpu_ns"] + 0 <= (v["work_ms_total"] + 0) * 1000000'
mutate "A: server < work  ->  >" 'v["server_cpu_ns"] + 0 < (v["work_ms_total"] + 0) * 1000000' 'v["server_cpu_ns"] + 0 > (v["work_ms_total"] + 0) * 1000000'
mutate "A: ms to ns factor 1e6 -> 1e5" '(v["work_ms_total"] + 0) * 1000000' '(v["work_ms_total"] + 0) * 100000'
mutate "served != requests check dropped" 'v["served"] + 0 != v["requests"] + 0' '0'
mutate "demoted_seen < 1 check dropped" 'v["demoted_seen"] + 0 < 1' '0'
mutate "demoted_seen < 1  ->  < 0" 'v["demoted_seen"] + 0 < 1' 'v["demoted_seen"] + 0 < 0'
mutate "FAIL branch never taken" 'if (bad != "")' 'if (0)'
mutate "numeric check disabled" 'function isnum(s) { return s ~ /^[0-9]+$/ }' 'function isnum(s) { return 1 }'
mutate "numeric check accepts letters" 'function isnum(s) { return s ~ /^[0-9]+$/ }' 'function isnum(s) { return s ~ /^[0-9a-z]+$/ }'
mutate "required key demoted_seen not required" 'demoted_seen demoted_prio_max"' 'demoted_prio_max"'
mutate "required key part_consumed_ns not required" 'part_consumed_ns demoted_seen' 'demoted_seen'
mutate "escape threshold prio > 1  ->  > 30" 'v["demoted_prio_max"] + 0 > 1' 'v["demoted_prio_max"] + 0 > 30'
echo "s9_eval mutation: $total mutants, $killed killed, $bad not killed"
[ "$bad" = 0 ]
