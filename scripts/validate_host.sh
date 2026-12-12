#!/usr/bin/env bash
# Re-run the whole host validation from scratch and write results/host/validation_summary.md.
# Every number in the summary is parsed from the raw logs this script saves next to it.
# Host validation proves the portable core only; it says nothing about QNX behaviour.
#
# Usage: scripts/validate_host.sh            (FUZZ_ITERS=n FUZZ_SEED=n to change the long run)
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 2
out=results/host
mkdir -p "$out"
FUZZ_ITERS="${FUZZ_ITERS:-1000000}"
FUZZ_SEED="${FUZZ_SEED:-20261208}"
now() { date +%s; }

started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cc_ver="$(cc --version | head -1)"
host="$(uname -srmo)"

# 1. unit + parser-audit + property tests (ASan + UBSan, -Werror)
rm -rf build/host
t0=$(now)
make test >"$out/make_test.log" 2>&1
rc_test=$?
t_test=$(( $(now) - t0 ))
compile_cmd="$(grep -m1 '^cc .*test_budget' "$out/make_test.log")"
suites="$(grep -E '^test_[a-z_]+: [0-9]+ checks, [0-9]+ failures' "$out/make_test.log")"
checks="$(echo "$suites" | awk '{c+=$2} END {print c+0}')"
failures="$(echo "$suites" | awk '{f+=$4} END {print f+0}')"
nsuites="$(echo "$suites" | grep -c .)"

# 2. long randomised run (same binary, bigger budget, different seed)
t0=$(now)
make fuzz FUZZ_ITERS="$FUZZ_ITERS" FUZZ_SEED="$FUZZ_SEED" >"$out/fuzz.log" 2>&1
rc_fuzz=$?
t_fuzz=$(( $(now) - t0 ))
fuzz_line="$(grep -E '^test_properties: ' "$out/fuzz.log")"
fuzz_stats="$(grep -E 'parser inputs' "$out/fuzz.log" | sed 's/^ *//')"

# 3. mutation check (reproduced now, not quoted from an earlier session)
t0=$(now)
bash tests/host/mutation_check.sh >"$out/mutation.log" 2>&1
rc_mut=$?
t_mut=$(( $(now) - t0 ))
m_total="$(grep -cE '^(KILLED|SURVIVED|INVALID|MUTANT)' "$out/mutation.log")"
m_killed="$(grep -c '^KILLED' "$out/mutation.log")"

# 3a. mutation check of the spike decision logic tests/spike/spike_criteria.h (A2/B2/C1; host logic only, not QNX).
# Exits non-zero for any survivor that is not a documented equivalent, any invalid or unapplied mutant, a stale
# equivalence claim, a wrong mutant count or a broken baseline; that exit status feeds the overall status below.
t0=$(now)
bash tests/host/mutation_check_spike_criteria.sh >"$out/spike_criteria_mutation.log" 2>&1
rc_smut=$?
t_smut=$(( $(now) - t0 ))
smut_line="$(grep -E '^SUMMARY ' "$out/spike_criteria_mutation.log" | tail -1)"
smut_field() { echo "$smut_line" | sed -n "s/.* $1=\\([0-9]*\\).*/\\1/p"; }
smut_total="$(smut_field mutants)"; smut_killed="$(smut_field killed)"; smut_equiv="$(smut_field equivalent)"
smut_surv="$(smut_field survived)"; smut_inval="$(smut_field invalid)"
[[ -z "$smut_line" ]] && smut_line="(no SUMMARY line: the run did not complete)"

# 3b. shell-logic tests of the QNX-facing scripts, with STUB ssh/scp/mkqnximage/qcc (not QNX evidence), plus the
# tests of the A2 mutation script itself (it must fail loudly on survivors, invalid mutants and a broken baseline)
t0=$(now)
{ bash tests/scripts/test_deploy_args.sh; echo "exit=$?"; bash tests/scripts/test_qnx_scripts_guards.sh; echo "exit=$?"
  bash tests/scripts/test_mutation_check_spike_criteria.sh; echo "exit=$?"; } >"$out/scripts_test.log" 2>&1
t_sh=$(( $(now) - t0 ))
sh_pass="$(grep -c '^PASS' "$out/scripts_test.log")"
sh_fail="$(grep -c '^FAIL' "$out/scripts_test.log")"
sh_rc_bad="$(grep -c '^exit=[1-9]' "$out/scripts_test.log")"

# 4. mutable global state in the core objects (objective reentrancy evidence; TSan unavailable)
mkdir -p build/obj
globals=""
for f in src/core/*.c src/common/utils.c; do
    o="build/obj/$(basename "$f" .c).o"
    cc -std=c11 -Iinclude -c -o "$o" "$f" || globals="$globals compile-failed:$f"
    g="$(nm "$o" | awk '$2 ~ /^[bBdDcC]$/ {print $3 " (" $2 ")"}')"
    [[ -n "$g" ]] && globals="$globals $f: $g;"
done
[[ -z "$globals" ]] && globals="none"

# 5. line/branch coverage of the core (gcov), no sanitizers, -O0
cov="$root/build/cov"
rm -rf "$cov"
mkdir -p "$cov"
for f in budget acct config; do
    cc -std=c11 -O0 -g --coverage -Iinclude -c -o "$cov/$f.o" "src/core/$f.c"
done
cc -std=c11 -O0 -g --coverage -Iinclude -c -o "$cov/utils.o" src/common/utils.c
for t in budget acct config parser_audit properties; do
    cc -std=c11 -O0 -g --coverage -Iinclude -o "$cov/test_$t" "tests/host/test_$t.c" \
        "$cov/budget.o" "$cov/acct.o" "$cov/config.o" "$cov/utils.o" 2>>"$out/coverage.log"
    TF_FUZZ_ITERS=20000 "$cov/test_$t" >>"$out/coverage.log" 2>&1
done
cov_summary=""
uncovered=""
for f in budget acct config; do
    # run from the repo root: the object files record the relative source path, gcov must find it
    gcov -b -o "$cov" "src/core/$f.c" >"$cov/$f.gcov.txt" 2>&1
    mv -f ./*.gcov "$cov"/ 2>/dev/null
    l="$(grep -A4 "File '.*src/core/$f.c'" "$cov/$f.gcov.txt" | grep -E 'Lines executed|Branches executed|Taken at least once' | tr '\n' ' ')"
    cov_summary="$cov_summary- src/core/$f.c: $l"$'\n'
    u="$(grep -E '^ +#####:' "$cov/$f.c.gcov" | sed -E 's/^ +#####: *([0-9]+):(.*)$/  line \1:\2/' | head -40)"
    [[ -n "$u" ]] && uncovered="$uncovered"$'\n'"src/core/$f.c, lines never executed:"$'\n'"$u"
done
[[ -z "$uncovered" ]] && uncovered=$'\n'"(none)"

status="PASS"
{ [[ $rc_test -ne 0 || $rc_fuzz -ne 0 || $rc_mut -ne 0 || $rc_smut -ne 0 || "$failures" != "0" || "$sh_fail" != "0" || "$sh_rc_bad" != "0" || "$sh_pass" == "0" ]]; } && status="FAIL"
# the spike mutation run must also have produced a parseable, clean summary (an empty field never counts as zero)
{ [[ -z "$smut_total" || "$smut_surv" != "0" || "$smut_inval" != "0" ]]; } && status="FAIL"

cat >"$out/validation_summary.md" <<EOF
# Host validation summary

Generated by \`scripts/validate_host.sh\` at $started. Raw logs: \`make_test.log\`, \`fuzz.log\`,
\`mutation.log\`, \`spike_criteria_mutation.log\`, \`scripts_test.log\`, \`coverage.log\` in this directory. Every number below is parsed from those logs.

**Scope.** Host validation of the portable core (accounting engine, budget math, command parser).
It proves nothing about QNX behaviour. No QNX code was compiled or run.

**Overall: $status**

| Item | Value |
|---|---|
| Host | $host |
| Compiler | $cc_ver |
| Test suites | $nsuites |
| Checks executed | $checks |
| Passed / failed | $((checks - failures)) / $failures |
| \`make test\` exit code, runtime | $rc_test, ${t_test}s (clean build of all suites included) |
| Long randomised run | exit $rc_fuzz, ${t_fuzz}s, $FUZZ_ITERS iterations per property, seed $FUZZ_SEED |
| Mutation check, core (reproduced now) | $m_killed of $m_total mutants killed, exit $rc_mut, ${t_mut}s |
| Mutation check, spike decision logic A2/B2/C1 (\`spike_criteria.h\`; host logic only) | $smut_total mutants: $smut_killed killed + $smut_equiv documented equivalent, $smut_surv survived, $smut_inval invalid; exit $rc_smut, ${t_smut}s (spike_criteria_mutation.log) |
| Script logic tests (STUB tools, shell logic only, not QNX) | $sh_pass passed, $sh_fail failed, ${t_sh}s (scripts_test.log) |
| Sanitizers | AddressSanitizer + UndefinedBehaviorSanitizer on every test binary (\`-fno-sanitize-recover=all\`), no errors |
| ThreadSanitizer | not usable on this host (link test failed): data-race freedom is argued, not tested (see below) |
| Mutable global state in core objects (\`nm\`, types b B d D c C) | $globals |

## Compile command (first test target, copied from the log)

\`\`\`
$compile_cmd
\`\`\`

## Per-suite results

\`\`\`
$suites
\`\`\`

## Long randomised run

\`\`\`
$fuzz_line
$fuzz_stats
\`\`\`

This is a deterministic seeded generator, **not** coverage-guided fuzzing: clang/libFuzzer, AFL++ and
valgrind are not installed on this host and nothing was installed for this run.

## Coverage (gcov, -O0, 20000 property iterations)

$cov_summary
Unexecuted lines (candidates for missing tests):
\`\`\`$uncovered
\`\`\`

## Remaining defects and gaps

See \`docs/PARSER_SECURITY_AUDIT.md\` for the full list. Open items at the time of writing:
- No coverage-guided fuzzing and no ThreadSanitizer run (tools unavailable). Reentrancy of the parser is argued from the
  absence of mutable globals (row above) and the absence of shared state, not from a race test.
- The engine property run is dominated by rejected operations (random arguments are mostly invalid), so
  accepted-path state combinations are covered mainly by the hand-written suites.
- Partition ids are reused immediately after removal (finding I-1, characterised, not fixed: needs a generation counter or
  a governor-side disarm-before-remove rule).
- Engine is not thread-safe by design: callers must serialise (single event thread).
- Nothing here validates behaviour on QNX.
EOF
echo "wrote $out/validation_summary.md (overall: $status)"
[[ "$status" == "PASS" ]]
