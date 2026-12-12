# S1 / S2 root-cause analysis (offline, post-validation)

Written 2026-12-10 after the three-run evidence suite. **Nothing in this analysis touched the QNX guest or started `timefenced`.** It reads frozen evidence and runs host-only code.

| item | value |
|---|---|
| Frozen evidence analysed | `results/qnx-gate/2026-12-10_product_rc1/three_run_evidence_20261209_234906/` (383-file SHA-256 manifest verified **383/383 OK**, no unlisted file; `post_validation_analysis_20261209_201957/00_evidence_freeze_verification.txt`) |
| New artifacts (this analysis) | `results/qnx-gate/2026-12-10_product_rc1/post_validation_analysis_20261209_201957/` (analysis scripts and their outputs; nothing in the frozen evidence was changed) |
| Platform of every number below | QNX 8.0.0 x86_64 guest, 1 vCPU, VirtualBox 7.2.22, NEM / Windows Hypervisor Platform, `clock_getres` = 1 ms. Nothing here is a statement about native hardware |
| Product source analysed | `src/core/governor.c` sha256 `71847caa…9639`, `acct.c` `bbcb6b85…ddf`, `budget.c` `d3340637…186`, `src/qnx/timefenced.c` `36f8dff1…1f4d`, `platform_qnx.c` `fdf5a7a5…4463` (full list `02_source_baseline_before_changes.sha256`) |

## 0. Conclusion in five lines

1. The governor's *reaction* is fast and correct on the target (PULSE to ENFORCE about 47 µs adaptive, 7-8 µs hard). It is the *detection* that is late.
2. Budget-exhaustion detection is late by an amount that looks like **a uniformly distributed delay up to about 10.4 ms**: S2 overshoot p50 5.3-5.6 ms and p99 9.6-10.3 ms across three runs. S1 at a 10 ms window cannot work with a detector that is late by up to about one window.
3. The timestamps of PULSE and WINDOW events in the raw logs sit on a periodic grid of about **10.38 ms**, and that grid predicts the measured lateness of the window timer for six different windows (20 to 200 ms) to within 0.3 ms. A TimeFence-free probe (`tickprobe.c`) shows the same coarseness (`nanosleep(1 ms)` p50 10.31 ms on a busy CPU).
4. With the **real, unmodified governor code** and *exact* timers, a deterministic model meets both criteria (S1 0 permille, S2 overshoot about 0). With a 10.38 ms busy-CPU timer grid it fails both and reproduces the S2 distribution and several out-of-sample numbers (section 5). **That makes the timer behaviour sufficient to explain the failures. It does not prove it is the cause.**
5. Most likely root cause: **coarse timer-event delivery of this guest (about 10.4 ms while the vCPU is busy), a platform property.** Confidence: HIGH that it dominates S1/S2 here; MEDIUM that it originates in the virtualization layer rather than in the guest kernel configuration (not separable offline); UNKNOWN for native hardware. No governor logic defect was found. **No production source was changed.**

## 1. Observed facts (each with a pointer)

All paths relative to `three_run_evidence_20261209_234906/` unless stated. "run N" = `runN/suite_run1/` (the harness tags every run's guest directory `suite_run1`).

| # | fact | where |
|---|---|---|
| F1 | S1 adaptive 25 %/10 ms: 884 / 902 / 904 permille; S1 hard: 895 / 881 / 897; limit <= 10. S2 hard 100 ms p99 overshoot 10.26 / 9.66 / 9.56 ms, p50 5.59 / 5.44 / 5.29, limit <= 2 ms | `run{1,2,3}/summary.tsv` |
| F2 | Control (no TimeFence): 905 / 908 / 905 permille. The victim starts 1 s before the hog, so 95 of 1000 jobs are unloaded and 905 miss. The model reproduces **905** exactly | `run*/suite_run1/s1_off.periodic`; model `20_sim_enforcement_output.txt` |
| F3 | Governed hog utilisation at 10 ms: 71.9-73.5 % against a 25 % budget (hog self CPU 7.34 s of 10 s) | `run*/summary.tsv`, `s1_adaptive_10ms.hog` |
| F4 | Budget pulses arrive late. S1 adaptive 10 ms, budget 2.5 ms: consumed at pulse minus budget p50 **6.32 ms**, p99 7.45 ms, in all three runs. Only **one window in three** (0.333) sees a PULSE before the window rolls; the PULSE arrives p50 9.26 ms after window start | `10_event_statistics.txt`, `s1_adaptive_10ms.events` |
| F5 | Governor reaction after a pulse: PULSE to ENFORCE event gap p50 47 µs, p99 0.43 ms (adaptive, 2 threads demoted); 7-8 µs, p99 16 µs (hard). `platform_errors=0`, `restore failures=0` | `10_event_statistics.txt`; `s1_adaptive_10ms.daemon.log` |
| F6 | The monotonic window-deadline timer is late by `ceil(W/P)*P - W` with **P = 10.382 ms** while the CPU is busy: W=20 ms predicted 0.76 vs observed 0.81/0.74/0.78; 50: 1.91 vs 2.05/1.91/1.86; 100: 3.82 vs 3.73/3.81/3.81 (and 3.73/4.13/3.72, 4.01/3.91/3.61 in two other scenarios); 200: 7.63 vs 7.84/7.54/7.54 (ms). P was calibrated on the 10 ms windows only | `11_grid_prediction.txt` step 2 |
| F7 | While the CPU is mostly idle (hard mode: hog SIGSTOPped) the same timer is late by only 1.04-1.22 ms p50, 2.1-2.9 ms p99 | `11_grid_prediction.txt` step 2b |
| F8 | PULSE and WINDOW timestamps are periodic: best period 10.38 ms (run 1), 10.40 (run 2), 10.37 (run 3), resultant length R 0.35-0.49 over about 2000 events (R > 0.06 is p < 1e-3 under uniform phase for N about 2000) | `11_grid_prediction.txt` step 1 |
| F9 | S2 overshoot is spread like a uniform delay on [0, P): predicted p50 5.19 / p99 10.28 ms; observed p50 5.29-5.59 / p99 9.56-10.26 ms, min 0.08-0.39, max 9.8-16.2 | `11_grid_prediction.txt` step 3 |
| F10 | TimeFence-free probe on this guest (spinner at priority 5 so the CPU is busy): `nanosleep(1 ms)` min 1.10 / p50 10.31 / p99 18.55 ms; process-CPU-clock timer fires at 9.97 / 10.09 / 19.51 / 30.13 / 59.35 ms for budgets 2.5 / 5 / 10 / 25 / 50 ms | `../tickprobe.log`, `../tickprobe.c`, `../ENV_TIMER_GRANULARITY_NOTES.txt` |
| F11 | The victim accumulates backlog: `max_start_late_ns` 193 ms to 1.01 s, p99 response 182-997 ms in the governed 10 ms runs. A job late by more than the period makes every following job late until the CPU is free, so misses cascade | `run*/suite_run1/s1_*_10ms.periodic` |
| F12 | The 25 %/10 ms configuration was applied: `CREATE a=2500 b=10000000` is the first event; mode in `show`; same `tf_hog`, `tf_periodic`, `tf`, `timefenced` binaries (SHA-256 verified on both sides) in control and governed runs and in all three runs | `s1_*_10ms.events`, `run*/deploy.log` |
| F13 | The window start is set to the *handling time* of the roll, not to the nominal boundary (`window_start_ns = now_ns`). Effective window = W + lateness; observed 10 ms windows spaced p50 11.0 ms apart | `src/core/acct.c:374`; `10_event_statistics.txt` |
| F14 | The pre-registered S2/S1 *configurations* differ from the executed ones: see section 8 | `docs/TEST_PLAN.md` vs `tests/target/product_suite_remote.sh` |

## 2. Source-code locations (the path an enforcement takes)

| step | code |
|---|---|
| CPU clock selection | `platform_qnx.c:143-148` `clock_getcpuclockid(pid)` per member, one timer per process clock |
| timer creation | `platform_qnx.c:150-158` `timer_create(cid, SIGEV_PULSE_INIT(coid, pulse_prio, budget_code, pid))`; timer value = pid, so a stale pulse is attributed correctly |
| arming | `platform_qnx.c:162-167` `timer_settime(t, 0 /*relative*/, rel_ns)`; `rel_ns == 0` disarms (`governor.c:245`) |
| share arithmetic | `governor.c:366-378` `arm_share = remaining / members`, floored at one tick (`budget.c:38-46`) |
| decision | `governor.c:351-379` `evaluate()`: `gp->enforced || remaining <= tick` then `enforce_part` |
| pulse entry | `governor.c:547-559` `tf_gov_on_budget`: `observe_all` (reads every member's CPU clock), emit PULSE, `evaluate` |
| enforcement | `governor.c:229-269` `enforce_part`: disarm, SIGSTOP (hard) or `demote_member` to priority 1 keeping policy (adaptive) |
| window roll | `governor.c:381-392` `roll_part`: observe, `tf_acct_window_roll`, `restore_part`, `evaluate`; `acct.c:341-376`, `window_start_ns = now_ns` at line 374 |
| deadline timer | `timefenced.c:71-86` `rearm_deadline()` (absolute `CLOCK_MONOTONIC`, re-armed after every entry), `governor.c:613-636` `tf_gov_next_deadline` |
| event loop | `timefenced.c:429-440` `dispatch_block` / `dispatch_handler`; `ChannelCreate(_NTO_CHF_FIXED_PRIORITY ...)` at 348; pulse priority = daemon priority 40 at 151 and 377 |
| accounting | `acct.c`: consumed = sum(last - base) + retired per partition; budget `window * ncpu * bp / 10000` (`budget.c:10-20`) |
| workloads | `workloads/tf_periodic.c:85-108` (absolute releases, miss = response > period), `workloads/tf_hog.c:29-46` |
| harness | `tests/target/product_suite_remote.sh:41-73` `run_case`, `96-107` S1, `109-118` S2 |

## 3. Layer-by-layer findings (the four layers you asked about)

**A. CPU-time timers.** Clock selection, `timer_create` configuration, relative arming, expiry threshold (`remaining <= tick`), re-arming at each roll and on early pulses, and disarm on enforcement and on shutdown are consistent with the QNX facts recorded in `docs/QNX_API_MATRIX.md` and the gate spikes (one timer per process clock, relative arming, pulse value = pid). Process-clock accounting is the sum over members, as designed. No misuse was found. The *delivery latency* of the timer is the only anomaly: F4, F8-F10.

**B. Event loop.** Single thread, fixed priority 40 above the hog (30) and the victim (20), `_NTO_CHF_FIXED_PRIORITY` so a low-priority client cannot lower it, pulses at the same priority. Delayed and stale events are handled (`tf_gov_on_budget` returns `TF_ENOENT` for a process that left; a stale pulse after a roll just re-arms the share). After a pulse the loop reacts within tens of microseconds (F5). **The logs cannot separate "the kernel raised the pulse late" from "the pulse was queued on time but the governor ran late"**; both look like consumed-at-pulse minus budget. The second is unlikely (priority 40 against a 30 hog; reaction latency small once it runs; the TimeFence-free probe shows the same lateness) but is not excluded by the evidence. A pulse-timestamp probe in the guest kernel is not available.

**C. Accounting and enforcement.** Budget arithmetic is host-tested (979 + 889 + property checks; 42 of 44 governor mutants killed, 2 argued equivalent). On the target, WINDOW events carry consumed/budget, and `consumed` at the roll equals the hog's own CPU within the windows analysed (S3 hard utilisation 24.4-25.1 % for a 20 % budget plus the measured overshoot). Adaptive demotion and restore are exact (S8: `1r 1r` to `40r 30r`). Late thread detection and leak detection pass. No defect that would produce a 70 % share at a 25 % budget is present once the timer delay (F4) is accounted for.

**D. Harness and workloads.** The same binaries run control and governed cases (F12). The control (905) matches an analytic expectation (F2), so the harness does not itself distort the victim. The measured quantities are computed by `tf_periodic` itself, not by the harness. The 25 %/10 ms settings were applied (F12). **Overhead check:** the suite is started at priority 45 and its children inherit it, so `tf events --follow` (which wakes every 100 ms, `tf.c:153-157`, reads and writes a few KB) runs *above* the hog, the victim and the governor. It is a bounded cost (about 10 short wake-ups per second; the daemon's own CPU, which includes serving those reads, is 0.50-0.56 % of the run) and cannot produce multi-millisecond victim delays on a 10 ms period by itself, but its own CPU was not measured separately, so this is an estimate and not a proof. The control run has no follower and still misses 905. **Deviations from `docs/TEST_PLAN.md` exist and are listed in section 8**; none of them flips a verdict direction, but they must be stated.

## 4. Timing calculations

Let P = 10.38 ms (the calibrated grid), W the window, B the budget in CPU time.

* **S1, W = 10 ms, B = 2.5 ms.** A window starts at a handled timer event (a grid point plus about 0.05 ms). The CPU timer is armed 2.5 ms ahead; its expiry falls inside the grid interval, so the pulse is delivered at the next grid point, about 10.3 ms after the roll. The deadline timer (due at +10 ms) is delivered at the *same* grid point. So the pulse and the window roll are nearly simultaneous; in one window out of three the pulse is handled first (F4: p50 9.26 ms after the window start) and the hog is demoted for the last 1-2 ms, in the others the roll comes first and the hog is never demoted at all. Result: hog share about 73 % (F3).
* **Victim.** It needs 2 ms of every 10 ms (20 %). The hog is at priority 30 above the victim (20) for about 10.3 of every 10.7 ms, so the victim's response is about 10 ms or more for nearly every job. Once a job is more than one period late nothing recovers the backlog (F11), so the miss rate converges to roughly the control value minus the unloaded second: 881-904 permille measured. In the model the S1 result for this grid depends on the phase of the grid against the 10 ms victim period (0-905 permille), and the observed values sit at the bad phases.
* **S2, hard 25 %/100 ms.** The hog runs freely until its CPU timer is delivered: the extra consumption is the delivery lateness L, uniform on [0, P) if the phase is random: p50 = P/2 = 5.19 ms and p99 about 0.99 P = 10.28 ms. Observed p50 5.29-5.59, p99 9.56-10.26 (F9). The pre-registered limit is `ncpu * (tick + 1 ms)` = 2 ms, so S2 could only pass if the delivery grid were about 2 ms or finer (the model: a 2 ms grid gives p99 1.37-1.87 ms, a 5 ms grid 3.0-4.5 ms).
* **Window timers.** `ceil(W/P)*P - W` for W = 20, 50, 100, 200 ms gives 0.76, 1.91, 3.82, 7.63 ms against observed medians 0.74-0.81, 1.86-2.05, 3.6-4.1, 7.5-7.8 ms (F6).

## 5. Deterministic model (what it shows and what it cannot show)

`tests/host/sim_enforcement.c` (built by `make sim`, self-test in `make test`) runs **the real governor sources** against a simulated single-CPU strict-priority scheduler (10 µs steps) and a timer-delivery model. It reproduces the S1/S2/S3 workloads of the harness. Full table: `20_sim_enforcement_output.txt`.

| timer model | S1 adaptive / hard (limit <= 10) | S2 p50 / p99 (limit p99 <= 2000 µs) | S1 100 ms informational (target 404-409 / 271-273) | S3 util % (target 96.4-96.9 / 24.4-25.1) |
|---|---|---|---|---|
| control, no governor | 905 (target 905 908 905) | | | |
| M0 exact timers | 0 / 0 | 0 / 0 | 273 / 273 | 100.0 / 20.0 |
| M1 declared 1 ms tick | 0 / 0 | 0 / 0 (worst phase 1000) | 216 / 216 | 100.0 / 20.0 |
| M2 CPU timers on a 2 ms grid | 0 / 0 | 1370 / 1370 (worst 1870) | 216 / 216 | 100.0 / 20.5 |
| M3 CPU timers on a 5 ms grid | 0 / 0 | 3000 / 3000 (worst 4500) | 252 / 252 | 100.0 / 22.3 |
| M4 all timers on a 10.38 ms grid | 481 / 481 (phases 479-917) | 6140 / 6140 | 416 / 416 | 100.0 / 20.2 |
| M5 10.38 ms grid while busy, 1 ms idle wake | 469 / 235 (phases 233-905) | **5150 / 10210** | **403 / 288** | 100.0 / **25.0** |
| M6 exact governor timers, victim's own wake-ups on the busy grid | 107 / 0 | 0 / 0 | 345 / 273 | 100.0 / 19.8 |

What the model supports:

* **No governor logic defect in the modelled path:** with exact timers (M0) and with the declared 1 ms tick (M1) the unmodified governor meets S1 (0 permille) and S2 (p99 within the 2 ms limit).
* **Timer lateness alone is sufficient:** M5 reproduces S2 (5.15 / 10.21 ms against 5.29-5.59 / 9.56-10.26) and, **without being fitted to them**, S1 at 100 ms (403 against 404-409), S3 hard utilisation (25.0 against 24.4-25.1) and, roughly, S1 hard at 100 ms (288 against 271-273). Every M4/M5 grid phase fails S1 at 10 ms (233-917 permille).
* **A floor independent of the governor (M6):** with *exact* governor timers but the victim's own `clock_nanosleep` wake-ups delivered on the busy grid, adaptive S1 still misses 107 permille, because adaptive mode keeps the CPU busy by design (the demoted hog is still running). If that assumption holds on the target, the adaptive S1 criterion could not be met by any governor there. **This is a modelled consequence, untested on the target.**

What the model cannot show: it does not reproduce the S3 adaptive utilisation (model 100 %, target 96.4-96.9 %; the model has no governor, follower or sshd CPU cost, so this is unexplained here), S1 hard at 100 ms is 6 % above the target (288 against 271-273), the grid itself is an *assumption* fitted to timestamps, interrupt/scheduler latency and RR slicing are not modelled, and nothing in it distinguishes a hypervisor cause from a guest-kernel cause. It is evidence for "sufficient", not for "the cause".

## 6. Fault tree

```
S1 and S2 criteria FAIL on the target
├─ A. Detection of budget exhaustion is late by up to ~one window         [SUPPORTED: F4 F8 F9 model M5]
│   ├─ A1. Timer events are delivered on a coarse grid (~10.4 ms) while the vCPU is busy
│   │   │                                                               [SUPPORTED: F6 F7 F8 F10; tickprobe is TimeFence-free]
│   │   ├─ A1a. virtualization layer (VirtualBox 7.2.22 NEM/WHP, no HPET, kvm paravirt)
│   │   │                                                               [PLAUSIBLE, NOT SEPARABLE offline]
│   │   │   └─ A1a-i. NEM does not cancel a vCPU that runs guest code without VM exits, so guest timer
│   │   │        interrupts wait for the next host-side poke (candidate from VirtualBox issue #1003, section 7a)
│   │   │                                                               [CANDIDATE, UNVERIFIED for this guest]
│   │   ├─ A1b. guest kernel timer/tick configuration under that hypervisor
│   │   │                                                               [PLAUSIBLE, NOT SEPARABLE offline]
│   │   └─ A1c. host (Windows) timer or power-management behaviour    [UNLIKELY: host resolution 0.977 ms recorded; not excluded]
│   ├─ A2. kernel raised the pulse on time, governor scheduled late     [UNLIKELY: priority 40 > 30, reaction 47 µs; NOT excluded]
│   └─ A3. CPU-time timer implementation is itself tick/slice-quantised (would also exist natively)
│                                                                       [OPEN: needs a native run; declared tick is 1 ms]
├─ B. Governor reaction or logic is wrong                               [NOT SUPPORTED: F5; M0/M1 pass; 42/44 mutants killed]
├─ C. Accounting error (consumed misreported)                           [NOT SUPPORTED: S3 hard 24.4-25.1 % for 20 %+overshoot]
├─ D. Harness/workload distortion                                       [NOT SUPPORTED: F2 F12; deviations in section 8 do not change direction]
└─ E. Victim's own timer wake-ups are late on a busy CPU (adaptive keeps the CPU busy)
                                                                         [MODEL-SUPPORTED (M6), UNTESTED: possible floor for S1 adaptive]
```

## 7. Most likely root cause, confidence, alternatives

**Root cause (most likely):** budget-exhaustion detection relies on kernel timers (CPU-time timer pulses and one monotonic deadline timer). On this guest, timer events are delivered on a grid of about 10.4 ms while the vCPU is busy, so detection lags by a uniformly distributed 0-10.4 ms. A 10 ms window is the same size as the lag, so enforcement happens at the end of the window or after it; the 100 ms S2 configuration gets a p50 of 5.3 ms and p99 of about 10 ms of overshoot.

| claim | confidence | basis |
|---|---|---|
| Delay in timer-event delivery dominates the S1/S2 failures on this platform | **HIGH** | quantitative agreement across 6 window sizes (F6), S2 distribution (F9), independent TimeFence-free probe (F10), real-code model sufficiency (section 5), no competing defect found |
| The delay arises in the virtualization layer | **MEDIUM** (was MEDIUM-LOW; changed 2026-12-10 by section 7b) | a controlled TimeFence-free idle-versus-busy probe shows the coarse delivery only while the vCPU runs continuously, which a vCPU-not-interrupted-without-VM-exits mechanism predicts (candidate A1a-i, third-party, unverified for this guest); a guest-side cause that depends on load is **not excluded** and nothing separates the two |
| The delay would also occur on native hardware | **UNKNOWN** | no native run exists. The declared tick is 1 ms; a native 1 ms tick would give S2 p99 about 1 ms in the model (M1) |
| The S1 adaptive criterion is reachable by any governor on this platform | **LOW** | M6 floor (modelled only) |

**Alternatives not excluded** (none is supported better than A1): A2 (late scheduling of the daemon); A3 (kernel CPU-timer quantisation present on any host); a guest boot/clock option (`procnto -C`, tick) in the image; Windows power or timer coalescing on the host; interaction between the 10 ms victim period and the grid (the S1 numbers depend on phase).

**Things that are not the explanation:** a bug in the arming arithmetic (host tests, mutation tests and the 25.0 % hard-mode utilisation contradict it), restore failures (0), platform errors (0), a different binary in the control run (identical hashes), the harness stealing CPU from the victim (control 905 reproduced).

## 7a. External sources found after the freeze (web check 2026-12-10, read-only, no target access)

These are third-party statements. None was reproduced here. They add candidates and questions; they change **no** confidence value in section 7.

| source | what it says | how it relates | status |
|---|---|---|---|
| VirtualBox issue #1003, "NEM (Windows): guest freezes when the timer vCPU runs guest code without exits" (<https://github.com/VirtualBox/virtualbox/issues/1003>), reported against 7.2.22, label "bug", state Backlog | The reporter's code reading (v7.2.22, Linux 8-vCPU guest, **patched build not tested**) says the last vCPU runs all TM timers, `WHvRunVirtualProcessor` has no timeout, and a vCPU in busy guest code with no VM exits is not cancelled when a timer becomes due; a 10 ms host timer skips its poke if the timer flag is already set | Same VirtualBox version and backend as this guest. A busy spinner is the "guest code without exits" case. It could explain the ~10.4 ms busy-CPU grid (A1a-i) and the 2-vCPU timer stall (L-MC) | **CANDIDATE, UNVERIFIED.** Third-party code reading, Linux guest, not confirmed by the VirtualBox maintainers, not reproduced with a QNX guest |
| QNX community thread "QNX 8: ClockPeriod() can no longer be used to set clock period" (<https://community.qnx.com/sf/go/post122617>), QNX staff replies, Oct 2024 | QNX 8 is tickless with per-core timers; default timers are still tick-aligned (expiry rounded up to the next tick, 1 ms by default); the `procnto -C` option sets the tick; high-resolution timers need `PROCMGR_AID_HIGH_RESOLUTION_TIMER` and `TIMER_PRECISE`/`TIMER_TOLERANCE`, at the cost of extra interrupts | Our `timer_create`/`timer_settime` calls use none of these (`src/qnx/platform_qnx.c`, `src/qnx/timefenced.c`). Tick alignment explains at most about 1 ms of lateness, **not** 10.4 ms, so it is not the cause of the grid. It is a separate, smaller contribution (A3 stays OPEN) | **FACT about QNX behaviour as stated by staff; its effect here is untested** |

Consequences:

* The hypothesis stays "timer delivery lateness on this guest dominates S1/S2". A1a-i is one concrete mechanism that would fit; A1b (guest configuration) and A3 are not excluded.
* A1a-i predicts: lateness is large only while the vCPU runs without VM exits; an idle vCPU, or a busy vCPU that causes regular exits, should show much smaller lateness; the effect should depend on the VirtualBox backend. Section 10 item 1 (busy vs idle probe) is therefore the discriminating test.
* No production source is changed. Using high-resolution timers is **not** a justified fix on this evidence: it targets the 1 ms tick alignment, while the lateness measured here is about 10 ms, and it would need a target run to verify.

## 7b. Controlled idle-versus-busy timer diagnostic (target, 2026-12-10; added after the freeze)

Evidence: `community_timer_diagnostic_20261210_144137/` (README, raw logs, analysis). TimeFence-free probe, no daemon, 1 vCPU guest, 3 interleaved repetitions per condition, 1920 samples per condition (plus 600 busy-only CPU-clock-timer samples).

Kinds of statement kept apart:
* **Observed:** idle guest, monotonic timers and `nanosleep` late by mostly 0 to 2 ms (5 of 1920 samples 5 ms or more, maximum 30 ms, unexplained). Busy guest (one extra priority-5 CPU-bound thread): late by up to about 20 ms depending on the interval; for every interval and every repetition the receipt times repeat with a period of 10.34 to 10.48 ms (corrected p below 1e-10). The process CPU-clock timer can be measured only while busy (no CPU time accrues when idle); its overshoot p50 was 7.78 / 5.26 / 0.35 / 5.83 / 1.42 ms for budgets 2.5 / 5 / 10 / 25 / 50 ms, similar to `tickprobe.log` for three of five budgets.
* **Model prediction (unchanged):** a grid of about 10.4 ms while busy (sections 5 to 6). The new data are an independent, TimeFence-free observation of that grid, including at intervals not used before (1 ms to 50 ms pulses) and with the idle condition as control.
* **Third-party report (unverified here):** VirtualBox issue #1003 (section 7a). Its prediction that busy exit-free vCPUs show the delay and idle ones do not is **consistent** with the observation. Its mechanism was not tested: no busy-with-VM-exits control and no host-side kick were run.
* **Hypothesis (unchanged in status):** the delay originates outside the guest. **Not confirmed.**
* **Confirmed conclusion:** only "on this guest the coarse delivery is load dependent". Nothing about native hardware, other hypervisors, or the QNX kernel in general.

What changed: fault-tree node A1 (coarse delivery while busy) is now supported by a controlled idle control; confidence that the delay arises in the virtualization layer is raised from MEDIUM-LOW to MEDIUM (table in section 7); all other labels and the S1/S2 verdicts are unchanged. Remaining discriminating tests (not run, need authorisation): busy loop that also causes VM exits; host-side kick; native hardware (`community/high_res_timer_and_followup_PROPOSAL.md`).

## 8. Harness conformance with the written test plan (found while checking layer D)

| scenario | `docs/TEST_PLAN.md` | executed by `product_suite_remote.sh` | effect |
|---|---|---|---|
| S1 | 60 s with and without TimeFence; threshold <= 1 % | 10 s (`SECS=10`); same <= 10 permille | shorter sample; verdict direction unchanged (881-904 vs 10) |
| S2 | hog at **25 %/10 ms**, 60 s; per-window consumed vs the independent CPU clock agree within 1 tick per member; p99 overshoot <= ncpu*(tick+1 ms) | **hard mode, 25 %/100 ms**, 10 s, p99 overshoot only; the *accounting-agreement half is not measured* | the executed S2 is a variant; the plan's 25 %/10 ms S2 and the accuracy half were **not run** |
| S3 | 20 %/10 ms | 20 %/100 ms | variant |
| S6 | children accounted to the parent's partition; `SPAWN_HOLD` zero unaccounted CPU | children are **not** enrolled (INFO, documented limit) | the plan's criterion is not what was tested; the product does not do it |
| S7 | time-to-demote measured | >= 10 threads demoted in one enforcement; time not measured | partial |
| S10 | windows 2/5/10/20/50/100 ms; overshoot, pulses/s, governor CPU per window | 20/50/100/200 ms; pulses/s, governor CPU, hog utilisation | variant (the 5 ms floor excludes 2 ms) |
| S9 | demoted client to server at priority 30 | not implemented (now added, never executed: section 10) | NOT RUN |
| S11 | `SCHED_SPORADIC` baseline; criteria to be frozen by the user | not implemented | NOT RUN (criteria never frozen) |

The S1/S2 verdicts in `docs/RESULTS.md` are verdicts of the *executed* scenarios. A plan-conformant S2 (adaptive or hard, 25 %/10 ms, 60 s, with the accounting-agreement check) has not been run. Offline re-reading of the existing S1 hard 10 ms events gives window overshoot p99 14.4 ms and max 20.3 ms (run 1), which is far above 2 ms, but that is a different scenario and is **not** a substitute result.

## 9. The smallest technically justified correction

* **For S1 and S2 themselves: none is supported by the evidence.** The timer delay is outside the governor. Lowering the budget, enlarging the window, moving thresholds or arming "early by a guard band" would manufacture a pass or trade overshoot for undershoot without removing the lag (a lag as large as the window cannot be compensated by arming earlier than zero, and a re-armed short timer is late by the same grid, F10). None of these is done.
* **No production source was modified** (hashes in `02_source_baseline_before_changes.sha256`; re-verified at the end of the work).
* **Smallest justified product change, not implemented because it needs a target run to verify and would invalidate the frozen binary identity:** a start-up and run-time *timer-quality diagnostic* in `timefenced`: probe the effective delivery lateness (for example 20 x `nanosleep(1 ms)` while a lower-priority spinner keeps the CPU busy, and record the lateness of the first real CPU-timer pulses against the budget), log it, and emit a warning event when `effective_granularity > window / 5` so that an unenforceable window is reported instead of silently accepted. It changes no enforcement decision, no API, no threshold. It makes this exact failure visible to an operator. Needs a separately authorised bounded target run.
* **Not justified:** polling with a periodic monotonic timer (same grid, F6), a guard band, `SCHED_SPORADIC` or in-kernel accounting as a *fix* (they run on the same timer source here; they are the S11 baseline question, not a repair).

## 10. What can only be verified on native hardware (or another timer source)

Each item needs a **new, separately authorised, bounded** target test. None was run.

1. Timer-delivery lateness of `CLOCK_MONOTONIC` and process-CPU-clock timers for 1 to 50 ms intervals, with a busy and with an idle CPU, using a TimeFence-free probe (the existing `tickprobe.c` is the template). This separates A1 from A3 and A1a from A1b if run on two timer configurations. It also tests A1a-i (section 7a): compare a spinner with no VM exits against a loop that causes regular exits. If useful, also compare a high-resolution timer (`PROCMGR_AID_HIGH_RESOLUTION_TIMER`, `TIMER_PRECISE`) with a default timer, to measure the separate 1 ms tick-alignment effect.
2. The S1 and S2 scenarios exactly as pre-registered and as planned, unchanged, on native x86_64 or on a hypervisor with a precise timer.
3. Whether the victim's own periodic wake-ups are late on a busy CPU (M6).
4. Multi-core: the 2-vCPU guest stalls timers (BLOCKED); nothing multi-core can be said.
5. A plan-conformant S2 (25 %/10 ms, 60 s, accounting agreement).

## 11. Reproduction (host only)

```
# statistics and grid test from the frozen logs
python3 -I post_validation_analysis_20261209_201957/analyze_s1_s2_events.py   three_run_evidence_20261209_234906 <out>
python3 -I post_validation_analysis_20261209_201957/analyze_grid_prediction.py three_run_evidence_20261209_234906 <out>
# model (WSL / Linux, gcc): make sim      and the invariants:  make test   (runs sim_enforcement --selftest)
```

Outputs of these runs are kept next to the scripts: `10_event_statistics.txt`, `11_grid_prediction.txt`, `20_sim_enforcement_output.txt`.
