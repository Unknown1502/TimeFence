# PRODUCTION_CODE_AUDIT.md

P4: review of the production timer, arm and enforcement path for **evidence-supported** defects only. **No production source (`src/`, `include/`) was changed**, nothing was built into the product, nothing was run on a target. No performance change is proposed on speculation.

Scope read (read-only): `src/qnx/platform_qnx.c` (224 lines), `src/core/governor.c` (686 lines), `include/timefence/budget.h`, `src/qnx/timefenced.c`. Evidence used: the frozen S1/S2 event logs (via `prepared/analysis/overshoot_decomposition.awk`, output `overshoot_decomposition_run1.txt`).

## 1. Result in one paragraph

**No defect was found in the budget timer path that explains S1/S2.** The measured overshoot accrues *before* the budget pulse is handled (99.77-99.97 % of hard-mode overshoot; the pulse-to-enforce handler takes about 7 microseconds and the post-pulse consumption is about 1 microsecond). The code arms the timer correctly for the documented API; the lateness is in the arrival of the pulse. That is not a code defect we can show, and it is **not** shown to be a platform defect either (root cause unproven; see `S1_S2_DIAGNOSTIC_DESIGN.md`). So: no code change recommended.

## 2. Findings

| # | Location | Observation | Evidence | Class | Action |
|---|---|---|---|---|---|
| F1 | `platform_qnx.c:127-174` `p_arm_cpu` | One timer per member, created on `clock_getcpuclockid(pid)`, `SIGEV_PULSE_INIT`, armed **relative** and **one-shot** (`it_interval` zero via `memset`), re-armed with `timer_settime`. This is the documented arrangement for a CPU-time timer. Every failure returns an errno and logs the first failure per call site. | source | no defect | none |
| F2 | `platform_qnx.c:132-134` | `rel_ns == 0` with no timer returns 0 ("nothing to disarm"). By design: `arm_cpu(..., 0)` is the disarm call (`governor.c:245` enforce path, `governor.c:647` shutdown). | source + governor call sites | by design | none |
| F3 | `governor.c:350-375` | `share = remaining / members`, at least one tick (`tf_budget_arm_share`); enforcement starts when `remaining` is within one tick (`tf_budget_should_enforce`). The design accepts up to one tick of undershoot by construction. | source | by design | none |
| F4 | `platform_qnx.c:91-106` `p_set_sched` | Reads with `SchedGet`, writes with `SchedSet`, returns `errno` (SchedSet sets errno, so this is correct per the documented semantics; `SchedSet_r` would return it). The two failures return the **same** type of value (a bare errno) so a failure cannot be attributed to `SchedGet` or `SchedSet` from the return alone. | source + `RESEARCH_SOURCES.md` D | **diagnostic gap, not a defect** | the C4 matrix tells the two calls apart without any product change; no change proposed |
| F5 | `platform_qnx.c:145-148` | `clock_getcpuclockid` failure is logged once and returns errno. A member that exited between enrol and arm is reported as ESRCH. Correct. | source | no defect | none |
| F6 | `governor.c` window roll | A separate CLOCK_MONOTONIC `TIMER_ABSTIME` timer rolls windows and scans leaks. Idle partitions are never rolled (`governor.c:583-584`): by design, avoids wake-ups. | source | by design | none |
| F7 | whole path | Overshoot is measured by reading the CPU clock at handler time, so it includes any lateness before the pulse is dequeued. This is an honest measurement, and it is the reason the decomposition could be done. | frozen events | no defect | none |

## 3. What was deliberately NOT proposed

| Idea | Why not |
|---|---|
| Arm the budget timer with HRT / `TIMER_TOLERANCE` | Documented EINVAL on CPU-time clocks; `ClockPeriod`'s `new` argument is unused. "Do not implement an HRT fix for CPU-time timers without proving the API supports it": it is **not** supported by the documentation, and the HRT probe (`mono-hrt`, 2b) is on a *monotonic* clock only, prepared and not run. |
| Arm earlier (safety margin, multiple of tick) | Would change the budget semantics and thresholds. It hides the lateness instead of explaining it, and is not supported by any evidence that the lateness is bounded. |
| Replace the CPU-time timer with polling | Changes the product's event-driven premise; a polling loop on a 10 ms grid would show the same grid. No evidence it helps. |
| Raise the pulse priority or daemon priority | The late part is before the pulse is delivered; priority acts after. No evidence. |
| Pin the daemon to a CPU / change `_NTO_CHF_FIXED_PRIORITY` | Related to H1/H4, not shown. Probe 3 decides first. |
| Make `p_set_sched` report which call failed | Would be useful for diagnosis (F4) but changes a product file during a validation freeze; C4 already gives the answer. A candidate for a later, separately approved change. |

## 4. Coverage gaps that matter for readiness (not code defects)

* **Non-root behaviour**: the governor runs as root in all tests; the recorded same-uid ESRCH (`results/qnx-gate/2026-12-10_c4_isolation/NOTES.txt`) contradicts the documentation and is unexplained. C4 matrix (prepared) is the instrument. Until it runs, a claim that TimeFence works for a different non-root user is **not supported**.
* **Multicore**: only 1 vCPU has passed the gate; 2 vCPU froze or stalled on VirtualBox 7.2.22 (upstream #1003, no fix). No multicore claim.
* **S9, S11, plan-conformant S2**: not run (see `S9_S11_C4_COVERAGE_AUDIT.md`).
* **Native hardware**: untested (see `NATIVE_HARDWARE_READINESS.md`).

## 5. Method limits

This is a source review and a re-analysis of frozen data, not a proof of absence. It checks the arm and enforce path against the documented API semantics. It did not review `src/cli`, `src/gov` or the config and control-command parser: they are host-testable logic outside the S1/S2 timing path and are **not covered by this audit** (no claim is made about them here). A statement "no defect found" means exactly that.

**State of the item "production code defects explaining S1/S2": no evidence-supported defect; PARTIALLY RESOLVED** (the code path is cleared as the *source of the lateness*, the lateness itself is not explained).
