# Timer latency budget and stage observability

## Scope

This budget separates what the S2 and AR-3 records actually measure from the internal stages they do not. It does not attribute pre-pulse delay to a specific QNX, VirtualBox, or Windows component.

## Definitions

```text
tB  target process CPU clock crosses the requested budget
tX  QNX timer expires on the process CPU clock
tQ  timer notification is created/enqueued to the daemon channel
tR  daemon thread becomes ready / is dispatched
tP  governor reads the target CPU clock and emits the PULSE event
tE  enforcement takes effect (SIGSTOP or adaptive priority demotion)
```

The S2 metric is consumed CPU at window close minus the budget, clamped to zero. In hard mode, the hog is stopped at pulse handling, so the positive overshoot is almost entirely present by `tP`.

## Measured budget

| Interval / component | Frozen S2 evidence | Status |
|---|---|---|
| `tB` to `tP` (combined pre-pulse interval, represented in target CPU time) | p50 5.29–5.59 ms; event-decomposition p99 9.79–16.22 ms across three runs. The separate frozen S2 acceptance statistic is 9.56–10.26 ms p99. | **Measured as a combined effect**, not as wall duration or internal sub-stages. Percentiles use separate recorded analyses; do not substitute one for the other. |
| `tB` to `tX` (CPU-clock threshold to kernel timer expiry) | No expiry timestamp. QNX documents clock-period-limited CPU timer accuracy; guest period is 1 ms. | **Not separately measured.** |
| `tX` to `tQ` (expiry to pulse queue) | No kernel event trace or queue timestamp. | **Not separately measured.** |
| `tQ` to `tR` (queued pulse to daemon scheduling) | Pulse and daemon dispatch timestamps are absent. Default daemon priority 40 > workload hog 30; channel is fixed priority. | Priority ordering is source-known; latency is **not measured**. |
| `tR` to PULSE/accounting record | PULSE is emitted after `observe_all()` reads member CPU clocks; exact receive-entry timestamp is absent. | **Not separated** from the prior stages. |
| PULSE record to ENFORCE record | S2 hard p50 7.3–7.7 us; p99 13.4–24.9 us. | **Measured from event timestamps.** |
| PULSE sample to stop effect | post-pulse overshoot p99 33.4–78.3 us in S2 hard. | **Measured residual**, includes more than just handler execution. |
| AR-3 target CPU-clock overshoot through pulse receipt/readback | p99/max 5.576–10.403 ms depending on budget. | **Measured without TimeFence**; does not measure enforcement. |

S2's measured pre-pulse component is already much larger than the full 2 ms criterion. A proposed fix that only saves the measured 7–25 us handler interval cannot pass S2.

## Timing-path diagram

```text
target CPU budget crosses (tB)
   │ process CPU clock; no timestamp in frozen logs
   ▼
timer expiry decision (tX)
   │ process CPU-time clock, relative one-shot timer
   │ no kernel expiry timestamp in frozen logs
   ▼
SIGEV_PULSE notification / channel enqueue (tQ)
   │ QNX pulse queue; identical MsgSendPulse* notifications may be internally compressed
   │ no enqueue timestamp or public pulse-count field
   ▼
governor READY / scheduled (tR)
   │ daemon SCHED_RR 40, hog 30; fixed-priority channel
   │ no READY/dispatch timestamp recorded
   ▼
CPU sample + PULSE event (tP)
   │ recorded as PULSE a=consumed, b=budget
   ▼
evaluate() -> SIGSTOP / demotion (tE)
     PULSE-to-ENFORCE p99: 13.4–24.9 us (S2 hard)
```

The step `tB→tP` is not identical to “hypervisor latency.” The target CPU clock advances while the target process runs; a wall-time delay after it becomes runnable may stop that clock, while delayed guest timer service allows it to continue running. AR-3's target CPU clock is therefore the right measure of overrun but not a direct decomposition of wall-clock stages.

## Source/API constraints

1. `src/qnx/platform_qnx.c` obtains `clock_getcpuclockid(pid)`, creates a `SIGEV_PULSE` timer, and arms it relatively with `timer_settime(..., flags=0, ...)`.
2. QNX defines a process CPU clock as the sum of the process's thread CPU time. It does not advance merely because wall time passes.
3. QNX timer creation docs say CPU-time timer accuracy depends on the clock period; the target process may exceed the requested execution time by less than a clock period under normal documented semantics. The live guest and AR-3 both report 1 ms period/resolution, while receipt/readback overshoot was multi-millisecond.
4. QNX documents rearming, upward rounding to resolution multiples, and zero-value disarming. It does not specify the effect of resetting a timer on already-pending notification state in the 8.0 `timer_settime()` page; POSIX leaves that effect unspecified.
5. `TIMER_TOLERANCE` is explicitly invalid for a CPU-time timer on QNX. Changing the governor timer to an HRT tolerance is not an available fix.
6. QNX queues pulses and documents internal compression for identical `MsgSendPulse*()` notifications. The public `struct _pulse` has no count field; timer signal-overrun APIs do not report pulse losses.
7. QNX timer events are capped at 50 per clock tick. No frozen evidence measures whether that cap was approached.
8. QNX `timer_getexpstatus()` returns 0 when a timer has expired and -1/`EINVAL` when it has not. It does not timestamp expiry or indicate whether a pulse is already queued.

Official references: [timer_create](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_create.html), [timer_settime](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_settime.html), [clock_getcpuclockid](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clock_getcpuclockid.html), [clock_getres](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clock_getres.html), [timer_getexpstatus](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_getexpstatus.html), [MsgReceive](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/m/msgreceive.html), [MsgSendPulse](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/m/msgsendpulse.html).

## Controlled experiment and remaining gaps

The standalone experiment is complete; see [ISOLATION_EXPERIMENT_RESULTS.md](../controlled_timer_isolation_20261211/ISOLATION_EXPERIMENT_RESULTS.md). It ran 320 TimeFence-free samples with control offsets of 5, 10, and 15 ms, plus no-rearm controls. It records monotonic and target CPU clocks at timer arm, control receipt, expiry-status query, rearm, and CPU-pulse receipt. In 107 trials, the target CPU clock was past the initial deadline while expiry status still returned -1/`EINVAL`; in the three trials with status 0 before rearm, the old pulse arrived after rearm while the newly armed timer was still unexpired.

The probe does not timestamp `tX`, `tQ`, or daemon-ready time, and the QNX public pulse structure exposes neither a pulse count nor an originating arm generation. The nominal monotonic control pulse can also be late. Therefore it establishes a timer-status/rearm mechanism and receiver-side overshoot, not exact kernel or hypervisor stage latency.

Next, an approved diagnostic-only governor replay must record expiry status and arm generation at each real window roll, followed by a matched timer probe on an approved native-HM or alternate backend. A separately approved kernel-trace run is needed only if splitting guest interrupt service from user dispatch remains necessary; tracing is perturbative. No unmeasured sub-stage is estimated from the host model.
