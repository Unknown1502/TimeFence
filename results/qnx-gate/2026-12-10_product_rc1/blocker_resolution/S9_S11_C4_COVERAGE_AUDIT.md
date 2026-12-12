# S9_S11_C4_COVERAGE_AUDIT.md

P2: audit of the four rows that have no executed, plan-conformant evidence. For each: what the plan requires, what exists, what was added in this mission, what is still missing, and the state. **Nothing here ran on the target.** No acceptance criterion, threshold, duration or budget was changed or invented.

Host validation log of everything below: `host_validation/host_validation_run1.log` (`OVERALL rc=0`); existing S9 tests re-run: `host_validation/s9_existing_host_tests_rerun1.log`.

| Row | Plan text (docs/TEST_PLAN.md) | State |
|---|---|---|
| S9 | "Demoted client -> server at prio 30. Server-side CPU billed to the server, not the client partition. Measured and documented as a known escape." | implemented, never run: **PREPARED, AWAITING APPROVAL** |
| S11 | "the S1 workload with the hog's threads set to SCHED_SPORADIC (budget 25 % of 10 ms) instead of TimeFence. Pass criteria to be frozen in writing by the user before the first run." | criteria unfrozen: **BLOCKED, user decision**; report-only tooling prepared |
| C4 | recorded row (INFORMATIONAL): cross-process SchedGet/SchedSet permission | direct matrix prepared and built: **PREPARED, AWAITING APPROVAL** |
| S2 | "Per-window consumed vs budget from governor stats and the independent CPU clock agree within 1 tick per member. p99 overshoot <= ncpu x (tick + 1 ms)." | evaluator prepared, sampler and user decisions missing: **PARTIALLY RESOLVED** |

---

## 1. S9 (IPC / priority inheritance)

**Existing implementation** (pre-dates this mission): `workloads/tf_ipc.c` (server and client, bounded arguments, `--fixed` for a `_NTO_CHF_FIXED_PRIORITY` channel), scenario `s_s9` in `tests/target/product_suite_remote.sh` (opt-in, not in the default scenario list), `tests/target/s9_collect.sh`, `tests/target/s9_eval.awk`.

**What I checked this session**

* Evaluator host tests re-run: **23 checks, 0 failures**. Mutation check re-run: **14 mutants, 14 killed, 0 not killed** (`host_validation/s9_existing_host_tests_rerun1.log`).
* The scenario creates partition `s9` at 10 % / 100 ms adaptive, starts a prio-30 server (`--fixed` variant is the judged one; the priority-inheriting default channel is an informational variant with no criterion), runs a prio-20 client with `--spin-ms 12` so that it is demoted, and collects the server's CPU clock, the client's CPU clock, and the partition's per-window consumption.
* `s9_eval.awk` derives its verdict only from quantities the plan sentence names: **(A)** the server's own CPU clock shows at least the work its requests asked for; **(B)** the partition's accounted CPU does not exceed the client process's own CPU (so server CPU is not billed to the client partition). Missing or non-numeric values, an unserved request, or no request from a demoted sender give `INCOMPLETE`, never PASS. The escape observation (server priority while the sender was demoted) is reported and not part of the verdict.

**Findings (no production change proposed)**

1. The operationalisation (A)+(B) is an *interpretation* of "billed to the server, not the client partition", made by an earlier session; it adds no threshold but it is a definitional choice. **The user should confirm it before the first run.** If they want a different reading, the evaluator is a 35-line awk file with a mutation check.
2. (B) is sound: the sum of per-window consumption telescopes into the client's own CPU-clock readings, so it can exceed the client's final reading only if other CPU was billed to the client partition.
3. The S9 run needs the **governor**, so it needs the separate approval in `APPROVAL_REQUESTS.md` (AR-6). The late budget pulse (S1/S2 root cause) delays the demotion but does not change what (A) and (B) test; it can, however, make "no request from a demoted sender" (INCOMPLETE) more likely.

**State: PREPARED, AWAITING APPROVAL.**

## 2. S11 (SCHED_SPORADIC baseline)

**What the plan allows:** run the S1 workload with the hog's threads set to `SCHED_SPORADIC` (budget 25 % of 10 ms) instead of TimeFence. The criteria are the user's to freeze. **I therefore implemented no pass/fail rule.**

**Added (`prepared/s11_sporadic/`)**

* `s11_params.h`, pure logic. It turns "25 % of 10 ms" into a `sched_param` and refuses what the `sched_param` page says QNX refuses: priority must be above `sched_ss_low_priority`; the initial budget must be smaller than the replenishment period; `sched_ss_max_repl` must be smaller than `SS_REPL_MAX`. Strict parser (each option once; pid >= 2; `--apply` and `--revert-rr` mutually exclusive; `--revert-rr` takes no sporadic parameters). A budget that is not a whole number of nanoseconds is refused instead of rounded.
* `s11_apply.c`, a target program: lists the threads of **one** pid (`/proc/<pid>/ctl`, `DCMD_PROC_TIDSTATUS`, as `platform_qnx.c` does), reads each with `SchedGet`, and by default only prints `WOULD_SET ...` (**dry run is the default**). `--apply` sets `SCHED_SPORADIC`, `--revert-rr PRIO` puts `SCHED_RR` back; each change is followed by a read-back line. It refuses pid < 2, its own pid, a process with 64 or more threads (it will not change a partial set), and any thread it could not first read. qcc `-Wall -Wextra -Werror -O2` clean (`build_trial_6`, sha256 `0db7d89d...`).
* Host tests `test_s11_params.c`: **85 checks, 0 failed**; mutation check **62 mutants, 58 killed, 4 documented equivalent, 0 survived** (the four are reasoned in the script: periods 999999 and 1000000001 ns can never be a whole-nanosecond budget; normal priority 1 is already refused by the low-priority guard; an empty string is refused by every option's range check).
* Negative tests include: budget equals period, budget 0 and 1000 permille, period out of range, low priority equal to or above the normal priority, `max_repl` 0 and above the bound, duplicate options, missing and empty values, `--pid 1`, `--apply` with `--revert-rr`, `--revert-rr` with sporadic parameters.

**Two values the plan does not give (declared defaults, the user must confirm before any run):** low priority **1** (TimeFence's adaptive mode demotes to the lowest priority, so the arms are comparable) and `max_repl` **4** (the POSIX minimum `_POSIX_SS_REPL_MAX`; SDP `limits.h`).

**Not implemented (and why):** the S11 *scenario* in the suite (start hog and periodic task, apply the policy, 60 s, record the same miss-rate and lateness fields as S1, report side by side). It needs the user's frozen criteria to know what "report side by side" must compute, and it is a target run. **Open technical question, not an assumption:** the kernel's sporadic depletion/replenishment may ride the same timer-interrupt path that delivers the CPU-time timer late; an S11 run on this guest could therefore show a similar overshoot. That would be a result about the guest, not about `SCHED_SPORADIC`.

**State: criteria BLOCKED (user decision); tooling PARTIALLY RESOLVED (prepared, built, host-tested; scenario arm and run missing).**

## 3. C4 (cross-process SchedSet permissions)

**Why it is open:** the first C4 attempt stopped at `open(/proc/<pid>/ctl)` (EPERM). The isolation run (`results/qnx-gate/2026-12-10_c4_isolation/NOTES.txt`) saw **ESRCH** from `SchedGet/SchedSet(pid, tid = 1)` as uid 1000 against both a root hog and a **same-uid** hog; the root control worked. The documentation (`RESEARCH_SOURCES.md` D1/D2) says `PROCMGR_AID_SCHEDULE` is needed only for a **different** uid and lists EPERM, not ESRCH, for a missing permission. The observation contradicts a plain reading of the documentation and its cause is **unknown**. That run never tried an allowed ability, a denied ability, an invalid pid or tid, or `SchedSet_r()`.

**Added (`prepared/c4_schedset_matrix/`)**

* `c4_expect.h`: pure decision logic. Normalises `SchedSet` (rc -1 plus errno) and `SchedSet_r` (returns the error number, no errno) into one observed code with the two kept separate in the output, checks they agree, and compares with the documented expectation. A mismatch is reported as `DIFFERS_FROM_DOC`, never as a TimeFence failure; a self-contradictory observation is `ANOMALY`. Host tests **60 checks, 0 failed**; mutation check **29 mutants, 29 killed**.
* `c4_matrix.c` (root only; qcc `-Werror` clean; sha256 `d6df6242...`, identical in three builds): fifteen cases, each in a fresh forked caller with a fresh sleeping child target, every successful change undone, `alarm(40)` on targets, `alarm(15)` per case, `--limit 20..300`:

| Case | Caller | Target | Documented expectation |
|---|---|---|---|
| K01 | root | own thread, tid 0 | OK |
| K02 | root | tid 0 with a bogus pid (pid must be ignored) | OK |
| K03 | root | invalid policy 9999 | EINVAL |
| K04 | root | nonexistent pid | ESRCH |
| K05 | root | valid pid, nonexistent tid 9999 | ESRCH |
| K06 | root | process of uid A (control) | OK |
| K07 | root with `PROCMGR_AID_SCHEDULE` **denied** | process of uid A | EPERM |
| K08 | uid A | process of the **same** uid A | OK (the recorded ESRCH contradicts this) |
| K09 | uid A | process of uid B | EPERM |
| K10 | uid A | root process | EPERM |
| K11 | uid A, SCHEDULE **allowed** | process of uid B | OK |
| K12 | uid A, SCHEDULE allowed | root process | OK |
| K13 | uid A | own thread, lower priority | OK |
| K14 | uid A | own priority above the unprivileged maximum, no ability | EPERM |
| K15 | uid A, `PROCMGR_AID_PRIORITY` allowed | same | OK |

  Return value and errno of `SchedSet`, the return value of `SchedSet_r`, `SchedGet`'s result, the agreement flag and both restore results are printed per case. Abilities are set while still root, then the uid is dropped.

**Coverage gaps that remain (stated, not hidden):** the matrix covers `SchedGet/SchedSet`; it does **not** exercise `devctl(DCMD_PROC_TIDSTATUS)` on `/proc/<pid>/ctl` for a foreign process (the thread-listing step of the governor; `PROCMGR_AID_XPROCESS_DEBUG` is the documented ability, D2), `SIGEV_PULSE` to a different-uid channel (`PROCMGR_AID_CONNECTION`), or `SIGSTOP/SIGCONT` permissions used by hard mode. The governor runs as root in every frozen run, so none of these changed a result; they would matter for a non-root deployment. They are candidates for a second, separately approved matrix.

**State: PREPARED, AWAITING APPROVAL** (AR-2).

## 4. S2 (budget accounting accuracy), plan-conformant

See `S1_S2_DIAGNOSTIC_DESIGN.md` section 6. In short: `s2_plan_eval.awk` and its test (34 checks under mawk and gawk) are ready; the independent per-window CPU sampler is **not implemented**; the plan does not define where the independent clock is read, which mode (hard or adaptive) to use, or the sampling spacing, so three decisions are the user's. The frozen S2 (hard 25 %/100 ms, 10 s, overshoot only) remains a **variant** and its FAIL stands.

**State: PARTIALLY RESOLVED.**

## 5. What this audit does not claim

It does not claim any of these rows passes. It does not claim the prepared programs behave on QNX as designed (they were only compiled with qcc and host-tested for their pure logic). It does not decide the S9 or S11 criteria.
