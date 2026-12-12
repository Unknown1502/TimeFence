#!/usr/bin/env bash
# Mutation check for src/core/governor.c (the pure enforcement / restore / leak-scan / member-lifecycle logic).
# HOST ONLY: exercised through tests/host/test_governor.c with a fake platform. It proves nothing about QNX behaviour.
#
# Each mutant is applied with sed to a scratch copy of include/ src/ tests/ Makefile (the repository is never modified),
# built and run against test_governor. Outcomes, one line each:
#   KILLED        compiled and the suite failed (a crash or sanitizer abort counts as detection)
#   INVALID       did not compile (reported separately, never counted as killed)
#   SURVIVED      compiled and the suite still passed, NOT documented as equivalent: a test gap
#   EQUIVALENT    documented equivalent mutant (3rd argument gives the reason) that survived, as expected
#   EQUIV-KILLED  a documented equivalent that got killed: the documentation is stale
#   NOT APPLIED   the sed expression changed nothing (the source drifted away from the pattern)
# The unmutated copy is built and tested first; if it is not green the run stops (exit 2).
# Exit status: 0 only if the baseline is green, exactly EXPECTED_MUTANTS were evaluated and none SURVIVED / INVALID /
# NOT APPLIED / EQUIV-KILLED. 1 = a mutation finding. 2 = environment or baseline error.
# Needs bash, make, cc, GNU sed, cmp, cp, mktemp. No network. Usage: bash tests/host/mutation_check_governor.sh
set -u -o pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
H=src/core/governor.c
EXPECTED_MUTANTS=44
work="$(mktemp -d)" || { echo "ERROR: mktemp failed"; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
listed=0; killed=0; equivalent=0; survived=0; invalid=0; notapplied=0; equiv_killed=0

fresh_copy() { rm -rf "$1"; mkdir -p "$1" && cp -r "$src/include" "$src/src" "$src/tests" "$src/Makefile" "$1/"; }
build() { make -C "$1" build/host/test_governor >"$work/build.log" 2>&1; }
run_test() { "$1/build/host/test_governor" >"$work/run.log" 2>&1; }

fresh_copy "$work/base" || { echo "ERROR: cannot copy the repository tree"; exit 2; }
if ! build "$work/base" || ! run_test "$work/base"; then
  echo "BASELINE FAILED: the unmutated test_governor does not build and pass; mutant results would be meaningless"
  tail -5 "$work/build.log" 2>/dev/null; tail -5 "$work/run.log" 2>/dev/null
  exit 2
fi
echo "BASELINE PASS (unmutated test_governor builds and passes)"

run_mutant() {  # $1 label, $2 sed expression, $3 optional: why this mutant is equivalent
  local label="$1" expr="$2" equiv="${3:-}" rc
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

# ---- restore path (what makes a stop / window roll safe) ----
run_mutant "restore: saved priority replaced by the low priority"   's/m->saved\[k\]\.policy, m->saved\[k\]\.prio)/m->saved[k].policy, TF_LOW_PRIO)/'
run_mutant "restore: saved policy ignored (policy 0)"               's/m->saved\[k\]\.tid, m->saved\[k\]\.policy, m->saved\[k\]\.prio/m->saved[k].tid, 0, m->saved[k].prio/'
run_mutant "restore: last saved thread skipped"                     '/^static uint32_t restore_member/,/^}/ s/for (uint32_t k = 0; k < m->nsaved; k++) {/for (uint32_t k = 0; k + 1 < m->nsaved; k++) {/'
run_mutant "restore: nsaved not cleared"                            's/^    m->nsaved = 0;$/    ;/'
run_mutant "restore: member stays marked enforced"                  's/^    m->enforced = false;$/    ;/'
run_mutant "restore: partition stays marked enforced"               's/^    gp->enforced = false;$/    ;/'
run_mutant "restore: hard/adaptive test inverted"                   's/if (mode == TF_MODE_HARD) {/if (mode != TF_MODE_HARD) {/'
run_mutant "restore: restores counter not incremented"              's/^        g->restores++;$/        ;/'
run_mutant "restore: failures not counted (set_sched)"              '/m->saved\[k\].prio);/,/done++;/ s/(\*fail)++;/;/'
run_mutant "restore: shutdown skips restore_part"                   's/failures += restore_part(g, i);/failures += 0;/'
run_mutant "restore: window roll does not restore"                  's/^    (void)restore_part(g, part);\r\?$/    ;/'
run_mutant "restore: remove-partition does not restore first"       '/^static void remove_part_members/,/^}/ s/^    (void)restore_part(g, part);$/    ;/'
# ---- enforcement ----
run_mutant "enforce: mode captured from live mode not enforcement" 's/if (gp->enforced_mode == TF_MODE_HARD) {/if (gp->mode == TF_MODE_HARD) {/'
run_mutant "enforce: enforced_mode never recorded"                  's/^        gp->enforced_mode = gp->mode;$/        ;/'
run_mutant "enforce: already-enforced members re-enforced"          's/if (!m->in_use || m->enforced) {/if (!m->in_use) {/'
run_mutant "enforce: member timer not disarmed"                     's/^        (void)g->plat.arm_cpu(g->plat.ctx, m->pid, 0);$/        ;/'
run_mutant "enforce: member not marked enforced"                    's/^        m->enforced = true;$/        ;/'
run_mutant "enforce: enforcements counter not incremented"          's/^        g->enforcements++;$/        ;/'
run_mutant "enforce: stop failure not counted"                      '/OP_STOP, rc);/{n;s/fail++;/;/}'
run_mutant "enforce: stop failure still marks enforced"             '/OP_STOP, rc);/{n;n;s/continue;/;/}'
# ---- demotion / leak scan ----
run_mutant "demote: thread-table overflow check off by one"         's/m->nsaved >= TF_MAX_SAVED_TIDS/m->nsaved > TF_MAX_SAVED_TIDS/'
run_mutant "demote: leaked thread test < instead of <="             's/if (prio <= TF_LOW_PRIO) {/if (prio < TF_LOW_PRIO) {/'
run_mutant "demote: original priority overwritten on re-demote"     's/rc = g->plat.set_sched(g->plat.ctx, m->pid, tids\[i\], s->policy, TF_LOW_PRIO);/s->prio = TF_LOW_PRIO; rc = g->plat.set_sched(g->plat.ctx, m->pid, tids[i], s->policy, TF_LOW_PRIO);/'
run_mutant "demote: failed demotion keeps the saved slot"           's/^                m->nsaved--; \/\* not demoted: nothing to restore \*\/$/                ;/'
run_mutant "demote: tid match inverted"                             's/if (m->saved\[k\].tid == tids\[i\]) {/if (m->saved[k].tid != tids[i]) {/'
run_mutant "demote: saved priority not recorded"                    's/^        ns->prio = prio;$/        ns->prio = TF_LOW_PRIO;/'
run_mutant "demote: leak counter not incremented (re-raise)"        '/The thread raised its own priority/,/continue;/ s/g->leaks++;/;/'
run_mutant "demote: enforce pass reports leaks"                     's/done += demote_member(g, part, m, \&fail, false);/done += demote_member(g, part, m, \&fail, true);/'
run_mutant "leak scan: interval window/4 -> window/2"               's/p->window_ns \/ 4 > TF_LEAK_MIN_NS ? p->window_ns \/ 4/p->window_ns \/ 2 > TF_LEAK_MIN_NS ? p->window_ns \/ 2/'
run_mutant "leak scan: hard-mode partitions scanned as well"        's/ || gp->enforced_mode != TF_MODE_ADAPTIVE//'
# ---- member lifecycle / decision ----
run_mutant "evaluate: new members of an enforced partition not enforced" 's/if (gp->enforced || tf_budget_should_enforce(remaining, g->tick_ns)) {/if (tf_budget_should_enforce(remaining, g->tick_ns)) {/' "defensive guard: consumption only grows inside a window (members' usage moves to retired_ns on leave/exit) and budget_ns is fixed until the roll, so remaining <= epsilon already holds whenever gp->enforced; no input sequence reaches the difference"
run_mutant "evaluate: arm share ignores member count"               's/tf_budget_arm_share(remaining, nm, g->tick_ns, \&share)/tf_budget_arm_share(remaining, 1, g->tick_ns, \&share)/'
run_mutant "evaluate: empty partition keeps enforced flag"          's/^        gp->enforced = false; \/\* nobody left to restore; the next activation starts clean \*\/$/        ;/'
run_mutant "observe: exited member not dropped"                     '/emit(g, TF_EV_EXIT, part, m->pid, rc, 0, 0, 0);/{n;s/m->in_use = false;/;/}'
run_mutant "observe: exited member CPU clock not released"          '/^static void observe_all/,/^}/ s/(void)g->plat.release(g->plat.ctx, m->pid);/;/'
run_mutant "on_exit: member slot not freed"                         '/^tf_status_t tf_gov_on_exit/,/^}/ s/m->in_use = false;/;/'
run_mutant "remove: member slots not freed"                      '/^static void remove_part_members/,/^}/ s/m->in_use = false;/;/' "the partition's gov slot is memset to zero a few lines later in the REMOVE command, after tf_acct_remove succeeded; the flag is never read in between"
# ---- command layer / join validation ----
run_mutant "join: pid < 2 accepted"                                 's/c.pid < 2 || c.pid == g->self_pid/c.pid < 0 || c.pid == g->self_pid/'
run_mutant "join: governor's own pid accepted"                      's/ || c.pid == g->self_pid)/)/'
run_mutant "join: unreadable CPU clock accepted"                    '/case TF_CMD_JOIN/,/case TF_CMD_NONE/ s/^        if (rc != 0) {$/        if (rc != 0 \&\& c.pid < 0) {/'
run_mutant "join: idle partition window not restarted"              's/^        if (was_idle) {$/        if (was_idle \&\& c.pid < 0) {/'
run_mutant "init: tick bound removed"                               's/ || tick_ns == 0 || tick_ns > TF_NS_PER_S)/)/'
run_mutant "deadline: leak deadline ignored"                        's/if (g->next_leak_ns != 0 \&\& (!have || g->next_leak_ns < best)) {/if (0) {/'
run_mutant "timer: idle partitions are rolled too"                  's/ \&\& p->nmembers > 0 \&\& p->window_start_ns + p->window_ns <= now/ \&\& p->window_start_ns + p->window_ns <= now/'

echo "SUMMARY mutants=$listed killed=$killed equivalent=$equivalent survived=$survived invalid=$invalid not_applied=$notapplied equiv_killed=$equiv_killed expected=$EXPECTED_MUTANTS"
rc=0
[[ $survived -ne 0 || $invalid -ne 0 || $notapplied -ne 0 || $equiv_killed -ne 0 ]] && rc=1
[[ $listed -ne $EXPECTED_MUTANTS ]] && { echo "ERROR: evaluated $listed mutants, expected $EXPECTED_MUTANTS"; rc=1; }
exit $rc
