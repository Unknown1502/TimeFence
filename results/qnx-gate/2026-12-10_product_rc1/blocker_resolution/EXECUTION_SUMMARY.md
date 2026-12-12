# EXECUTION_SUMMARY.md

Mission: TimeFence post-validation blocker resolution (offline phase), 2026-12-10. Status string, unchanged: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Deadline 2026-12-15 14:00 ET.

## 1. What was and was not done

| Action | Done? |
|---|---|
| Frozen evidence modified, deleted or overwritten | **No.** 383/383 and 109/109 hashes verified at start (`integrity_check_run1.txt`) and end (`integrity_check_run2.txt`) |
| Production source (`src/`, `include/`) changed | **No** (0 mismatches against the final source manifest) |
| `timefenced` or the governor started; any hog, periodic or product workload run | **No** |
| Anything executed on a QNX guest (including `timefence-qnx`) | **No** |
| Any VM started, stopped, reset or reconfigured | **No** |
| S9, S11, plan-conformant S2, C4, probes 1-3 executed | **No** (all prepared; see below) |
| Windows Hyper-V / VBS / WSL / BCD, QNX licence, account or QSC data changed | **No** |
| 8.0.6 installed, a marker fabricated | **No** |
| Commit, push, publish, upload; external /audit transmission | **No** |
| Primary-source research A-G | Yes: `RESEARCH_SOURCES.md` (URL, documented behaviour, relevance, confidence per conclusion) |
| Host tests, mutation checks, qcc builds | Yes (host tests in WSL with ASan/UBSan; qcc builds on the Windows SDP) |

New files exist only under `results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/` (and the staging build at `C:\tf-qnx\build\blocker_prepared`, new directory). A failed build attempt (`build_trial_1`) is kept.

## 2. Findings

1. **Where the lateness is introduced.** In the frozen events, 99.77-99.97 % of hard-mode overshoot accrues **before** the budget pulse is handled. The pulse-to-enforce handler takes about 7 microseconds and post-pulse consumption is about 1 microsecond. Pre-pulse lateness is roughly uniform over 0-10 ms (S2 p50 5.3-5.6, p95 9.3-9.5 ms), the shape of the ~10 ms timer grid the community diagnostic found. That is an observation about shape. It does **not** prove whether the cause is the hypervisor, the guest kernel or the host. (`S1_S2_DIAGNOSTIC_DESIGN.md`, `overshoot_decomposition_run1.txt`)
2. **No HRT fix exists for the budget timer.** Documented: `TIMER_TOLERANCE` on a CPU-time clock is EINVAL, and `ClockPeriod`'s `new` argument is unused. Nothing was implemented. (`RESEARCH_SOURCES.md` B)
3. **No defect found in the arm / enforce path**, and no speculative performance change is proposed. (`PRODUCTION_CODE_AUDIT.md`)
4. **VirtualBox #1003**: an open upstream issue, no fix through 7.2.22. The reporters' mechanism fits 4 of 5 observations, and the project's own earlier note ("hog pinned to either CPU did not help") is in tension with it; probe 3, row D1, is the decisive discriminator. (`VIRTUALBOX_NEM_ANALYSIS.md`)
5. **C4 same-uid ESRCH is unexplained** and contradicts the documentation; the production code cannot tell a `SchedGet` failure from a `SchedSet` failure. The standalone matrix is prepared. (`S9_S11_C4_COVERAGE_AUDIT.md`)
6. **The missing 8.0.6 aggregate marker is a registration state**, not missing content: 233/233 applicable pins are present with verified hashes. Only a separate baseline install, by the user, is supported. (`QNX_806_BASELINE_PLAN.md`)
7. **Native hardware**: no suitable target on hand; the laptop is not validated for the BSP and is not to be repurposed. (`NATIVE_HARDWARE_READINESS.md`)

## 3. What was prepared (built and host-tested, never run on a target)

| Item | Host checks | Mutants (killed + documented equivalent) | Build |
|---|---|---|---|
| `timer_probe2` probes 1, 2a, 2b, 3 | 90 | 63 (60 + 3) | qcc -Werror, same hash x3 |
| `c4_matrix` K01-K15 | 60 | 29 (29 + 0) | same |
| `s11_apply` + parameter module | 85 | 62 (58 + 4) | same |
| `s2_plan_eval.awk` | 34 per awk (mawk, gawk) | n/a | n/a |
| S9 evaluator (existing) re-run | 23 | 14 (14 + 0) | n/a |
| Guest wrapper, host driver, deploy script | dry-run only | n/a | n/a |

Log: `host_validation/host_validation_run1.log` (overall rc=0; the counts above are the `SUMMARY` lines of that log, all with `survived=0`). "Equivalent" mutants are ones that cannot change behaviour; each is documented with its reason in the log and was not counted as killed.

## 4. Documentation readiness (P5), a claim-hygiene check only

I searched `README.md` and `docs/*.md` for claims the mission forbids: APS replacement, hard reservation, guaranteed shares, isolation, multicore, native-hardware performance, comparisons. **None is claimed.** `README.md`, `DESIGN.md`, `LIMITS.md`, `LIMITATIONS.md`, `APS_MIGRATION.md`, `RESULTS.md`, `GATE_RESULT.md`, `TRACEABILITY.md` and `STARTUP_REPORT.md` each state the platform scope (VirtualBox 7.2.22 NEM/WHP, QNX 8.0.0, 1 vCPU), the not-release-ready status, and the S1/S2 failures; multicore is stated as BLOCKED; `APS_MIGRATION.md` states that TimeFence is not an APS replacement.

Not done: a scoring of the documents against the judging criteria. I did not re-derive the criteria in this session, so no score or "meets the criteria" statement is made. Also **not done**: the repository docs were not edited. They do not yet mention this mission's results (probe set, decomposition percentages, C4 matrix, S11 tooling); adding a short pointer to this directory from `docs/DEVELOPMENT_LOG.md` and `docs/RESULTS.md` is a reasonable next edit and awaits your word.

## 5. Open decisions that only the user can make

1. Which of AR-1 .. AR-5 to approve, and in what order (recommended order: AR-1, AR-3, then AR-2; AR-4 last because it can freeze a VM).
2. Whether the S9 (A)+(B) reading is the one you want, and whether to approve `docs/STARTUP_REPORT.md` (required before any governor start).
3. S11 criteria and parameters; the S2 sampler, mode and window.
4. Whether to install the 8.0.6 baseline (your own QSC account).
5. Whether to sign in to GitHub so the #1003 comment can be posted.
6. How to describe the S1/S2 outcome in the final submission if no run changes it: the honest wording is already in `docs/RESULTS.md` (fail x3, cause unproven, 1 vCPU only).

## 6. Single highest-value next experiment

**AR-1 then AR-3 (1-vCPU timer probes on the existing guest), starting with `p2a_mono_idle` and `p2a_mono_spin`.** It needs no governor, no VM start, no reboot, and changes nothing persistent. If a plain monotonic timer shows the same 0-10 ms lateness as the CPU-time timer under load, that separates "any timer on this guest" from "CPU-time timers" and removes the governor from suspicion with an independent tool. If it does not, the finding is about CPU-time timers specifically and changes where to look. Either result is informative; neither can prove the root cause alone.
