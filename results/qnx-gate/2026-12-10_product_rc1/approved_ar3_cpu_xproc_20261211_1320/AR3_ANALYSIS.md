# AR-3 CPU-xproc result

## Result

The QNX CPU-time timer delivered its pulse late under a busy child process **without `timefenced` or `/dev/timefence`**. The one-shot, relative `SIGEV_PULSE` timer used the child process CPU clock, matching the relevant timer construction used by the governor. This demonstrates that governor re-arming is **not required** to reproduce multi-millisecond overrun.

The evidence strongly points to timer delivery/scheduling on this QNX-on-VirtualBox configuration as a major contributor. It does **not** isolate whether the delay is in QNX guest timer service, VirtualBox NEM/Windows Hypervisor Platform scheduling, or their interaction. Do not interpret it as proof that every S1/S2 failure is exclusively a hypervisor defect.

## Raw CPU-clock overshoot

Each row contains 40 successful samples, zero missed pulses. Overshoot is the spinner's CPU-clock advance from the probe's pre-arm clock read to the post-receipt clock read, minus the requested budget. Values below are milliseconds; source raw values are nanoseconds. The probe's percentile convention is nearest-rank index `floor(n*p/100)`, so with `n=40` the reported p99 is the maximum sample.

| CPU budget | n | p50 | p95 | p99 | max | missed |
|---:|---:|---:|---:|---:|---:|---:|
| 2.5 ms | 40 | 7.501377 | 7.903604 | 8.062003 | 8.062003 | 0 |
| 5 ms | 40 | 5.151843 | 5.567870 | 5.576460 | 5.576460 | 0 |
| 10 ms | 40 | 8.318466 | 10.357984 | 10.403053 | 10.403053 | 0 |
| 25 ms | 40 | 5.112638 | 5.687329 | 5.987862 | 5.987862 | 0 |

Clock metadata from the same run: `clock_getres(CLOCK_MONOTONIC)=1,000,000 ns`; `ClockPeriod_nsec=1,000,000 ns`. Thus the guest reports a 1 ms clock period, while observed CPU-time timer overrun reaches 5.58–10.40 ms. A 1 ms guest period alone does not explain the measured ~10 ms tail.

## Comparison with frozen failures

* Frozen S1 hard-mode 10 ms windows show p99 pre-pulse overshoot around 7.45–7.69 ms. The standalone 2.5 ms CPU-budget probe measured p99 8.062 ms. This is similar in scale, although sample count, workload, and harness differ.
* Frozen S2 p99 is 9.56–10.26 ms against a 2 ms limit. The standalone 10 ms budget series measured p99 10.403 ms; the 25 ms series measured p99 5.988 ms. These are not identical scenarios, but both standalone series exceed the 2 ms criterion.
* AR-3 does not measure S1 victim miss permille and cannot establish a passing/failing S1 rate. It isolates timer overrun without TimeFence.
* In the separate frozen S2 governor-event decomposition, 99.94–99.96% of total overshoot accrued before the budget pulse was handled. Pulse-to-enforce handler p99 was 13.4–24.9 us and post-pulse overshoot p99 was 33–78 us. This supports the reading that the multi-millisecond component precedes enforcement, but it is not a post-pulse measurement from this AR-3 run.

## Pre-pulse / post-pulse limitation

The probe measures target CPU time through pulse receipt/readback. It has no enforcement handler and does not stop or demote the child. Therefore these overshoot values describe the timer-observation side (before any enforcement); **post-pulse enforcement latency is not measured and is N/A**, not zero. The frozen governor-event decomposition reports enforcement after pulse at microsecond scale, but that is separate evidence from a different run.

## Root-cause and fix decision

The offered “p99 <=2 ms without TimeFence => governor re-arm” branch does not apply: every tested budget series has p99 above 2 ms, and the 10 ms series is about 10.4 ms. A governor-only re-arm patch is not supported by this evidence and would not remove the independently reproduced delay. Conversely, AR-3 alone does not prove a specific VirtualBox defect or justify changing VM/host settings.

Observed platform facts are VirtualBox 7.2.22, one vCPU, QNX 8.0.0, HPET off, `ClockPeriod=1 ms`, and VirtualBox falling back to NEM because VT-x is unavailable while Windows Hypervisor Platform is present (see `AR3_PLATFORM_SNAPSHOT.txt`). The frozen independent timer diagnostic also found a busy-state ~10.4 ms grid for both monotonic and CPU-time timers. Together these support a platform timer-delivery/scheduling bottleneck on the current VM.

Source cross-check: the governor's per-process CPU budget timer uses the target's CPU clock and a relative `timer_settime()` in [`p_arm_cpu`](../../../../src/qnx/platform_qnx.c#L127). The daemon's [`rearm_deadline`](../../../../src/qnx/timefenced.c#L71) is a separate `CLOCK_MONOTONIC` window-deadline timer. AR-3 matches the former timer construction without the governor; it does not exercise governor budget-share re-arming.

**No clock-period or hypervisor setting was changed.** Lowering QNX `procnto -C` would change the guest clock period (configured at boot) but is not evidenced as a fix for a delay around ten times the current period. CPU-time timer `TIMER_TOLERANCE`/HRT is not a supported remedy for this timer type. To meet S1/S2, the next engineering gate is to run the same frozen workloads on a validated native QNX target (or a separately qualified virtualization backend), then decide whether a platform-specific design is supportable. Keep the current VirtualBox result as a diagnostic failure; do not claim S1/S2 pass.

## Artifacts

* Raw samples, summaries, status and wrapper scans: `./p1_cpu_xproc_spin_20261211_1320/`
* Driver verdict and checksums: `./p1_cpu_xproc_spin_20261211_1320/host_driver.txt`, `./p1_cpu_xproc_spin_20261211_1320/SHA256SUMS`
* QNX/VirtualBox details: `./AR3_PLATFORM_SNAPSHOT.txt`
* VirtualBox NEM/WHP log excerpt: `./AR3_VBOX_NEM_EVIDENCE.txt`
* Frozen baseline/decomposition: `../../blocker_resolution/S1_S2_DIAGNOSTIC_DESIGN.md`
