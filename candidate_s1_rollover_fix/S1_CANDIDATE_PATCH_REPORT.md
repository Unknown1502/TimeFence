# S1 rollover candidate — patch and replay report

## Status and scope

This is a separate, unqualified candidate. It does not modify product `src/`/`include/`, frozen binaries, frozen logs, acceptance thresholds, VM configuration, or Windows boot/security settings. The copied portable core is under `candidate_s1_rollover_fix/src/core/`; the QNX-specific absolute-timer adapter is under `candidate_s1_rollover_fix/src/qnx/`.

Frozen criteria remain adaptive S1 <=10 permille, hard S1 <=10 permille, and S2 p99 <=2 ms. No acceptance claim is made.

## Candidate behavior

The existing governor re-arms every unenforced member with a relative CPU-time timer during `evaluate()`, including after a window roll. The candidate tracks the active process-CPU-clock deadline per enrolled member and:

1. Queries `timer_getexpstatus()` before considering a change to an active timer. QNX status `0` means expired; `-1/EINVAL` means not expired.
2. Preserves an expired arm until its pulse is handled.
3. If an arm is still active, never moves its deadline later. It changes the timer only if the new desired deadline is earlier, and uses `TIMER_ABSTIME`.
4. Clears the active-arm state on pulse handling, enforcement/disarm, or member exit.
5. Carries overrun debt in the candidate accounting engine. Each roll computes effective charge as prior debt plus current-window CPU use; charge above the window budget becomes the next window's debt. `tf_acct_remaining()` subtracts that debt before the current-window CPU use, so a delayed pulse is not judged against an uncharged fresh budget. Unused budget repays debt over later windows, and a new activation after the partition goes idle starts debt-free.
6. Keeps enforcement continuous across rollover when carried debt leaves no budget (or reaches the existing one-tick enforcement guard). A previously enforced member is not briefly restored only to be stopped/demoted again. Enforcement is based on actual observed prior use and existing threshold behavior, not an artificial timer-only early trigger.
7. Exposes `debt_ns` in partition status and marks the window overrun flag when effective charge, including carryover, exceeds budget.

The policy intentionally changes rollover behavior: real excess CPU use is charged against following windows until repaid by unused budget. This is a candidate accounting rule, not evidence that the frozen acceptance thresholds have been met.

The QNX adapter adds `arm_cpu_abs` and `cpu_timer_expired` callbacks. The original relative callback remains for disarming. A timer pulse still triggers normal measurement; the candidate does not assume that an old pulse authorizes early enforcement in a fresh window.

## Regression and mutation coverage

The focused regression reproduces the measured late-expiry shape in both adaptive and hard modes: 107 trials each with CPU time 8.538 ms beyond the prior deadline while the fake `timer_getexpstatus` reports not expired. It asserts the active deadline stays unchanged, no later absolute arm is issued, and the candidate does not enforce early in the new window. A separate case verifies an already-expired, unhandled timer is left intact.

`tests/test_mutation.py` includes two mutations: moving an active deadline later and discarding carried debt. Each must fail its matching targeted regression; otherwise the mutation test fails.

## Host build and test results

Built the portable governor candidate under WSL Ubuntu with GCC 13.3.0, strict warnings, ASan, and UBSan:

```text
-std=c11 -O1 -g -Wall -Wextra -Wpedantic -Werror
-Wconversion -Wshadow -Wstrict-prototypes -Wmissing-prototypes
-fsanitize=address,undefined -fno-sanitize-recover=all
```

Recorded results:

- `results/unit_test.log`: full copied governor suite plus candidate regressions; **2,965 checks, 0 failures**, including late-expiry, debt repayment, delayed-pulse rollover, and idle-reactivation cases.
- `results/mutation_test.log`: both “move active deadline later” and “discard carried rollover debt” mutants are **killed** by their focused regressions.
- `results/host_replay.txt`: frozen-data replay summary and explicit identifiability limits.
- `build/test_governor`: strict host executable.

The host build uses strict warnings, ASan, and UBSan. It does not validate QNX `timer_settime(TIMER_ABSTIME)` behavior or timer-service delivery. The earlier QNX build and S1/S2 measurements were made against the deadline-preservation revision before this debt change; the debt revision has not been built or executed on QNX. A strict QNX target build and an explicitly approved controlled validation run remain required before integration.

## Replay against frozen evidence

The following replay is from the earlier deadline-only candidate revision and is retained as historical evidence; it does not model the debt change documented above.

The replay reads the immutable 320-sample probe log and the 4,579-row frozen event ledger:

- In the probe, **107/240 (44.58%)** rearm trials had positive CPU-clock excess at the pre-rearm sample while status was not expired. Excess was p50 **8.538 ms**, p95 **9.192 ms**, max **18.238 ms**.
- At each pre-rearm sample, the probe’s relative 10 ms rearm would put the requested expiry later by the measured CPU-clock excess plus 10 ms. That is p50 **18.538 ms**, p95 **19.192 ms**, max **28.238 ms**. Applying the candidate’s deadline invariant counterfactually skips **107/107 such later-deadline moves**.
- The frozen ledger contains **3,101/4,579** windows with neither a `PULSE` nor an `ENFORCE`, or **677.2 ledger windows per mille**. It has no timer arm deadline, expiry-status, or generation key, so none of those 3,101 rows can be joined to the 107 probe cases. The exact number of missed-enforcement windows recovered by the candidate is therefore **not identifiable** from the frozen traces.
- An explicitly assumption-only scaling is printed by `tests/replay_s1.py`: if 107/240 were representative of every frozen no-pulse window, about **1,383 windows (302.0 ledger permille)** would be eligible, leaving about **1,718 windows (375.2 ledger permille)**. This is not a measured reduction, not a replayed event outcome, and not an S1 acceptance metric.
- Official frozen S1 remains adaptive **884, 902, 904 permille** and hard **895, 881, 897 permille**. Candidate S1 permille is **unknown**. The ledger’s rate is not the product’s victim-miss S1 metric.

The existing AR-3 / no-rearm timer controls remain **19.589–21.939 ms p99/max** on the NEM/WHP VM. This accounting change does not remove that platform delivery tail; S2 remains unqualified and failing.

## Gate before any integration

1. Review the copied QNX adapter and compile it with the project’s supported QNX compiler and strict warnings.
2. Run focused target diagnostics proving absolute CPU-clock `timer_settime` semantics and `timer_getexpstatus` behavior on the intended QNX release.
3. Add arm-generation/expiry instrumentation in an approved diagnostic build, then repeat the actual governor window-roll lifecycle.
4. Run unchanged S1 adaptive, S1 hard, and S2 acceptance tests on a qualified platform. Report early enforcement and under-use alongside overshoot.
5. Do not merge or claim acceptance unless all frozen thresholds pass on the target.

## Acceptance assessment

| Criterion | Status | Evidence |
|---|---|---|
| Adaptive S1 <=10 permille | **FAIL / candidate unmeasured** | Frozen 884–904 permille; host regression only checks timer deadline preservation. |
| Hard S1 <=10 permille | **FAIL / candidate unmeasured** | Frozen 881–897 permille; regression exercises the deadline invariant in hard mode but does not measure victim misses. |
| S2 p99 <=2 ms | **FAIL** | Frozen 9.56–10.26 ms; no-rearm VM controls remain 19.589–21.939 ms. |
| Candidate host correctness | **PASS, host only** | 2,965-check strict-warning/ASan/UBSan suite; both deadline and debt-loss mutants killed. |
| Candidate QNX debt-revision build/runtime | **NOT RUN** | Earlier QNX build/measurements predate this change; current candidate requires a fresh target build and validation. |
