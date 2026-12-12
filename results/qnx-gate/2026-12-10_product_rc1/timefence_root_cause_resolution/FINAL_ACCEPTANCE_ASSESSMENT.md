# Final S1/S2 acceptance assessment

## Status: NOT RESOLVED / NOT ACCEPTED

No frozen threshold was modified. No product source, binary, or frozen event log was changed. No SSH, SCP, guest command, VM change, QNX install, build, acceptance run, commit, or push was performed in this investigation. The only generated data file is a per-window CSV derived read-only from the frozen S1 logs.

## Frozen criteria and evidence

| Criterion | Requirement | Best available evidence | State |
|---|---:|---|---|
| Adaptive S1 | <=10 permille | Frozen runs: 884, 902, 904 permille | **FAIL** |
| Hard S1 | <=10 permille | Frozen runs: 895, 881, 897 permille | **FAIL** |
| S2 p99 overshoot | <=2 ms | Frozen runs: 10.26, 9.66, 9.56 ms | **FAIL** |

## What has been resolved

- **S2 handling component:** the governor's measured pulse-to-enforcement work is microseconds (S2 hard p99 13.4–24.9 us), while 99.94–99.96% of the positive S2 overshoot is already present before the pulse is handled. The user-space enforcement handler is not the cause of the approximately 10 ms result.
- **Independent reproduction:** AR-3 recorded multi-millisecond CPU-timer overshoot without TimeFence (160 samples, zero missed). Governor rearming is therefore not required to reproduce S2-scale lateness.
- **S1 event signature:** in the 4,579-window derived ledger, 3,101 windows (67.7%) have neither a `PULSE` nor `ENFORCE`; all windows with a logged pulse also have enforcement. The failure is predominantly missing enforcement events, not slow logged enforcement.
- **S1 rearm mechanism:** the controlled standalone probe found 107/240 rearm trials where the target CPU clock was past the old timer deadline but `timer_getexpstatus()` still said “not expired” immediately before rearm. In the 3/3 already-expired cases, a pulse from the old expiration arrived after rearm while the new timer remained unexpired; whether it was already queued before rearm is unknown. This supports postponement of unexpired timers at window roll; the full governor lifecycle is not yet replayed.
- **Current VM timer evidence:** a new TimeFence-free 10 ms control measured p99/max CPU-time overshoot of 19.589 ms idle and 21.939 ms under an extra spinner. The current VM is NEM/WHP; no matched HM/alternate backend result exists.

## What remains unresolved

- S2 pre-pulse delay is not split into CPU timer expiry, kernel notification enqueue, interrupt delivery, daemon-ready time, and dispatch. The QNX 1 ms clock period is known; it does not explain the measured multi-millisecond receipt delay by itself.
- The current VirtualBox NEM/WHP configuration is a credible suspect, but not a proven causal layer.
- S1's earliest missing *observable* event is the governor's `PULSE` record. The cause—timer not expired, rearm interaction, notification/queue behavior, scheduling, or logging—is not isolated. QNX API documentation does not settle reset behavior for pending notifications.
- No source defect has been proven; no implementation change is warranted yet.
- No native QNX or approved alternative-hypervisor acceptance evidence exists.

## Candidate disposition

No candidate currently meets all criteria with target evidence:

- Relative CPU timer baseline: proven failing on current VM.
- Absolute scheduling: no demonstrated improvement.
- Phase-locked hard mode: only a conditional host-model result; adaptive S1 fails the required joint criterion in the model, and the missing-pulse S1 signature is not reproduced by that model.
- Alternative notification mechanisms: cannot be assumed to remove pre-notification timer delay.
- Native/alternative platform: necessary isolation path, not a measured fix.

No early enforcement or guard band is accepted as an S2 pass mechanism.

## Reproducible, separately gated next work

1. **Host-only:** preserve the frozen inputs; use the existing S1 ledger and model artifacts to design an event-generation test. No production change.
2. The standalone probe is complete. Its public `struct _pulse` output has no count field; the final dataset and checksums are in [ISOLATION_EXPERIMENT_RESULTS.md](../controlled_timer_isolation_20261211/ISOLATION_EXPERIMENT_RESULTS.md).
3. **Request separate authorization for a diagnostic-only governor replay** that records real window-roll timer status, current deadline, rearm result, pulse receipt, and enforcement per member. It must not be treated as acceptance or change thresholds.
4. **Request separate host approval** for a matched native-HM/alternate-backend probe; no host or VM settings were changed.
5. **Request a separate approval for kernel tracing** only if expiry, interrupt service, and user dispatch still need separation; disclose tracing perturbation.
6. Only after a source defect is demonstrated, implement a narrowly scoped candidate, add regression/mutation tests, compile strictly, compare to baseline, and later request unchanged-threshold target acceptance approval.

## Final conclusion

**Solved:** the measured post-pulse governor handler is too small to explain S2; the S1 frozen logs prove that most windows lack a logged pulse and enforcement event.

**Still failing:** adaptive S1, hard S1, and S2 all fail their unchanged acceptance thresholds.

**Not proven:** whether NEM/WHP rather than QNX guest service/scheduling is the S2 cause; whether the measured rearm postponement fully explains the frozen S1 missing-pulse rate; product-fix performance; native/alternative-platform performance. No simulation or diagnostic probe is presented as acceptance.

Supporting reports: [S1_ROOT_CAUSE.md](./S1_ROOT_CAUSE.md), [S2_ROOT_CAUSE.md](./S2_ROOT_CAUSE.md), [PER_WINDOW_EVENT_LEDGER.md](./PER_WINDOW_EVENT_LEDGER.md), [TIMER_LATENCY_BUDGET.md](./TIMER_LATENCY_BUDGET.md), [FIX_CANDIDATES.md](./FIX_CANDIDATES.md), [CANDIDATE_IMPLEMENTATION.md](./CANDIDATE_IMPLEMENTATION.md), [REGRESSION_RESULTS.md](./REGRESSION_RESULTS.md).
