# Results: TimeFence RC1 on QNX 8.0 (measured)

Everything below was measured on one platform: **QNX 8.0.0 (2026/10/30-09:10:05EDT) guest, 1 vCPU, VirtualBox 7.2.22 on Windows 11, NEM / Windows Hypervisor Platform backend.**
It says nothing about native hardware, multi-core, or other QNX builds. Evidence: `results/qnx-gate/2026-12-10_product_rc1/three_run_evidence_20261209_234906/`
(`RUN_SUMMARY.md`, `COMBINED_RESULTS.md`, `PREFLIGHT.md`, per-run raw logs, `SHA256SUMS.txt`). Positioning stays: *Bounded, event-driven CPU-overrun control for enrolled workloads.*
Result words: PASS / FAIL / INCOMPLETE / NOT RUN / INFO (informational, no pre-registered threshold). Thresholds were fixed before the runs and not changed.

**Status: NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**
Governor lifecycle, resource-manager and selected control paths passed three runs. The pre-registered CPU-budget efficacy criteria S1 and S2 failed in all three runs.
Totals over the three runs: 39 PASS, 24 INFO, 9 FAIL, 0 INCOMPLETE. S9 was not implemented in the harness during the runs and was not run (it has since been added and compiled, and has never been executed: NOT RUN).
Analysis after the runs (nothing was run on the guest): [root-cause analysis](../results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md). Requirement-to-evidence map: [TRACEABILITY.md](TRACEABILITY.md).

**Blocker-resolution mission (2026-12-10, offline phase).** Blocker states: [MASTER_BLOCKER_REGISTER.md](../results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/MASTER_BLOCKER_REGISTER.md); what was and was not done: [EXECUTION_SUMMARY.md](../results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/EXECUTION_SUMMARY.md). This is a pointer only; it changes no result above.

* Offline investigation: **completed** (primary-source research, re-analysis of the frozen events, production-path review).
* Host-side validation: **completed** (host tests and mutation checks of the prepared tools, qcc compile-only builds, frozen-evidence hashes re-verified).
* Target experiments (timer probes, C4 matrix, S9, S11, plan-conformant S2): **prepared, NOT executed.** Nothing was run on any guest and `timefenced` was not started.
* S1 and S2 **still fail** (the frozen three-run results are unchanged).
* The root cause **is still unproven**.
* Native-hardware validation **is still unavailable**, and no multicore claim is supported.
* Every target execution needs a **separate, explicit user approval** (packets: `APPROVAL_REQUESTS.md` in the same directory).

## Verdict by category (kept separate on purpose)

| Category | State |
|---|---|
| Harness execution | 3 of 3 runs complete, 0 INCOMPLETE, no stop condition, every daemon shutdown `restore failures=0`, 0 platform errors, guest left clean |
| Governor operation (this platform) | control path, accounting, event-driven pulses, enforcement, restore, MODIFY, late-thread demotion, leak detection all PASS x3 |
| Frozen acceptance | **S1 adaptive, S1 hard and S2 each FAIL x3** (pre-registered, not tuned). Everything else registered PASS x3. S9 NOT RUN |
| Release readiness | **NOT READY** (S1/S2 fail; S9 NOT RUN; 1 vCPU only; no native or multi-core evidence) |

## Pre-registered criteria (S1/S2), three runs

| criterion | run 1 | run 2 | run 3 | limit | verdict |
|---|---|---|---|---|---|
| S1 control, no TimeFence: victim miss (permille) | 905 | 908 | 905 | >= 500 (test is meaningful) | PASS x3 |
| S1 adaptive 25 % / 10 ms: victim miss | 884 | 902 | 904 | <= 10 | **FAIL x3** |
| S1 hard 25 % / 10 ms: victim miss | 895 | 881 | 897 | <= 10 | **FAIL x3** |
| S2 hard 100 ms: p99 overshoot | 10.26 ms | 9.66 ms | 9.56 ms | <= 2 ms (ncpu x (tick + 1 ms)) | **FAIL x3** |

At a 10 ms window the governor made no measurable difference to the victim (hog utilisation about 73 % against a 25 % budget). S2 p50 overshoot 5.3-5.6 ms. The same verdicts
appeared in an earlier debugging pass (S1 906/902, S2 p99 15.99 ms). Likely cause, not proven: this guest delivers CPU-time timer expiries 5-19 ms late
(`2026-12-10_product_rc1/ENV_TIMER_GRANULARITY_NOTES.txt`, spike B6), comparable to the window itself.

Post-validation analysis (offline, 2026-12-10): the event timestamps sit on a periodic grid of about 10.4 ms while the CPU is busy, which predicts the window-timer lateness for six window sizes
and the S2 overshoot distribution, and a deterministic model running the real governor code fails S1/S2 with that grid and passes them with exact timers. That shows the timer behaviour is
**sufficient** to explain the failures. It is not a proof of cause; whether it arises in the virtualization layer or in the guest kernel configuration cannot be separated offline; native hardware is unknown.
No governor logic defect was found, and no production source was changed. Nothing in this paragraph is a native-hardware or multicore statement.

Idle-versus-busy timer diagnostic (target, 2026-12-10, TimeFence-free, no daemon; `results/qnx-gate/2026-12-10_product_rc1/community_timer_diagnostic_20261210_144137/`): **observed** on this guest (1 vCPU, VirtualBox 7.2.22 NEM/WHP), 3 interleaved repetitions per condition.
Idle guest: monotonic timers and `nanosleep` late by mostly 0 to 2 ms (5 of 1920 samples 5 ms or more, max 30 ms, unexplained). Busy guest (one extra priority-5 CPU-bound thread): up to about 20 ms late, interval dependent, and the receipt times of every series repeat with a period of 10.34 to 10.48 ms in all three repetitions.
So the coarse delivery is **load dependent** here. It is not a root cause: it does not separate hypervisor from guest behaviour (a candidate mechanism in VirtualBox issue #1003 is third-party and unverified for this guest), native hardware is untested, and S1/S2 results above are unchanged.

## Other registered checks (all three runs identical in status)

| check | result | measured (range over 3 runs) |
|---|---|---|
| I1-I5 resmgr: modes, fixed daemon priority, bad commands refused, non-root cannot control, clean stop | PASS x3 | ctl 0600 / partitions, events 0444; 40r before and after; 5 of 5 refused |
| S3 adaptive uses an idle CPU (documented behaviour) | PASS x3 | 96.4-96.9 % |
| S3 hard mode caps a 20 % hog | PASS x3 | 24.4-25.1 % (limit 30.0-37.3 % incl. measured overshoot) |
| S4 MODIFY 20 to 40 % applies at the next window without restart; no restore failures | PASS x3 | 49 windows at 20 %, 46-47 at 40 % |
| S5 thread re-raising its own priority is detected and re-demoted | PASS x3 | 182-187 LEAK events (DETECTED, not prevented) |
| S7 threads created after enrolment are demoted | PASS x3 | 10 threads in one enforcement |
| S8 SIGTERM restores exact original priorities | PASS x3 | `1r 1r` to `40r 30r`, restore failures 0 |
| S8 SIGKILL of the daemon | INFO x3 | threads stay at priority 1 (cannot restore) |
| S6 children of an enrolled process | INFO x3 | not enrolled (0 members): not fork-proof |
| S1 at 100 ms (not pre-registered) | INFO x3 | adaptive miss 404-409, hard 271-273 permille; hard hog 29.5-30.2 % |
| S10 governor CPU by window | INFO x3 | 0.20-0.80 % of one CPU for 200 ms down to 20 ms windows |
| S9 IPC priority inheritance | **NOT RUN** | not implemented in the harness during the three runs. Since added (`workloads/tf_ipc.c`, scenario `s9`, evaluator `tests/target/s9_eval.awk`), compiled, host-tested; **never executed on QNX**. Running it starts the governor and needs separate explicit approval |

## Harness deviations from the written test plan (the verdicts above describe the scenarios as executed)

S1 and S2 ran for 10 s, not 60 s. The executed S2 is hard mode at 25 % / 100 ms and measures overshoot only; the plan's S2 (25 % / 10 ms, per-window accounting agreement within one tick) was **not run**.
S3 ran at 20 % / 100 ms (plan: 10 ms). S6 recorded that children are not enrolled (INFO); the plan's criterion (children accounted to the parent's partition) is not met by the product.
S7 did not measure time-to-demote. S10 swept 20/50/100/200 ms (plan: 2/5/10/20/50/100). S11 is not implemented (criteria never frozen). Details: `s1_s2_root_cause_analysis.md` section 8 and [TRACEABILITY.md](TRACEABILITY.md).
None of these deviations changes a pre-registered threshold.

## Test and analysis evidence (host and target)

| item | result |
|---|---|
| Host unit tests (ASan + UBSan, `-Werror`) | 7 suites pass; governor 979 checks; property suite 58.9 M checks |
| Target unit tests on QNX (no sanitizers) | 7 suites (budget, acct, config, parser_audit, spike_criteria, governor, properties) rc 0 in each of the 3 runs per `target-unit-tests.log`. The frozen `RUN_SUMMARY.md` says "5 binaries"; that count is a discrepancy in a frozen summary (not edited), the raw log is authoritative |
| Static check (`scripts/static_check_core.sh`) | PASS: strict gcc warnings at -O0/-O2/-O3 and `-fanalyzer`, 0 diagnostics; 18 advisories recorded, reviewed, not gating |
| Governor mutation check (`tests/host/mutation_check_governor.sh`) | 44 mutants: 42 killed, 2 documented equivalent (reasons in the script; argued, not formally proven), 0 survived. The first run had 14 survivors; 7 test gaps were closed with new tests (logs of the failing runs kept in `results/host/`). Re-run 2026-12-10: same result |
| Deterministic simulation (`tests/host/sim_enforcement.c`, runs in `make test`) | self-test PASS. Host model, **not** QNX evidence; used only to separate governor logic from timer behaviour |
| S9 evaluator (`tests/scripts/test_s9_eval.sh`, `tests/host/mutation_check_s9_eval.sh`) | 23 checks pass; 14/14 mutants killed. Host logic only; S9 itself NOT RUN |
| Build | qcc `-Werror`, 0 warnings, ELF64 x86-64; product binaries reproducible (byte-identical across two builds) |

## Where the numbers are not the product

* Single platform, single vCPU, emulated timers: S1/S2 outcomes are properties of this guest as much as of the governor.
* The 2-vCPU guest does not deliver timer wake-ups reliably (BLOCKED); no multi-core statement of any kind.
* `patchset806` aggregate is not registered in QSC (233/233 applicable pins verified; registration needs the user's own credentialed CLT `-installPackage`).
