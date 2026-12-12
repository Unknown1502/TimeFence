# Per-window S1 event ledger

## Method and source

The derived [CSV ledger](./PER_WINDOW_EVENT_LEDGER.csv) groups every event between consecutive `WINDOW` records in all six frozen S1 event logs. It has 4,579 data rows; the first partial interval before the first `WINDOW` in each file is excluded. It includes start/end sequence numbers and monotonic timestamps, interval, CPU consumption, budget, counts for `PULSE`, `ENFORCE`, `RESTORE`, and `ERROR`, observed event types, and a per-window classification.

The source logs are frozen evidence under [three_run_evidence_20261209_234906](../three_run_evidence_20261209_234906/). The separate aggregate [target_s1_regime.txt](./host_model/out/target_s1_regime.txt) reports the same window and rate totals. Neither the source logs nor their original manifests were modified.

## Ledger totals

| Run | Mode | Windows | PULSE + ENFORCE | No PULSE + no ENFORCE | Other combinations | ERROR events |
|---:|---|---:|---:|---:|---:|---:|
| 1 | Adaptive | 756 | 252 | 504 | 0 | 0 |
| 1 | Hard | 764 | 254 | 510 | 0 | 0 |
| 2 | Adaptive | 761 | 234 | 527 | 0 | 0 |
| 2 | Hard | 767 | 231 | 536 | 0 | 0 |
| 3 | Adaptive | 761 | 244 | 517 | 0 | 0 |
| 3 | Hard | 770 | 263 | 507 | 0 | 0 |
| **Total** | | **4,579** | **1,478** | **3,101** | **0** | **0** |

Across each individual event file, sequence numbers have no gaps. This establishes that the saved event stream is internally continuous; it does not establish that the event stream contains every kernel timer event.

## Representative rows

| Source interval | Ledger observation |
|---|---|
| Run 1 adaptive: `WINDOW #3` → `WINDOW #4` | No intervening event; next window records 9,365,896 ns consumed against 2,500,000 ns, interval 11,065,000 ns. |
| Run 1 hard: `WINDOW #29` → `WINDOW #31` | Only `RESTORE #30`; next window records 11,975,276 ns consumed against 2,500,000 ns, interval 12,273,000 ns. No pulse or enforcement event. |
| Run 1 hard: `WINDOW #5` → `WINDOW #9` | `RESTORE #6`, `PULSE #7`, `ENFORCE #8`; pulse-bearing enforcement is visible in the event stream. |

The exact rows are in the CSV; these examples are not replacements for the complete ledger.

## Earliest missing event

The earliest missing **observable governor event** in a no-enforcement interval is `PULSE`. For all 3,101 such windows, there is no `PULSE` record and no `ENFORCE` record. There are no preceding `ERROR` records indicating a synchronous `timer_settime`, CPU-clock, or scheduler operation failure in those windows.

The event log starts at `PULSE` handling (after the governor samples CPU time). It does not record:

1. the exact instant target CPU time crossed the budget;
2. kernel timer expiry;
3. pulse enqueue/queue identity or an internal queue-compression count (not exposed by `struct _pulse`);
4. dispatch thread ready time or receive-entry time;
5. timer status immediately before rearm; or
6. an arm generation tying a later pulse to a prior window.

Therefore the ledger cannot identify the earliest *causal* missing event among expiry, notification creation/enqueue, pending-event survival, dispatch, and application logging. Specifically, it cannot prove the hypothesized “rearm cancels stale pulse” mechanism.

## Interpretations kept separate

- **Observed:** approximately two thirds of windows exceed the 2.5 ms budget, and no enforcement event appears in those windows.
- **Observed:** when a pulse record exists, an enforcement record also exists in the same interval; pulse-to-enforcement is microseconds in the frozen S2 analysis.
- **Source fact:** the window timer is absolute monotonic; the process CPU budget timer is relative one-shot, rearmed by `evaluate()` after window roll and other events.
- **Unproven:** timer rearm cancels an expired-but-undelivered CPU timer notification.
- **Unproven:** pulse compression or resource exhaustion hides multiple timer events. QNX documents internal compression for identical `MsgSendPulse*()` notifications, but `struct _pulse` has no count field; neither the frozen logs nor the controlled timer probe can read a hidden compression count. The probe records received pulse records only.
- **Unproven:** host/hypervisor timer delivery specifically causes the missing pulse windows.

The separate [controlled timer experiment](../controlled_timer_isolation_20261211/ISOLATION_EXPERIMENT_RESULTS.md) found that relative rearming can move an unexpired CPU timer deadline later, including after target CPU time crossed the previous deadline. This strengthens the window-roll starvation hypothesis, but does not retroactively identify the cause of each frozen no-pulse ledger row.

The diagnostic gate and required fields are in [S1_ROOT_CAUSE.md](./S1_ROOT_CAUSE.md) and [TIMER_LATENCY_BUDGET.md](./TIMER_LATENCY_BUDGET.md).
