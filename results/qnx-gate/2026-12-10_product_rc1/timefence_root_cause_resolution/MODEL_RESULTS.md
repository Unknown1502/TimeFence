# MODEL_RESULTS — HOST SIMULATION results (not QNX measurements)

Everything below is produced by `host_model/tfmodel.c`. **HOST SIMULATION: these are statements about logic under an assumed delivery-delay model. They are not measurements of QNX, VirtualBox or any hardware, and they prove no root cause.**

## 0. Reproduction record

| Item | Value |
|---|---|
| Command | `bash host_model/run_all.sh 200 20261210` (also `host_model/final_run.sh`, which adds the mutation check and hashes) |
| Underlying call | `./build/tfmodel --suite all --runs 200 --seed 20261210` |
| Host / compiler | WSL2 `kinwise-ubuntu`, Linux 6.6.87.2-microsoft-standard-WSL2 x86_64, cc (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0, `-O2 -Wall -Wextra -Werror` |
| Seed / samples | 20261210; 200 runs per S2 scenario (about 19,800 windows, 99 per run, 10 s each); 50 runs per S1 scenario (10 s hog each, about 1000 victim jobs per run); step 10 us |
| Self-test | 20 checks, 0 failures (`out/selftest.txt`) |
| Self-test mutation check | 10 mutants: 9 killed, 1 survived by design (E3 applied to the existing architecture, see `WINDOW_DRIFT_ANALYSIS.md`), 0 invalid, 0 not applied (`out/mutation_check.txt`) |
| Determinism | same seed, same output hash (checked twice: `a9426011...`, `a9426011...`); another seed: different hash (`65df957b...`) |
| SHA-256 | `tfmodel.c` `72bbbee7...f9708`; `out/suite_all.txt` `761fc7bd...a41d1`; `out/selftest.txt` `2833b5a5...bb3b`; `out/mutation_check.txt` `512c2ea6...2791`; `out/target_s1_regime.txt` `c72dc90d...cf5e` (full values in `host_model/out/SHA256SUMS`, `SHA256SUMS_inputs.txt`) |

Statistics use the frozen percentile rule (`i = int(n*p/100 + 0.5)`, clamped to 1..n). The "run-p99" column is the exact frozen S2 statistic of one 99-window run; "pass %" is the fraction of runs whose run-p99 is <= 2 ms. Ideal-timer rows show 0.01 ms, which is one simulation step (10 us), not a real overshoot.

## 1. Cross-validation against the real governor core

| model | S1 adaptive / hard permille, real-sim | model | S2 p50 / p99 us, real-sim | model |
|---|---|---|---|---|
| M0 ideal | 0 / 0 | 0 / 0 | 0 / 0 | 10 / 10 |
| M4 all timers on the 10.38 ms grid | 481 / 481 | 481 / 481 | 6140 / 6140 | 6140 / 6140 |
| M5 busy grid, 1 ms idle wake | 469 / 235 | 469 / 235 | 5150 / 10210 | 5160 / 10280 |
| M6 exact governor, victim on busy grid | 107 / 0 | 107 / 0 | 0 / 0 | 10 / 10 |

## 2. S1 and S2 against a delivery delay (architecture A, the existing design)

S2 (hard, 25 %/100 ms), pooled over 200 runs:

| delay model | mean | p50 | p90 | p95 | p99 | max (ms) | runs passing S2 |
|---|---|---|---|---|---|---|---|
| 0 | 0.01 | 0.01 | 0.01 | 0.01 | 0.01 | 0.01 | 100 % |
| fixed 100 us | 0.11 | 0.11 | 0.11 | 0.11 | 0.11 | 0.11 | 100 % |
| fixed 500 us | 0.51 | 0.51 | 0.51 | 0.51 | 0.51 | 0.51 | 100 % |
| fixed 1 ms | 1.01 | 1.01 | 1.01 | 1.01 | 1.01 | 1.01 | 100 % |
| fixed 2 ms | 2.01 | 2.01 | 2.01 | 2.01 | 2.01 | 2.01 | 0 % (limit 2.00; the 10 us step decides this boundary case) |
| fixed 5 ms | 5.01 | 5.01 | 5.01 | 5.01 | 5.01 | 5.01 | 0 % |
| fixed 10 ms | 10.01 | 10.01 | 10.01 | 10.01 | 10.01 | 10.01 | 0 % |
| i.i.d. uniform 0..10.4 ms | 5.18 | 5.12 | 9.36 | 9.90 | 10.31 | 10.41 | 0 % |
| grid 10.38 ms, all timers | 6.13 | 6.14 | 6.16 | 6.16 | 6.17 | 10.25 | 0 % |
| **grid 10.38 ms busy only, idle +1 ms ("G1")** | **5.20** | **5.20** | **9.35** | **9.87** | **10.30** | **10.41** | **0 %** |
| host stalls p=0.05, mean 5 ms | 0.23 | 0.01 | 0.01 | 0.01 | 7.24 | 33.02 | 17 % |
| 1 ms tick quantisation | 1.00 | 1.00 | 1.00 | 1.00 | 1.00 | 1.01 | 100 % |

Target, three runs, frozen: p50 5.29-5.59 ms, p99 9.56-10.26 ms, max 9.8-16.2 ms. **G1 reproduces the S2 statistics** (p50 5.20, p99 10.30); its maximum (10.41) is below the observed maximum (16.2), which needs an additional stall component (the `host stalls` row shows the shape).

S1 (25 %/10 ms) against a governor-timer delay, victim wake-ups ideal, 50 runs each. Adaptive and hard give the same permille in this isolation:

| governor-timer delay | S1 miss permille | pass |
|---|---|---|
| 0 to fixed 5 ms | 0 | yes |
| fixed 6 ms / 7 ms / 8 ms | 114 / 160 / 218 | no |
| fixed 10 ms | 230 (adaptive), 264 (hard) | no |
| i.i.d. uniform 0..10.4 ms | 184 (adaptive), 183 (hard) | no |
| grid 10.38 ms (G1 or all timers) | 190 | no |
| host stalls p=0.05 mean 5 ms | 8 (adaptive), 8 (hard) median; 62-64 % of runs pass | marginal |
| 1 ms tick | 0 | yes |

The cliff between 5 ms and 6 ms is the predicted `T_v - C_v - B = 5.5 ms` (`MATHEMATICAL_MODEL.md` section 2).

## 3. Architecture comparison, S2 (hard 25 %/100 ms), delay model G1

| architecture | p50 | p95 | p99 | max (ms) | runs passing S2 | mean / p99 undershoot (ms) | early beyond tick | note |
|---|---|---|---|---|---|---|---|---|
| A existing, ideal timers (control) | 0.01 | 0.01 | 0.01 | 0.01 | 100 % | 0 / 0 | 0 % | control |
| A existing, G1 | 5.20 | 9.87 | 10.30 | 10.41 | 0 % | 0 / 0 | 0 % | = the failure |
| A' absolute windows, G1 | 5.20 | 9.88 | 10.29 | 10.41 | 0 % | 0 / 0 | 0 % | no effect on S2 |
| B high-resolution timers, G1 | 5.20 | 9.87 | 10.30 | 10.41 | 0 % | 0 / 0 | 0 % | identical to A: the delay is not quantisation |
| C poll 1 ms, woken by a delayed timer | 4.29 | 8.55 | 8.75 | 9.33 | 0 % | 0.03 / 0.54 | 0 % | worse than a pulse |
| C poll 1 ms + 1 ms lookahead | 3.88 | 8.14 | 8.34 | 8.41 | 0 % | 0.18 / 1.94 | 8 % | early and still late |
| C spinning poller on a 2nd CPU, 100 us | 0.00 | 0.00 | 0.00 | 0.00 | 100 % | 0.91 / 0.99 | 0 % | needs a second CPU and burns a core; IPI behaviour unknown |
| D1 guard 2 ms | 3.21 | 7.87 | 8.29 | 8.41 | 0 % | 0.19 / 1.88 | 9.5 % | |
| D1 guard 5 ms | 0.21 | 4.89 | 5.29 | 5.41 | 0 % | 1.19 / 4.88 | 38 % | |
| D1 guard 8 ms | 0.00 | 1.88 | 2.29 | 2.41 | 0 % (p99 2.29) | 3.07 / 7.88 | 67 % | |
| D1 guard 10.4 ms | 0.00 | 0.00 | 0.00 | 0.01 | 100 % | **5.20 / 10.28** | **90.5 %** | passes the metric by giving away 21 % of the budget on average |
| D1 self-measured guard (q 0.99, cap 11 ms) | 0.00 | 0.13 | 3.66 | 10.25 | 30 % | 4.66 / 10.04 | 84 % | the adaptive guard is worse than the fixed one |
| **D2 phase-locked, margin 1.5 ms, sigma 50 us** | 1.51 | 1.59 | **1.62** | 10.25 | **100 %** | 0 / 0 | 0 % | **first window of each run is not phase-locked (max 10.25 ms); the rule `i=int(0.99n+0.5)` hides one outlier in 99** |
| D2, sigma 500 us | 1.55 | 2.32 | 2.58 | 10.25 | 84 % | 0 / 0 | 0 % | |
| D2, sigma 2 ms (phase barely known) | 2.69 | 10.04 | 10.38 | 10.42 | 36 % | 0 / 0 | 0 % | |
| D2, margin 0.5 ms, faster idle wake 0.2 ms, sigma 50 us | 0.51 | 0.59 | 0.62 | 10.25 | 100 % | 0 / 0 | 0 % | |
| D2 on a platform with **no** grid (i.i.d. uniform) | 5.16 | 9.86 | 10.29 | 10.39 | 0 % | 0 / 0 | 0 % | degrades to baseline, never worse |

Reading: **no design that waits for a delayed event passes S2** (A, A', B, C-timer). The two that pass do so by different means: the spinning poller removes the delayed event (and needs hardware this guest does not have), D2 predicts it. The disclosed guard passes only by giving the budget away (table row D1 10.4 ms: 90 % of windows are enforced early, mean 5.2 ms of 25 ms unused). The fixed-guard family passes S2 numerically only at G >= q99(D); that is the "numeric pass bought with undershoot" case and is not offered as a fix.

## 4. Architecture comparison, S1 (25 %/10 ms), delay G1 on the governor timers

| architecture / mode | victim wake-ups on the busy grid: S1 p50 (pass) | victim wake-ups ideal: S1 p50 (pass) |
|---|---|---|
| A adaptive | 469 (0 %) | 190 (0 %) |
| A hard | 234 (0 %) | 190 (0 %) |
| A' adaptive / hard | 469 / 234 (0 %) | 190 / 190 (0 %) |
| D1 guard 1.5 ms adaptive / hard | 469 / 234 (0 %) | 190 / 190 (0 %) |
| D1 guard 8 ms hard | 234 (0 %) | 190 (0 %) |
| **D2 phase-locked hard** | **2 (100 %)** | **0 (100 %)** |

Adaptive mode cannot pass S1 under any delayed-delivery model tried, because it keeps the CPU busy (the M6 floor). Hard mode with D2 passes in the model because the hog is parked idle and resumed so that exhaustion meets the predicted delivery instant.

## 5. Joint S1 x S2 (delay G1)

| configuration | S1 hard p50/max | S1 adaptive p50/max | S2 p99 (median run) | S2 pass | S1 pass hard / adaptive |
|---|---|---|---|---|---|
| A existing | 190 / 193 | 190 / 193 | 10.23 | 0 % | 0 / 0 % |
| A' absolute windows | 190 / 193 | 190 / 193 | 10.24 | 0 % | 0 / 0 % |
| D1 guard 2 ms | 190 / 193 | 190 / 193 | 8.24 | 0 % | 0 / 0 % |
| D1 guard 8 ms | 190 / 193 | 190 / 193 | 2.23 | 0 % | 0 / 0 % |
| D2 phase-locked | 0 / 1 | 190 / 193 | 1.52 | 100 % | 100 / 0 % |

Interactions: (a) a guard sized for S2 (about 8 ms) exceeds S1's whole budget (2.5 ms): the guard family cannot serve both criteria with one setting; (b) S1 and S2 fail for the same reason (delivery delay) but with different tolerances (5.5 ms vs about 2 ms), so fixing S2 by any delay-cutting means fixes S1 hard mode too, never the reverse; (c) adaptive S1 has its own floor and is not reachable on a delayed platform.

## 6. Which delay model explains the frozen data? (mechanism selection, **unresolved**)

Frozen S1 logs, all six runs (`out/target_s1_regime.txt`): 756-770 windows per 10 s; **65.8-69.9 % of windows contain no PULSE and no ENFORCE**, 30-34 % contain one; mean consumed per window 9.4-9.7 ms against a 2.5 ms budget; hog CPU share 72-73 %; window interval p50 10.99-11.00 ms, p90 19.5 ms. Adaptive and hard are almost identical. S2 enforces every window (99 of 99, three runs). The independent TimeFence-free probe (`ENV_TIMER_GRANULARITY_NOTES.txt`): `nanosleep(10 ms)` p50 11.1 ms, p90 19.8 ms; `nanosleep(1 ms)` p50 10.3 ms when the CPU is busy.

| model family (S1, 25 %/10 ms; model values are medians over runs) | miss permille | windows with ENFORCE | windows without PULSE | CPU share | interval p50 / p90 ms |
|---|---|---|---|---|---|
| **frozen target (6 runs)** | **881-904** | **30-34 %** | **66-70 %** | **72-73 %** | **11.0 / 19.5** |
| every timer on the absolute busy grid (M5 family, `rearm=grid`) | 234-469 | 100 % | 0 % | 51-82 % | 20.8 / 20.8 |
| same, past-due deadline fires at once (`rearm=immediate`) | 902-904 | 100 % | 0 % | 99.5-99.8 % | 10.4 / 10.4 |
| CPU timers on the busy grid, monotonic timers tick-late | 409-647 | 72-78 % | 7-28 % | 67-82 % | 10.0 / 10.0 |
| **CPU timers on the busy grid, monotonic timers on an arm-relative grid, `rearm=grid`, stale pulse cancelled** | **924 / 902-903** | 0.7 % | 99.3 % | 99.4 % | 10.4 / 10.4 |
| same, `rearm=immediate`, stale pulse cancelled (hard / adaptive) | 902-925 | 40-42 % / 87 % | 58-60 % / 13 % | 99.6-99.9 % | 10.4 / 10.4 |
| same, stale pulse delivered, `rearm=grid` (hard / adaptive) | 506-633 / 566-588 | 53-57 % / 63 % | 32-35 % / 37 % | 65 % / 82 % | 11.0-20.7 / 20.8 |

Reading, with the limits of what was done: 18 combinations of delay family and kernel-semantics switches were tried and the families were chosen after seeing the data, so a "best fit" is a hypothesis, not a finding. What survives is robust to that:

1. **The absolute-grid family (the model the earlier analysis used) cannot reproduce S1.** It never produces the missing-pulse windows and gives 234-469 permille in the grid case.
2. **Only families in which the budget pulses are mostly lost reproduce S1 about 900 in both modes.** The arm-relative family reproduces the S1 level (900-925), the `nanosleep(1 ms) = 10.3 ms` observation and an S2-compatible CPU-timer delay, but gets the share of enforced windows wrong (0.7-43 % vs the observed 30-34 %) and the interval distribution (10.4 vs 11.0 / 19.5).
3. **No tested model reproduces all frozen numbers at once.** The delay mechanism that governs S1 is therefore *not* established, and the claim "S1 fails because enforcement is late" must be replaced by "S1 fails because enforcement is mostly absent in this regime, and this model does not yet say why".

## 7. Drift, starvation and latency tables

See `WINDOW_DRIFT_ANALYSIS.md` (window drift, A vs A'), `LATENCY_BUDGET.md` (stage decomposition, dispatch starvation). Starvation summary: ideal delivery plus a 10 % chance of a U[0,2 ms] dispatch delay gives S2 p99 1.80 ms and 100 % of runs passing; p=0.5 U[0,2 ms] gives 96.5 %; p=1.0 U[0,5 ms] fails (p99 4.96). Dispatch starvation of up to about 2 ms is tolerable; it cannot produce a 10 ms tail unless a higher-priority thread runs for about 10 ms, which nothing in the S2 workload does.
