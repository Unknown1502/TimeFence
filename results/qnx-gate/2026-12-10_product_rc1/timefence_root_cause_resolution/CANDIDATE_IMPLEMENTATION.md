# Candidate implementation status

## Decision

**No product candidate implementation was created.** A separate diagnostic binary was built and run; its evidence supports deadline postponement by repeated relative timer rearming, but the full governor/window lifecycle and acceptance impact have not been tested. Editing production enforcement code before that regression gate would still be premature.

No file under `src/`, `include/`, `tests/`, or `scripts/` was modified for this investigation. Frozen product binaries and frozen evidence were not modified. The standalone probe and raw logs are confined to [controlled_timer_isolation_20261211](../controlled_timer_isolation_20261211/).

## What source inspection found

- The budget timer is a relative one-shot on a process CPU-time clock. `evaluate()` recalculates remaining budget and calls `arm_cpu()` after events; `p_arm_cpu()` uses `timer_settime()` with `flags=0`.
- Window-roll timer is separate: an absolute `CLOCK_MONOTONIC` timer. A late roll uses the handling time as the new accounting window start; existing host analysis found this does not solve S1/S2 and can weaken the cap.
- In the frozen event records, windows without `PULSE` also have no `ENFORCE`. No `ERROR` event or saved event-sequence gap appears in the six S1 logs.
- In the controlled 320-trial probe, 107/240 rearm trials crossed the original target CPU-clock deadline while `timer_getexpstatus()` still returned -1/`EINVAL`; these calls then rearmed the timer with a new relative deadline.
- In the 3/3 trials where `timer_getexpstatus()` returned 0 before rearm, a pulse from the old expiration arrived after rearm while the newly armed timer was still unexpired. Whether it was already queued before rearm remains unknown.
- The probe cannot read a pulse compression count or originating arm generation: the QNX 8 public `struct _pulse` has no count field, and a single timer's `sigev_value` does not change on rearm. Frozen logs also lack timer expiry and kernel enqueue timestamps.
- QNX's 8.0 `timer_settime()` documentation defines reset/rearm and rounding but does not specify whether a pending expiration notification is removed by reset. POSIX likewise leaves the effect on pending notifications unspecified. A rearm-cancels-pulse explanation is therefore not established.
- AR-3 reproduces multi-millisecond receipt overshoot without TimeFence, so a governor-only rearm patch would not solve S2.

## Next diagnostic gate, not product code

The standalone timer diagnostic is complete. The remaining narrow diagnostic is a separately approved, observability-only governor replay:

1. Add a per-member timer generation and requested-expiry CPU time to diagnostics.
2. Before each rearm, record `timer_getexpstatus()` and `timer_gettime()`/old value, plus the return/error from `timer_settime()`.
3. At pulse dispatch, record receiver monotonic timestamp, the received pulse record/static payload, generation if inferable, target CPU-clock sample, and sequence.
4. At enforcement, record API entry/return and effect timestamp; record every window id, nominal/handled start, and state transition.
5. Keep all measurements behind diagnostic logging that does not alter timer, priority, or enforcement behavior.

This proposal is not applied. The receiving pulse's arm generation cannot be inferred if the pulse payload remains only a PID; any revised diagnostic payload/API needs its own review.

## Conditional behavior change

The isolated experiment supports a narrow candidate: maintain each member's active deadline in its process CPU-clock domain and prevent repeated `evaluate()` calls or window rolls from moving an outstanding deadline later. Preserve an expired-but-unhandled notification; once its pulse is processed, evaluate actual current-window accounting and schedule the next deadline. An absolute deadline can move earlier when required but must not trigger early enforcement. This is a design candidate, not a patch. Event-loop serialization, process exit, member changes, multiple partitions, and timer ownership still require regression coverage.

Even if this removes S1's missing-pulse pattern, it cannot meet S2 if the independently measured pre-pulse delay remains at the AR-3 scale. No early-arm guard is proposed.

## Candidate implementation gate

Before any behavior patch:

1. Obtain separate owner authorization for a diagnostic-only governor replay or product candidate edit.
2. Add a regression test for repeated roll/rearm after CPU-clock threshold but before expiry status, plus the expiry-before-rearm pulse-survival case.
4. Add mutations for dropped/duplicated pulses, stale generations, arm error, missed window roll, and process exit; ensure tests kill them.
5. Compile with the repository's strict warnings and run focused host tests/mutations.
6. Only after separate target approval, run unchanged acceptance criteria with overshoot **and** undershoot reported, and preserve original evidence.

Current outcome: the proof gate is open, so implementation is correctly **not started**.
