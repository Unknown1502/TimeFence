# S1 root-cause assessment

## Verdict

**S1 is failing because the frozen runs enforce in only about 30–34% of measured windows. The first missing event visible to the event logger is the budget `PULSE`; `ENFORCE` is absent in exactly the same windows. A new controlled QNX probe directly demonstrates that rearming an unexpired relative CPU timer can move its deadline later, including after target CPU time has crossed the prior deadline. This is a strong explanation for pulse starvation at window roll, but has not yet been replayed through the full governor/window lifecycle.**

In all three controlled trials where `timer_getexpstatus()` reported expiry before rearm, a pulse from that old expiration arrived after rearm while the new timer was still unexpired. This does not show whether the pulse was already enqueued at the instant of rearm. In 107/240 rearm trials, the target CPU clock was already past the old deadline while `timer_getexpstatus()` still returned “not expired”; rearming then replaced that timer with a new relative deadline. The production roll path performs this rearm. The frozen logs still lack arm/expiry status, so the exact contribution to the 66–70% missing-pulse windows remains to be confirmed in a governor-instrumented run.

## Frozen result

Acceptance remains unchanged: adaptive and hard S1 must each be <=10 permille. The frozen results are:

| Mode | Run 1 | Run 2 | Run 3 | Limit |
|---|---:|---:|---:|---:|
| Adaptive | 884 | 902 | 904 | <=10 |
| Hard | 895 | 881 | 897 | <=10 |

These are not marginal failures. They are consistent with the separate event-log analysis: 65.8–69.9% of S1 windows have neither a logged pulse nor an enforcement event.

## What the per-window ledger establishes

The derived [PER_WINDOW_EVENT_LEDGER.csv](./PER_WINDOW_EVENT_LEDGER.csv) contains 4,579 windows, each formed from the events between consecutive `WINDOW` records in the six frozen event logs. It retains the raw sequence numbers, monotonic timestamps, consumed CPU, budget, event types, and classification. The first partial window before the first `WINDOW` is excluded, matching the original event-log analysis.

| Run | Mode | Windows | `PULSE` + `ENFORCE` | Neither | Error events |
|---:|---|---:|---:|---:|---:|
| 1 | Adaptive | 756 | 252 (33.3%) | 504 (66.7%) | 0 |
| 1 | Hard | 764 | 254 (33.2%) | 510 (66.8%) | 0 |
| 2 | Adaptive | 761 | 234 (30.7%) | 527 (69.3%) | 0 |
| 2 | Hard | 767 | 231 (30.1%) | 536 (69.9%) | 0 |
| 3 | Adaptive | 761 | 244 (32.1%) | 517 (67.9%) | 0 |
| 3 | Hard | 770 | 263 (34.2%) | 507 (65.8%) | 0 |

Every window in the derived ledger is one of those two classes: there are no `PULSE`-without-`ENFORCE` windows or `ENFORCE`-without-`PULSE` windows in the observed log. Sequence numbers are continuous in all six source logs. The no-pulse windows still record about 9.4–9.7 ms mean CPU consumption against a 2.5 ms budget. This is evidence of absent enforcement, not merely a late `ENFORCE` record.

Representative raw sequence: run 1 hard has `WINDOW #29`, then `RESTORE #30`, then `WINDOW #31` with 11.975 ms consumed and no intervening `PULSE`/`ENFORCE`. A pulse-bearing interval, `WINDOW #5` to `WINDOW #9`, contains `RESTORE #6`, `PULSE #7`, `ENFORCE #8`. Source: [run 1 hard event log](../three_run_evidence_20261209_234906/run1/suite_run1/s1_hard_10ms.events).

## Code path and hypotheses

The budget timer is a one-shot relative timer on the enrolled process CPU clock (`clock_getcpuclockid()` → `timer_create()` → `timer_settime()` in `src/qnx/platform_qnx.c`). The separate window timer uses absolute `CLOCK_MONOTONIC` deadlines. On a window pulse, the single-threaded daemon runs `tf_gov_on_timer()` → `roll_part()`: it samples CPU use, rolls and resets accounting, restores any enforced member, then `evaluate()` arms a new relative CPU timer for the remaining budget.

Thus, if a window-roll event is handled before an old budget notification is handled, the current code resets/rearms the CPU timer. The controlled probe now distinguishes the main cases:

1. **Timer not expired at roll:** QNX `timer_settime()` rearms the timer from the clock value at the call. The controlled probe observed a fresh 10 ms CPU-time deadline replacing the existing one; 107 trials did so after the old CPU threshold was already crossed but before expiry status became visible.
2. **Timer already expired at roll:** in 3/3 controlled cases, the status was 0, rearm succeeded, and a pulse from the old expiration arrived 20.1–28.2 us later while the new timer remained unexpired. Whether that pulse was already queued before rearm remains unknown.
3. **Pulse queue count/generation:** the QNX public `struct _pulse` has no `count` member, and the timer's `sigevent` value is fixed at `timer_create()`. The experiment records each received pulse and the current arm generation, but the received pulse does not identify its originating rearm generation. Hidden queue compression count is not directly observable through this structure.
4. **Pulse handler runs:** the code logs a `PULSE`, calls `evaluate()`, and then performs enforcement when the remaining budget is within one tick. Such handler activity is visible in the frozen log and occurs in pulse-bearing windows.

The observed missing `PULSE` therefore places the earliest *observable* gap before the governor's `PULSE` record, but does not locate the gap within timer expiry, event enqueue, queue retention, dispatch, or logging. There are no logged synchronous platform errors, and the absence of an event sequence gap argues against loss in the downloaded event stream; neither fact proves an asynchronous timer/pulse delivery path is lossless.

Window rollover drift is not the cause: `acct.c` starts the next window at the handled roll time. That lengthens windows and changes long-run accounting, but the prior host model found no S1/S2 improvement from nominal-boundary accounting and found a worse cap under large delay. Adaptive mode adds a separate known behavior: it demotes the hog rather than stopping it, so it can consume otherwise idle CPU; this does not explain the matching no-pulse/no-enforcement share in hard mode.

## QNX API facts and limits

- QNX 8 documents a process CPU clock as the sum of its threads' execution time, and permits `timer_create()` on that clock. At most one timer in the system may use a particular process/thread CPU-clock ID.
- QNX documents relative `timer_settime()` as offset from the source clock at the call; nonzero values arm/rearm and zero disarms. Values between timer-resolution multiples round upward.
- QNX documents that CPU-time timer accuracy depends on clock period, and that a CPU-time timer may exceed the requested execution time by less than the clock period. The current guest reported a 1 ms clock period, yet AR-3 receipt/readback overshoot was multi-millisecond; that measured interval includes more than the idealized timer-resolution bound.
- QNX does not state in the referenced 8.0 `timer_settime()` page whether resetting a timer removes an already pending notification. POSIX specifies that the effect of resetting/disarming a timer on pending expiration notifications is unspecified. Do not select either outcome without the experiment.
- QNX documents pulse queueing and an internal compression optimization for identical `MsgSendPulse*()` notifications, but `struct _pulse` exposes no count field. `timer_getoverrun()` applies to timer signals; it is not a pulse-loss detector. The controlled timer probe observed one CPU pulse record per trial but did not test hidden queue compression.
- QNX documents a limit of 50 timer events per clock tick. The frozen logs do not include system-wide timer pressure evidence; the limit is a possible load condition, not an established cause here.
- `timer_getexpstatus()` returns 0 when expired and -1/`EINVAL` when not expired. It reports timer expiry status, not whether the pulse is already queued.

References: [QNX `timer_create()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_create.html), [QNX `timer_settime()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_settime.html), [QNX `clock_getcpuclockid()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clock_getcpuclockid.html), [QNX `MsgSendPulse()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/m/msgsendpulse.html), [QNX timer queues](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.sys_arch/topic/kernel_Timers.html).

## Resolution gate

The standalone rearm-semantics probe is complete; see [ISOLATION_EXPERIMENT_RESULTS.md](../controlled_timer_isolation_20261211/ISOLATION_EXPERIMENT_RESULTS.md). The next S1 gate is a separately approved, diagnostic-only governor replay that records, per member/window, the same arm generation, old deadline, expiry status, timer return/old value, pulse receipt, accounting decision, and enforcement effect. Preserve the frozen binaries and logs; do not treat the standalone probe as an S1 acceptance run.

The no-postponement/absolute CPU-deadline behavior candidate is now evidence-backed but not applied or proven to meet S1. See [PER_WINDOW_EVENT_LEDGER.md](./PER_WINDOW_EVENT_LEDGER.md), [CANDIDATE_IMPLEMENTATION.md](./CANDIDATE_IMPLEMENTATION.md), and [FINAL_ACCEPTANCE_ASSESSMENT.md](./FINAL_ACCEPTANCE_ASSESSMENT.md).
