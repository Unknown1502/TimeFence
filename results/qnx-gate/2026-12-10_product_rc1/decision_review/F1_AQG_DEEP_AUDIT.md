# F1_AQG_DEEP_AUDIT: audit of the proposed F1 timer-arm instrumentation

Written for: the TimeFence owner / engineering lead.

## 0. Decision

**REQUIRES CHANGES.** F1 is not approved for working-copy implementation as drafted. It is approvable once changes C1 to C8 (section 5) are made and re-reviewed. It is not REJECTED: the goal (observe the arm/re-arm/pulse relationship inside the governor) is sound and cheap, and no alternative reaches the same data.

Scope and honesty notes:

- **Audit class: `deep`** under the AQG rule (blast radius outranks size). F1 touches the governor's hot path, the platform vtable (a cross-module contract) and the target-side timer call.
- **No external audit was transmitted.** The standing rule (memory: no external `/audit` without authorisation) holds. This is a local, single-reviewer audit and says so. If you want the independent cross-vendor audit that the `deep` class normally routes to, it needs your explicit authorisation first.
- **No production source was changed.** F1 existed before this task only as a description; there was no exact diff. I therefore wrote a draft diff **as an audit subject**, in a scratch copy only (`decision_review/f1_draft/`). The draft was never applied to the repo. Production hashes before and after are recorded in `INTEGRITY_REPORT.md`.
- Checks run were host-only: `git`-free diff of scratch copies, and `-fsyntax-only` compiles in WSL. No tests were run against the draft, no target contact.

## 1. What was audited

| Item | Value |
|---|---|
| Draft diff | `f1_draft/F1_PROPOSED_DIFF.patch` (191 lines, 66 changed), sha256 `128a245cdaaf80d6a9e9e637a2562dcc16c5b14dc6b7379c06c1ebc71c458500` |
| Generator | `f1_draft/make_draft.py` |
| Compile check | `f1_draft/syn.sh` and `f1_draft/syntax_check_output.txt` |
| Baseline | `f1_draft/production_hashes_before_draft.sha256` |

Content of the draft:

- `governor.h`: optional `int (*arm_prev_ns)(void*, int32_t, tf_ns_t*)` appended as the last member of `tf_platform_t`; new event `TF_EV_REARM` after `TF_EV_ERROR`; `bool arm_outstanding` in `tf_gmember_t`; counters `arms`, `rearms_outstanding`, `rearms_expired`, `pulses_unarmed` in `tf_gov_t`.
- `governor.c`: event-name case; the arm loop in `evaluate()` records whether the previous arm was outstanding, counts arms, reads the previous remaining time and emits `TF_EV_REARM` only when the read succeeded; `on_budget` clears the flag and counts a pulse that arrives with no outstanding arm; `enforce_part` and shutdown clear the flag.
- `platform_qnx.c/.h`: `timer_settime(..., &old)` captures the previous remaining time (`last_prev_ns`, `last_prev_valid`), a `p_arm_prev` accessor registered as `arm_prev_ns`.
- `timefenced.c`: stats buffer 200 to 360 bytes with the new counters appended.

## 2. Verified facts about the draft

| Check | Result |
|---|---|
| Patch applies cleanly to a scratch copy | yes |
| Core (`governor.c`) compiles with `-fsyntax-only` | yes |
| Existing host tests compile under the project's `-Werror -Wextra` | **no.** Adding a member to `tf_platform_t` triggers `-Wmissing-field-initializers` on the positional initialisers in the test fakes. This is a real defect of the vtable-member approach (finding F-1). |
| QNX platform file compiles | **not checkable on the host** (needs the QNX toolchain); syntax only was reviewed by reading |

## 3. Findings

Severity: **B** blocks approval, **M** must fix before target use, **N** note.

| # | Sev | Finding | Evidence | Required change |
|---|---|---|---|---|
| F-1 | B | Vtable member breaks the host test build under `-Werror -Wextra` (`-Wmissing-field-initializers`). A change that cannot build the existing tests cannot be verified. | section 2 | C1 |
| F-2 | B | The "previous remaining time" read from a *re-armed* timer is a **lower-bound observation, not the truth.** `timer_settime`'s old value is the time left on a timer that CPU-time accounting last updated; on a CPU-time timer under a busy vCPU it can be stale. The draft names the counters as if they were exact (`rearms_expired`). A counter named as fact but measuring an approximation will be misread. | reading of `platform_qnx.c`; QNX semantics of `ovalue` on a CPU-time timer are **unverified** | C3 |
| F-3 | M | Reading the old value is itself an **intervention**: passing `ovalue` changes the call. On QNX the effect on pending pulse delivery is not documented to be nil. F1 is meant to be an observer; if it perturbs the timer it contaminates the exact quantity being studied (re-arm semantics). | `ROOT_CAUSE_DISCRIMINATION_PLAN.md`, Q1 | C2, C7 |
| F-4 | M | Counters are only reported at shutdown. A SIGKILL, a crash or a watchdog kill loses them. Evidence for a FAIL run must survive abnormal ends. | `timefenced.c` stats path | C5 |
| F-5 | M | The hot path (`on_budget`) gains a member lookup (`gm_find`) per pulse. Cost on the target is not measured. A hot-path addition in a real-time governor needs a number, even if it looks small. | draft governor.c | C6 |
| F-6 | M | No unit tests exist for the new behaviour, and no mutants. The AQG behaviour-lock step requires RED before GREEN for production-path changes. | n/a | C4 |
| F-7 | M | Evidence integrity: if F1 is built into the same binary used for acceptance, the acceptance run is no longer the frozen build. Instrumented runs must be labelled diagnostic and must never be mixed with the frozen S1/S2 results. | `FINAL_DECISION.md` | C8 |
| F-8 | N | `TF_EV_REARM` is added at the end of the enum, so existing event numbering is preserved. Good. Consumers that mask `c & 1` for WINDOW are unaffected. Event ring size (512) can overflow earlier because more events are emitted; drops are counted already, but the analysis scripts assume a window-per-pulse cadence and need a check. | `governor.h` | include in C4 |
| F-9 | N | PULSE events already carry `a=consumed_ns, b=budget_ns`, which already gives CPU-time lateness. The earlier FIX_PLAN rationale for F1 ("we cannot see CPU-time lateness") **overstated** the gap. What F1 adds is only the arm-side view (was the previous arm outstanding, how much was left). | event layout in `governor.c` | corrected in this audit |
| F-10 | N | Stats buffer grows 200 to 360 bytes; the draft appends at the end so older parsers still read the old fields. The bound is hard-coded; any `snprintf` truncation check should be added. | draft timefenced.c | C1 |

## 4. Assessment against the four required axes

**Instrumentation correctness.** The control flow of the draft is plausible, but two quantities are overclaimed (F-2), and the observer may alter what it observes (F-3). Naming and semantics must say "observed lower bound" until XP-2 establishes how the old value behaves on a CPU-time timer.

**Real-time impact.** Per-arm cost: one extra pointer-to-struct argument to a system call and a copy; per pulse: one lookup. Both are small in absolute terms, but small is not measured (F-5). The governor loop is single-threaded and the dispatch cost sits on the enforcement path, which is exactly the delay under investigation. A target perturbation check is required before any instrumented result is interpreted.

**Evidence integrity.** Instrumented binaries must carry a distinct build identity, be hashed, be listed as diagnostic, and never replace the frozen acceptance build (F-7). The thresholds stay unchanged: S1 adaptive ≤10 permille, S1 hard ≤10, S2 p99 ≤2 ms.

**Verification.** Currently inadequate: the draft does not build the host tests and has no tests of its own (F-1, F-6).

## 5. Required changes (all must hold before re-review)

| # | Change |
|---|---|
| C1 | Do not add a member to `tf_platform_t`. Use a separate optional setter (`tf_gov_set_arm_observer(gov, fn)`), or update every initialiser explicitly and prove the host test build is clean under `-Werror -Wextra`. Add a `snprintf` truncation check for the larger stats buffer. |
| C2 | **Split F1 in two.** F1a: counters and the `TF_EV_REARM` event with no change to `timer_settime` arguments (arm count, pulses with no outstanding arm). F1b: `ovalue` read-back, **default off** (compile-time or run-time flag), enabled only for a labelled diagnostic run. |
| C3 | Rename counters to what they measure (`rearm_prev_nonzero_seen`, `rearm_prev_zero_seen`, `pulse_no_outstanding_arm`), and document them as lower-bound observations. |
| C4 | Add host tests: T1 arm counted; T2 re-arm while outstanding; T3 re-arm after pulse; T4 re-arm after enforcement; T5 observer absent (no crash, no event); T6 observer returns error; T7 pulse for unknown member; T8 shutdown clears flags; T9 counters appear in stats; T10 event ring overflow still counted; T11 `TF_EV_REARM` name; T12 WINDOW `c` flags unchanged; T13 stats buffer bound. Each must be RED before the change and GREEN after. Add mutants (flip the flag clear in `on_budget`, drop the `continue` on error, swap lower/upper bound) and show each is killed. **Instrumentation-disabled build must produce bit-identical output on `sim_enforcement` M0 to M6** compared with the unmodified build. |
| C5 | Make counters survive abnormal ends: emit them in the periodic stats record, not only at shutdown. |
| C6 | Run a host micro-benchmark of `on_budget` before and after. Define the target perturbation protocol (below) before any target use. |
| C7 | Before F1b is used on the target, run XP-2 (re-arm semantics probe with and without `ovalue`) to show reading the old value does not change pulse delivery. |
| C8 | Label instrumented builds as diagnostic with a distinct build id; never mix with frozen S1/S2 evidence; frozen thresholds unchanged. |

**Target perturbation protocol (proposed, not approved):** run the matched probe pair (with and without the observer) at the same load, compare arm-to-pulse delay distributions with the existing p10/p50/p90 method (`evidence/pulse2roll.awk`); accept the observer only if the p50 differs by less than the run-to-run spread already seen (arm to PULSE p50 about 9.2 to 9.3 ms, p10 to p90 about 8.5 to 10.1 ms). Starting `timefenced` for any such run needs `docs/STARTUP_REPORT.md` approved first (standing rule).

## 6. What F1 can and cannot establish

| Question | Can F1 answer it? |
|---|---|
| Is the delay in the governor's arm path or in the kernel? | Partly: F1a shows how often an arm happens while a previous arm is outstanding. |
| Does re-arming cancel or preserve the pending pulse? | **No.** F1 observes the governor, not the kernel's timer semantics. That is XP-2 (the target probe). |
| Why do 66 to 70% of S1 windows have no pulse? | **No** (not by itself). It narrows the candidates only. |
| Does it fix S1/S2? | **No.** It is observation. It cannot move a result across a threshold, and must not be presented as a fix. |

## 7. Re-review conditions

Re-audit is one pass, after C1 to C8, covering: the actual diff, host test output, mutant results, bit-identical comparison, and the micro-benchmark. Under the AQG rule this is **one** audit of the logical change, `deep`; the independent cross-vendor submission requires your explicit authorisation.
