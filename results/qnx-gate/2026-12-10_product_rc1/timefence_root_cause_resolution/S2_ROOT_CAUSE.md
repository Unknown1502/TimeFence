# S2 root-cause assessment

## Verdict

**S2 fails because the process continues consuming CPU for multiple milliseconds after the requested CPU-time budget, before the governor's pulse handler records the consumption. The governor's pulse-to-enforcement path is measured in microseconds, not milliseconds. The exact split among timer expiry, notification enqueue, virtual timer delivery, and receiver dispatch is not measured.**

The TimeFence-free AR-3 run independently reproduces multi-millisecond CPU-timer receipt overshoot. This rules out governor rearming as a necessary condition for the S2 delay, but does not determine whether the delay is in QNX timer service, the VirtualBox NEM/WHP path, Windows host scheduling, or their interaction.

## Frozen result and measured decomposition

Acceptance remains p99 <=2 ms. Frozen S2 hard-mode results are 10.26, 9.66, and 9.56 ms p99. In the S2 decomposition, `PULSE.a - PULSE.b` reproduces the window overshoot. Once the pulse is handled, the daemon reacts quickly:

| Run | Pre-pulse overshoot p50 / p99 | Post-pulse overshoot p50 / p99 | `PULSE`→`ENFORCE` p50 / p99 |
|---:|---:|---:|---:|
| 1 | 5.59 / 11.42 ms | 0.85 / 33.4 us | 7.7 / 18.5 us |
| 2 | 5.44 / 9.79 ms | 0.79 / 78.3 us | 7.4 / 24.9 us |
| 3 | 5.29 / 16.22 ms | 0.79 / 64.0 us | 7.3 / 13.4 us |

The pre/post percentages of the positive window overshoot attributed to pre-pulse sampling were 99.94–99.96% for S2. `PULSE` is timestamped after the governor reads the CPU clock; it is not a kernel interrupt or queue timestamp. The `PULSE`→`ENFORCE` delta is a direct event-log interval and is the strongest measured bound on user-space handling. The post-pulse window residual includes sampling and stop-effect costs; it must not be conflated with the handler-only delta.

AR-3 used a CPU timer on a spinning child process without TimeFence, with 40 samples per budget and zero missed samples:

| CPU budget | p50 | p95 | p99 / max |
|---:|---:|---:|---:|
| 2.5 ms | 7.501377 ms | 7.903604 ms | 8.062003 ms |
| 5 ms | 5.151843 ms | 5.567870 ms | 5.576460 ms |
| 10 ms | 8.318466 ms | 10.357984 ms | 10.403053 ms |
| 25 ms | 5.112638 ms | 5.687329 ms | 5.987862 ms |

With 40 samples, the recorded nearest-rank p99 is the maximum. AR-3 reads target CPU time after pulse receipt; it does not timestamp expiry, event enqueue, dispatch-ready, or post-pulse enforcement. These results establish that the receiver-side multi-millisecond delay exists without the governor; they do not prove a particular platform subcomponent.

A follow-up 320-trial controlled probe ran without `timefenced`. Its two no-rearm controls (40 trials each, 10 ms budget) measured p50 overshoot of 7.387–8.043 ms and p99/max of 19.589–21.939 ms. This confirms multi-millisecond delay in the current VM; the different harness and workload mean it is not an acceptance comparison with AR-3. See [ISOLATION_EXPERIMENT_RESULTS.md](../controlled_timer_isolation_20261211/ISOLATION_EXPERIMENT_RESULTS.md) for all conditions and the status-to-receipt measurements.

## Exact timing path

| Stage | Implementation / clock domain | Evidence status |
|---|---|---|
| 1. Budget crossing | Enrolled process CPU clock reaches configured budget. Accounting uses `clock_getcpuclockid(pid)` / `clock_gettime(cpu_clock)`. | Budget value and later CPU-time overshoot are recorded. The exact crossing instant is not logged. |
| 2. Timer expiry decision | `timer_create(process_cpu_clock, SIGEV_PULSE)` then one-shot relative `timer_settime()`. CPU time advances only while the process executes. | Requested arm is known from source; exact kernel expiry timestamp is not available in frozen logs. |
| 3. Notification generation/enqueue | QNX event system creates a pulse addressed to the daemon channel at the configured priority. | No timestamp or status is logged at this boundary. |
| 4. Virtual interrupt / kernel service | QNX kernel and virtual timer/hypervisor deliver timer event. | Not separated by current user-space records. Platform evidence is correlational only. |
| 5. Daemon becomes runnable and is scheduled | Single SCHED_RR daemon thread, default priority 40; hog is priority 30. Channel uses `_NTO_CHF_FIXED_PRIORITY`. | Priority configuration is source-verified; ready-time and dispatch-start timestamps are absent. |
| 6. Pulse handling and accounting read | `on_budget()` calls `tf_gov_on_budget()`, which samples CPU clocks, emits `PULSE`, evaluates, and enforces. | The pulse event and following enforcement event are logged. |
| 7. Enforcement effect | Hard mode issues `SIGSTOP`; adaptive mode demotes member threads to priority 1. | Handler interval is microseconds in frozen runs. Hard mode's post-pulse additional CPU use is tens of microseconds at p99. |

The existing timer selection is appropriate to account process execution rather than wall time: QNX defines the process CPU clock as the sum of its threads' CPU time. The daemon's window timer is a separate absolute `CLOCK_MONOTONIC` timer; changing that timer to absolute scheduling does not alter the CPU-timer delivery delay. `TIMER_TOLERANCE` is rejected for CPU-time timers by QNX; high-resolution tolerance is not an available correction for this timer type.

## Measured latency budget

Let `tB` be CPU-budget crossing, `tX` kernel expiry, `tQ` pulse enqueue, `tR` daemon dispatch start, `tP` governor's CPU-clock sample/PULSE record, and `tE` enforcement effect:

```text
S2 overshoot ≈ target_CPU_time(tP) - budget
             = CPU-clock contribution from [tB, tP]
             + small difference from sample/stop effect through tE

Observed: tP-to-ENFORCE handler p99 13.4–24.9 us (three S2 runs).
Observed: positive overshoot already present at tP; pre-pulse component 99.94–99.96%.
Unknown:  tB→tX, tX→tQ, tQ→tR, and exact tR→tP separately.
```

For S2, the reactive path needs `q99(pre-pulse delay + enforcement effect) <= 2 ms`. The observed p50 alone is about 5.3–5.6 ms, so the criterion fails regardless of a fine p99 estimator. Do not label all pre-pulse time as “hypervisor latency”: the logs only bound the combined interval through the governor's CPU-time sample.

## QNX API semantics relevant to attribution

The QNX 8 API reference states:

- `clock_getcpuclockid(pid)` returns the process CPU-time clock; it is the sum of process thread running time.
- `timer_create()` supports process CPU-time clocks. Timer accuracy depends on the clock period; CPU-time may exceed the requested execution time by less than the clock period. Only one timer in the system can use a particular process/thread CPU-clock ID.
- `timer_settime(..., flags=0, ...)` arms/rearms a relative one-shot from the source clock at the call, rounds values up to resolution multiples, and disarms on a zero value. Pending notification behavior when resetting is not specified on the QNX API page; POSIX leaves the effect on pending notifications unspecified.
- QNX recommends `SIGEV_PULSE`; pulses are queued on a channel when the receiver cannot accept them immediately. QNX documents internal compression for identical `MsgSendPulse*()` notifications, but its public `struct _pulse` has no count field; the probe records received pulse records, not an internal compression count. QNX's `timer_getoverrun()` page says pulse notifications are queued and timer overruns are for signals.
- QNX `timer_getexpstatus()` returns 0 when a timer has expired and -1/`EINVAL` when it has not; it does not timestamp the kernel expiry or indicate queue state.
- At most 50 timer events are generated per clock tick. The event logs have no timer-pressure counters, so that limit is neither implicated nor excluded.
- QNX single-core scheduling selects the highest-priority ready thread. This supports the expectation that a ready prio-40 daemon outranks the prio-30 hog, but does not timestamp when the daemon became ready.

References: [QNX `timer_create()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_create.html), [QNX `timer_settime()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_settime.html), [QNX `clock_getcpuclockid()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clock_getcpuclockid.html), [QNX `MsgReceive()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/m/msgreceive.html), [QNX `MsgSendPulse()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/m/msgsendpulse.html), [QNX timer queues](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.sys_arch/topic/kernel_Timers.html), [QNX scheduling priority](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.sys_arch/topic/kernel_Scheduling_priority.html).

## Root-cause conclusion

**Resolved component:** the daemon's post-pulse enforcement is not the source of the ~10 ms S2 failure; its measured reaction is microseconds.

**Unresolved component:** pre-pulse elapsed CPU time. AR-3 and the new 320-trial probe confirm the delay without TimeFence. The platform inspection found QNX `ClockPeriod` = 1 ms and a VirtualBox NEM/WHP backend with a roughly 10.74 ms GIP update interval; the latter is suggestive but not a direct measurement of QNX timer event latency. No matched native-HM/alternate-backend run exists. Do not claim either the VM or QNX kernel as the proven root cause.

The controlled probe brackets target CPU-clock time, `timer_getexpstatus()` observations, control events, and pulse receipt, but not kernel expiry, enqueue, interrupt delivery, or receiver-ready time. A matched probe on an approved alternate backend or native QNX is still required to attribute the platform layer.
