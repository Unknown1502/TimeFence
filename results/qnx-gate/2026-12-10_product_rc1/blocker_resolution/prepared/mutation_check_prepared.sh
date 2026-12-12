#!/usr/bin/env bash
# Mutation check for the two pure-logic headers prepared in the blocker-resolution mission:
#   c4  -> c4_schedset_matrix/c4_expect.h   (tested by test_c4_expect.c)
#   p2  -> timer_probe2/p2_core.h           (tested by test_p2_core.c)
# HOST ONLY. It proves the host tests are able to detect a wrong decision rule; it proves nothing about QNX.
# Same outcome vocabulary and exit rules as tests/host/mutation_check_spike_criteria.sh:
#   KILLED / INVALID (does not compile, never counted as killed) / SURVIVED (test gap) / EQUIVALENT (documented) /
#   EQUIV-KILLED (stale documentation) / NOT APPLIED (pattern drifted).
# Every mutant is applied with sed to a scratch copy of the header; the repository files are never modified.
# The unmutated pair is built and run first (with AddressSanitizer + UBSan, so an out-of-range read counts as a detection);
# if that is not green the run stops with exit 2.
# Usage: bash mutation_check_prepared.sh c4|p2        (MUT_ONLY=<substring> runs a subset: the count check is skipped)
set -u -o pipefail
which_set="${1:-}"
here="$(cd "$(dirname "$0")" && pwd)"
case "$which_set" in
  c4) dir="$here/c4_schedset_matrix"; H=c4_expect.h; T=test_c4_expect.c; EXPECTED_MUTANTS=29 ;;
  p2) dir="$here/timer_probe2";       H=p2_core.h;   T=test_p2_core.c;   EXPECTED_MUTANTS=63 ;;
  s11) dir="$here/s11_sporadic";      H=s11_params.h; T=test_s11_params.c; EXPECTED_MUTANTS=62 ;;
  *) echo "usage: $0 c4|p2|s11"; exit 2 ;;
esac
only="${MUT_ONLY:-}"
work="$(mktemp -d)" || { echo "ERROR: mktemp failed"; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
listed=0; killed=0; equivalent=0; survived=0; invalid=0; notapplied=0; equiv_killed=0
CFLAGS="-std=c11 -g -O0 -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover=all"

build_run() {  # $1 directory holding the header + test; sets rc_build / rc_run
  rc_build=0; rc_run=0
  gcc $CFLAGS -I"$1" -o "$1/t.bin" "$1/$T" >"$work/build.log" 2>&1 || { rc_build=1; return; }
  "$1/t.bin" >"$work/run.log" 2>&1 || rc_run=$?
}

mkdir -p "$work/base" && cp "$dir/$H" "$dir/$T" "$work/base/" || { echo "ERROR: cannot copy sources"; exit 2; }
build_run "$work/base"
if [[ $rc_build -ne 0 || $rc_run -ne 0 ]]; then
  echo "BASELINE FAILED: the unmutated $T does not build and pass"; tail -5 "$work/build.log"; tail -5 "$work/run.log"; exit 2
fi
echo "BASELINE PASS ($T builds and passes under ASan+UBSan): $(tail -1 "$work/run.log")"

run_mutant() {  # $1 label, $2 sed expression, $3 optional: why this mutant is equivalent
  local label="$1" expr="$2" equiv="${3:-}"
  if [[ -n "$only" && "$label" != *"$only"* ]]; then return; fi
  listed=$((listed + 1))
  rm -rf "$work/t"; mkdir -p "$work/t"; cp "$dir/$H" "$dir/$T" "$work/t/"
  sed -i "$expr" "$work/t/$H" || { echo "ERROR: sed failed for: $label"; exit 2; }
  if cmp -s "$dir/$H" "$work/t/$H"; then printf 'NOT APPLIED  %s\n' "$label"; notapplied=$((notapplied + 1)); return; fi
  build_run "$work/t"
  if [[ $rc_build -ne 0 ]]; then printf 'INVALID      %s (does not compile)\n' "$label"; invalid=$((invalid + 1)); return; fi
  if [[ $rc_run -eq 0 ]]; then
    if [[ -n "$equiv" ]]; then printf 'EQUIVALENT   %s -- %s\n' "$label" "$equiv"; equivalent=$((equivalent + 1))
    else printf 'SURVIVED     %s\n' "$label"; survived=$((survived + 1)); fi
  else
    if [[ -n "$equiv" ]]; then printf 'EQUIV-KILLED %s (documented as equivalent but the suite fails)\n' "$label"; equiv_killed=$((equiv_killed + 1))
    else printf 'KILLED       %s (exit %d)\n' "$label" "$rc_run"; killed=$((killed + 1)); fi
  fi
}

if [[ "$which_set" == c4 ]]; then
  run_mutant "obs_schedset: success test rc != 0 instead of rc != -1"   's/if (rc != -1) {/if (rc != 0) {/'
  run_mutant "obs_schedset: failure with errno 0 reported as success"   's/return err > 0 ? err : -1;/return err >= 0 ? err : -1;/'
  run_mutant "obs_schedset: failure returns -1 instead of errno"        's/return err > 0 ? err : -1;/return -1;/'
  run_mutant "obs_schedset_r: negative return treated as success"       's/if (ret == 0) {/if (ret <= 0) {/'
  run_mutant "obs_schedset_r: negative return passed through as errno"  's/return ret > 0 ? ret : -1;/return ret;/'
  run_mutant "obs_schedset_r: zero is an error"                         's/if (ret == 0) {/if (ret == 1) {/'
  run_mutant "agree: != instead of =="                                  's/return obs_schedset == obs_schedset_r;/return obs_schedset != obs_schedset_r;/'
  run_mutant "agree: always true"                                       's/return obs_schedset == obs_schedset_r;/return 1;/'
  run_mutant "exp_from_errno: EPERM maps to ESRCH"                      's/return C4_EXP_EPERM;/return C4_EXP_ESRCH;/'
  run_mutant "exp_from_errno: ESRCH maps to EPERM"                      's/return C4_EXP_ESRCH;/return C4_EXP_EPERM;/'
  run_mutant "exp_from_errno: EINVAL maps to OK"                        's/return C4_EXP_EINVAL;/return C4_EXP_OK;/'
  run_mutant "exp_from_errno: zero maps to NONE"                        's/return C4_EXP_OK;/return C4_EXP_NONE;/'
  run_mutant "exp_from_errno: unknown errno maps to OK"                 's/return C4_EXP_NONE;/return C4_EXP_OK;/'
  run_mutant "verdict: anomaly threshold obs < -1"                      's/if (obs < 0) {/if (obs < -1) {/'
  run_mutant "verdict: anomaly check removed"                           's/if (obs < 0) {/if (0) {/'
  run_mutant "verdict: no-expectation check removed"                    's/if (doc == C4_EXP_NONE) {/if (0) {/'
  run_mutant "verdict: no-expectation applies to OK"                    's/if (doc == C4_EXP_NONE) {/if (doc == C4_EXP_OK) {/'
  run_mutant "verdict: match/differ inverted"                           's/== doc ? C4_V_MATCH_DOC : C4_V_DIFFERS_FROM_DOC/!= doc ? C4_V_MATCH_DOC : C4_V_DIFFERS_FROM_DOC/'
  run_mutant "verdict: always MATCH_DOC"                                's/return c4_exp_from_errno(obs) == doc ? C4_V_MATCH_DOC : C4_V_DIFFERS_FROM_DOC;/return C4_V_MATCH_DOC;/'
  run_mutant "name: MATCH_DOC text"                                     's/return "MATCH_DOC";/return "MATCH";/'
  run_mutant "name: DIFFERS_FROM_DOC text"                              's/return "DIFFERS_FROM_DOC";/return "DIFFERS";/'
  run_mutant "exp name: EPERM text"                                     's/return "EPERM";/return "EACCES";/'
  run_mutant "needs_restore: inverted"                                  's/return obs == 0;/return obs != 0;/'
  run_mutant "needs_restore: anomaly also restored"                     's/return obs == 0;/return obs <= 0;/'
  run_mutant "needs_restore: failure also restored"                     's/return obs == 0;/return 1;/'
  run_mutant "prio_ok: lower bound 0 accepted"                          's/prio >= 1 \&\&/prio >= 0 \&\&/'
  run_mutant "prio_ok: lower bound 2"                                   's/prio >= 1 \&\&/prio >= 2 \&\&/'
  run_mutant "prio_ok: upper bound 81 accepted"                         's/prio <= 80;/prio <= 81;/'
  run_mutant "prio_ok: upper bound 79"                                  's/prio <= 80;/prio <= 79;/'
fi

if [[ "$which_set" == p2 ]]; then
  # limits and constants
  run_mutant "limit min 20 -> 19"                    's/#define P2_LIMIT_MIN 20/#define P2_LIMIT_MIN 19/'
  run_mutant "limit min 20 -> 21"                    's/#define P2_LIMIT_MIN 20/#define P2_LIMIT_MIN 21/'
  run_mutant "limit max 600 -> 601"                  's/#define P2_LIMIT_MAX 600/#define P2_LIMIT_MAX 601/'
  run_mutant "limit max 600 -> 599"                  's/#define P2_LIMIT_MAX 600/#define P2_LIMIT_MAX 599/'
  run_mutant "max cpus 8 -> 9"                       's/#define P2_MAX_CPUS 8/#define P2_MAX_CPUS 9/'
  run_mutant "max cpus 8 -> 7"                       's/#define P2_MAX_CPUS 8/#define P2_MAX_CPUS 7/'
  run_mutant "default limit 60 -> 61"                's/c->limit_s = 60;/c->limit_s = 61;/'
  run_mutant "default spinner cpu pinned to 0"       's/c->spinner_cpu = -1;/c->spinner_cpu = 0;/'
  run_mutant "default receiver cpu pinned to 0"      's/c->receiver_cpu = -1;/c->receiver_cpu = 0;/'
  # label
  run_mutant "label: length 48 accepted"             's/n == 0 || n >= 48/n == 0 || n > 48/'
  run_mutant "label: empty accepted"                 's/n == 0 || n >= 48/n == 1 || n >= 48/'
  run_mutant "label: NULL treated as length 1"       's/s == NULL ? 0 : strlen(s)/s == NULL ? 1 : strlen(s)/'
  run_mutant "label: dot accepted"                   "s/c == '_' || c == '-'))/c == '_' || c == '-' || c == '.'))/"
  run_mutant "label: dash rejected"                  "s/ || c == '-'))/))/"
  run_mutant "label: underscore rejected"            "s/ || c == '_'//"
  run_mutant "label: 'z' rejected"                   "s/c <= 'z'/c < 'z'/"
  run_mutant "label: 'Z' rejected"                   "s/c <= 'Z'/c < 'Z'/"
  run_mutant "label: '9' rejected"                   "s/c <= '9'/c < '9'/"
  run_mutant "label: '0' rejected"                   "s/c >= '0'/c > '0'/"
  run_mutant "label: 'a' rejected"                   "s/c >= 'a'/c > 'a'/"
  run_mutant "label: 'A' rejected"                   "s/c >= 'A'/c > 'A'/"
  # integer parser
  run_mutant "parse_int: lower bound exclusive"      's/v < lo || v > hi/v <= lo || v > hi/'
  run_mutant "parse_int: upper bound exclusive"      's/v < lo || v > hi/v < lo || v >= hi/'
  run_mutant "parse_int: trailing garbage accepted"  "s/\*end != '..' || //"
  run_mutant "parse_int: empty string accepted"      "s/if (s == NULL || \*s == '..') {/if (s == NULL) {/"
  # option handling: duplicate detection
  run_mutant "dup --probe accepted"                  's/seen_probe++ || v == NULL/v == NULL/'
  run_mutant "dup --load accepted"                   's/seen_load++ || v == NULL/v == NULL/'
  run_mutant "dup --spinner-cpu accepted"            's/seen_sp++ || v == NULL/v == NULL/'
  run_mutant "dup --receiver-cpu accepted"           's/seen_rc++ || v == NULL/v == NULL/'
  run_mutant "dup --limit accepted"                  's/seen_lim++ || v == NULL/v == NULL/'
  run_mutant "dup --label accepted"                  's/seen_label++ || v == NULL/v == NULL/'
  run_mutant "dup --exits accepted"                  's/if (c->exits++) {/if (c->exits++ > 5) {/'
  run_mutant "dup --allow-hrt accepted"              's/if (c->allow_hrt++) {/if (c->allow_hrt++ > 5) {/'
  run_mutant "missing value accepted (--probe)"      's/seen_probe++ || v == NULL/seen_probe++/'
  run_mutant "unknown option accepted"               's/snprintf(err, errn, "unknown or incomplete option/c->exits += 0; return 0; snprintf(err, errn, "unknown or incomplete option/'
  # cross-option rules
  run_mutant "probe required check removed"          's/if (!seen_probe) {/if (0) {/'
  run_mutant "label required check removed"          's/if (!seen_label) {/if (0) {/'
  run_mutant "cpu-xproc without spin accepted"       's/c->probe == P2_CPU_XPROC \&\& c->load != P2_LOAD_SPIN/0/'
  run_mutant "mono-hrt without --allow-hrt accepted" 's/c->probe == P2_MONO_HRT \&\& !c->allow_hrt/0/'
  run_mutant "--allow-hrt with another probe"        's/c->probe != P2_MONO_HRT \&\& c->allow_hrt/0/'
  run_mutant "spinner cpu with idle load accepted"   's/c->load == P2_LOAD_IDLE \&\& c->spinner_cpu >= 0/0/'
  run_mutant "--exits without spin accepted"         's/c->exits \&\& c->load != P2_LOAD_SPIN/0/'
  run_mutant "cpu-xproc rule fires for mono too"     's/c->probe == P2_CPU_XPROC \&\& c->load != P2_LOAD_SPIN/c->load != P2_LOAD_SPIN/'
  # run mask
  run_mutant "runmask: cpu == ncpu accepted"         's/cpu < 0 || cpu >= ncpu/cpu < 0 || cpu > ncpu/'
  run_mutant "runmask: negative cpu accepted"        's/cpu < 0 || cpu >= ncpu/cpu < -1 || cpu >= ncpu/'
  run_mutant "runmask: ncpu 0 accepted"              's/ncpu < 1 ||/ncpu < 0 ||/' "with ncpu == 0 every cpu >= 0 is already >= ncpu, so the cpu range test rejects it: the ncpu < 1 guard is redundant"
  run_mutant "runmask: ncpu == max rejected"         's/ncpu > P2_MAX_CPUS/ncpu >= P2_MAX_CPUS/'
  run_mutant "runmask: ncpu > max accepted"          's/ncpu > P2_MAX_CPUS/ncpu > P2_MAX_CPUS + 1/'
  run_mutant "runmask: shifted by one"               's/(uint32_t)1u << cpu/(uint32_t)1u << (cpu + 1)/'
  # percentile
  run_mutant "pct: index clamp removed"              's/if (idx > n - 1) {/if (0) {/'
  run_mutant "pct: index clamp off by one"           's/if (idx > n - 1) {/if (idx > n) {/'
  run_mutant "pct: divisor 101"                      's/(int64_t)n \* p) \/ 100/(int64_t)n * p) \/ 101/'
  run_mutant "pct: empty array not guarded"          's/if (n <= 0) {/if (n < 0) {/'
  run_mutant "pct: clamp uses >= (same value)"       's/if (idx > n - 1) {/if (idx >= n - 1) {/' "when idx == n-1 both branches return sorted[n-1], so the result is identical"
  # sort
  run_mutant "sort: first element never moved"       's/while (j >= 0 \&\& v\[j\] > x)/while (j > 0 \&\& v[j] > x)/'
  run_mutant "sort: descending"                      's/v\[j\] > x/v[j] < x/'
  run_mutant "sort: size limit off by one"           's/n > P2_MAX_SAMPLES \* 4/n >= P2_MAX_SAMPLES * 4/'
  run_mutant "sort: negative n accepted"             's/if (n < 0 ||/if (n < -1 ||/'
  run_mutant "sort: stable comparison >= (same values)" 's/v\[j\] > x/v[j] >= x/' "equal int64 values are indistinguishable, so moving or keeping them gives the same array"
  # arithmetic helpers
  run_mutant "lateness: sign inverted"               's/return receipt_ns - target_ns;/return target_ns - receipt_ns;/'
  run_mutant "lateness: clamped at zero"             's/return receipt_ns - target_ns;/return receipt_ns > target_ns ? receipt_ns - target_ns : 0;/'
  run_mutant "overshoot: budget added"               's/ - budget_ns;/ + budget_ns;/'
  run_mutant "overshoot: delta reversed"             's/(cpu_at_receipt_ns - cpu_at_arm_ns)/(cpu_at_arm_ns - cpu_at_receipt_ns)/'
fi

if [[ "$which_set" == s11 ]]; then
  # make(): the documented sched_param constraints
  run_mutant "make: permille 0 accepted"                 's/permille < 1 || permille > 999/permille < 0 || permille > 999/'
  run_mutant "make: permille 1000 accepted"              's/permille < 1 || permille > 999/permille < 1 || permille > 1000/'
  run_mutant "make: permille 1 rejected"                 's/permille < 1 || permille > 999/permille < 2 || permille > 999/'
  run_mutant "make: permille 999 rejected"               's/permille < 1 || permille > 999/permille < 1 || permille > 998/'
  run_mutant "make: period 999999 ns accepted"           's/#define S11_PERIOD_MIN_NS 1000000LL/#define S11_PERIOD_MIN_NS 999999LL/' "999999 is coprime with 1000, so period x permille (1..999) is never a whole multiple of 1000 and the whole-nanosecond check rejects it anyway"
  run_mutant "make: period 1000000 ns rejected"          's/#define S11_PERIOD_MIN_NS 1000000LL/#define S11_PERIOD_MIN_NS 1000001LL/'
  run_mutant "make: period 1000000001 ns accepted"       's/#define S11_PERIOD_MAX_NS 1000000000LL/#define S11_PERIOD_MAX_NS 1000000001LL/' "1000000001 is coprime with 1000, so the whole-nanosecond check rejects it for every permille 1..999"
  run_mutant "make: period 1000000000 ns rejected"       's/#define S11_PERIOD_MAX_NS 1000000000LL/#define S11_PERIOD_MAX_NS 999999999LL/'
  run_mutant "make: normal priority 1 accepted"          's/normal_prio < S11_PRIO_MIN + 1 ||/normal_prio < S11_PRIO_MIN ||/' "with normal priority 1 the next guard (low priority must be >= 1 and below normal) rejects every low priority, so the result is the same"
  run_mutant "make: normal priority 2 rejected"          's/normal_prio < S11_PRIO_MIN + 1 ||/normal_prio < S11_PRIO_MIN + 2 ||/'
  run_mutant "make: normal priority 64 accepted"         's/normal_prio > S11_PRIO_MAX) {/normal_prio > S11_PRIO_MAX + 1) {/'
  run_mutant "make: normal priority 63 rejected"         's/normal_prio > S11_PRIO_MAX) {/normal_prio >= S11_PRIO_MAX) {/'
  run_mutant "make: low == normal accepted"              's/low_prio >= normal_prio/low_prio > normal_prio/'
  run_mutant "make: low = normal-1 rejected"             's/low_prio >= normal_prio/low_prio >= normal_prio - 1/'
  run_mutant "make: low priority 0 accepted"             's/low_prio < S11_PRIO_MIN ||/low_prio < 0 ||/'
  run_mutant "make: low priority 1 rejected"             's/low_prio < S11_PRIO_MIN ||/low_prio < S11_PRIO_MIN + 1 ||/'
  run_mutant "make: max_repl 0 accepted"                 's/max_repl < 1 ||/max_repl < 0 ||/'
  run_mutant "make: max_repl 1 rejected"                 's/max_repl < 1 ||/max_repl < 2 ||/'
  run_mutant "make: max_repl above bound accepted"       's/max_repl > S11_REPL_MAX_USED) {/max_repl > S11_REPL_MAX_USED + 1) {/'
  run_mutant "make: max_repl at bound rejected"          's/max_repl > S11_REPL_MAX_USED) {/max_repl >= S11_REPL_MAX_USED) {/'
  run_mutant "make: non-whole budget rounded silently"   's/if (num % 1000 != 0) {/if (0) {/'
  run_mutant "make: whole budget rejected"               's/if (num % 1000 != 0) {/if (num % 1000 == 0) {/'
  run_mutant "make: budget divisor 100"                  's/o->budget_ns = num \/ 1000;/o->budget_ns = num \/ 100;/'
  run_mutant "make: period not stored"                   's/o->period_ns = period_ns;/o->period_ns = 0;/'
  run_mutant "make: max_repl not stored"                 's/o->max_repl = max_repl;/o->max_repl = 0;/'
  # ns split
  run_mutant "split: seconds divisor"                    's/\*sec = ns \/ 1000000000LL;/*sec = ns \/ 100000000LL;/'
  run_mutant "split: nanoseconds modulus"                's/ns % 1000000000LL/ns % 100000000LL/'
  # integer parser
  run_mutant "parse_int: lower bound exclusive"          's/v < lo || v > hi/v <= lo || v > hi/'
  run_mutant "parse_int: upper bound exclusive"          's/v < lo || v > hi/v < lo || v >= hi/'
  run_mutant "parse_int: trailing garbage accepted"      "s/\*end != '..' || //"
  run_mutant "parse_int: empty string accepted"          "s/if (s == NULL || \*s == '..') {/if (s == NULL) {/" "every s11 option has a lower bound >= 1, so the 0 that strtol returns for an empty string is refused by the range check"
  # parse: required pid, pid range, defaults, modes
  run_mutant "parse: pid 1 accepted"                     's/s11_parse_int(v, 2, 2147483647/s11_parse_int(v, 1, 2147483647/'
  run_mutant "parse: pid 2 rejected"                     's/s11_parse_int(v, 2, 2147483647/s11_parse_int(v, 3, 2147483647/'
  run_mutant "parse: pid required check removed"         's/if (!sp) {/if (0) {/'
  run_mutant "parse: dup --pid accepted"                 's/if (sp++ ||/if (/'
  run_mutant "parse: dup --budget-permille accepted"     's/if (sb++ ||/if (/'
  run_mutant "parse: dup --period-ms accepted"           's/if (sd++ ||/if (/'
  run_mutant "parse: dup --normal-prio accepted"         's/if (sn++ ||/if (/'
  run_mutant "parse: dup --low-prio accepted"            's/if (sl++ ||/if (/'
  run_mutant "parse: dup --max-repl accepted"            's/if (sm++ ||/if (/'
  run_mutant "parse: dup --apply accepted"               's/if (sa++) {/if (sa++ > 5) {/'
  run_mutant "parse: dup --revert-rr accepted"           's/if (sr++ ||/if (/'
  run_mutant "parse: --budget-permille upper bound"      's/s11_parse_int(v, 1, 999, &c->permille)/s11_parse_int(v, 1, 1000, \&c->permille)/'
  run_mutant "parse: --period-ms upper bound"            's/s11_parse_int(v, 1, 1000, &c->period_ms)/s11_parse_int(v, 1, 1001, \&c->period_ms)/'
  run_mutant "parse: --normal-prio lower bound"          's/s11_parse_int(v, S11_PRIO_MIN + 1, S11_PRIO_MAX, &c->normal_prio)/s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX, \&c->normal_prio)/'
  run_mutant "parse: --low-prio upper bound"             's/s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX - 1, &c->low_prio)/s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX, \&c->low_prio)/'
  run_mutant "parse: --revert-rr upper bound"            's/s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX, &c->revert_prio)/s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX + 1, \&c->revert_prio)/'
  run_mutant "parse: --revert-rr lower bound"            's/s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX, &c->revert_prio)/s11_parse_int(v, 0, S11_PRIO_MAX, \&c->revert_prio)/'
  run_mutant "parse: default permille"                   's/#define S11_DEFAULT_PERMILLE 250/#define S11_DEFAULT_PERMILLE 251/'
  run_mutant "parse: default period"                     's/#define S11_DEFAULT_PERIOD_MS 10/#define S11_DEFAULT_PERIOD_MS 11/'
  run_mutant "parse: default normal priority"            's/#define S11_DEFAULT_NORMAL_PRIO 30 /#define S11_DEFAULT_NORMAL_PRIO 31 /'
  run_mutant "parse: default low priority"               's/#define S11_DEFAULT_LOW_PRIO 1$/#define S11_DEFAULT_LOW_PRIO 2/'
  run_mutant "parse: default max_repl"                   's/#define S11_DEFAULT_MAX_REPL 4/#define S11_DEFAULT_MAX_REPL 5/'
  run_mutant "parse: --apply leaves dry-run mode"        's/c->mode = S11_APPLY;/c->mode = S11_DRY;/'
  run_mutant "parse: --revert-rr selects apply mode"     's/c->mode = S11_REVERT;/c->mode = S11_APPLY;/'
  run_mutant "parse: apply+revert exclusion removed"     's/if (sa && sr) {/if (0) {/'
  run_mutant "parse: revert accepts permille"            's/(sb || sd || sn || sl || sm)/(sd || sn || sl || sm)/'
  run_mutant "parse: revert accepts period"              's/(sb || sd || sn || sl || sm)/(sb || sn || sl || sm)/'
  run_mutant "parse: revert accepts normal priority"     's/(sb || sd || sn || sl || sm)/(sb || sd || sl || sm)/'
  run_mutant "parse: revert accepts low priority"        's/(sb || sd || sn || sl || sm)/(sb || sd || sn || sm)/'
  run_mutant "parse: revert accepts max_repl"            's/(sb || sd || sn || sl || sm)/(sb || sd || sn || sl)/'
  run_mutant "parse: revert exclusion removed"           's/if (sr \&\& (sb || sd || sn || sl || sm)) {/if (0) {/'
fi

status=PASS
if [[ -z "$only" && $listed -ne $EXPECTED_MUTANTS ]]; then
  echo "ERROR: evaluated $listed mutants, expected $EXPECTED_MUTANTS (a mutant was added or removed without updating EXPECTED_MUTANTS)"; status=FAIL
fi
[[ -n "$only" ]] && echo "NOTE: partial run (MUT_ONLY='$only'); the mutant-count check was skipped"
if (( survived + invalid + notapplied + equiv_killed > 0 )); then status=FAIL; fi
echo "SUMMARY set=$which_set mutants=$listed killed=$killed equivalent=$equivalent survived=$survived invalid=$invalid not_applied=$notapplied equivalent_killed=$equiv_killed baseline=PASS"
echo "VERDICT $status"
[[ "$status" == PASS ]] || exit 1
exit 0
