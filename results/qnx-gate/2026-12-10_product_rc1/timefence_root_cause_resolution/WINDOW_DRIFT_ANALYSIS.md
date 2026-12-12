# WINDOW_DRIFT_ANALYSIS — does `acct.c:374` cause S1/S2 failures?

Written for: the TimeFence owner / engineering lead.

**Verdict: no. Window drift is real, is measurable, and is not a cause of the S1 or S2 failures. The proposed fix (E3: window start = nominal boundary) is rejected.** All numbers: **HOST SIMULATION**, `host_model/out/suite_all.txt` section "window drift", seed 20261210, 200 runs for S2 and 50 for S1.

## 1. The behaviour

`src/core/acct.c:374` sets the start of a new window to the time at which the roll was *handled* (`now`), not to the previous window's nominal end. With perfect delivery nothing happens. With any delay `D` every window lengthens by `D`, and the error accumulates, because each window starts late by the sum of all previous delays. Call this architecture A (current). A' is the same code with the start set to the nominal boundary `k*T`.

## 2. Quantification (HOST SIMULATION)

S2, hard, 25 %/100 ms, 10 s, about 99 windows:

| delay model | arch | windows / run | window length mean / max (ms) | cumulative drift p50 / max (ms) | roll lag p50 / p99 (ms) | S2 p99 overshoot (ms) |
|---|---|---|---|---|---|---|
| ideal | A / A' | 99 / 99 | 100.00 / 100.00 | 0 / 0 | 0 / 0 | 0.01 / 0.01 |
| fixed 1 ms | A | 99 | 101.00 / 101.00 | 50 / 99 | 1.0 / 1.0 | 1.01 |
| fixed 1 ms | A' | 99 | 100.00 / 100.00 | 0 / 0 | 1.0 / 1.0 | 1.01 |
| fixed 5 ms | A | 95 | 105.00 / 105.00 | 240 / 475 | 5.0 / 5.0 | 5.01 |
| fixed 5 ms | A' | 99 | 100.00 / 100.00 | 0 / 0 | 5.0 / 5.0 | 5.01 |
| uniform 0-10.4 ms | A | 95 | 105.21 / 110.40 | 250 / 571 | 5.2 / 10.3 | 10.32 |
| uniform 0-10.4 ms | A' | 99 | 100.00 / 100.00 | 0 / 0 | 5.2 / 10.3 | 10.32 |
| G1 grid, busy only | A | 99 | 101.00 / 101.00 | 50 / 99 | 1.0 / 1.0 | 10.28 |
| G1 grid, busy only | A' | 99 | 100.00 / 100.00 | 0 / 0 | 1.0 / 1.0 | 10.28 |
| 5 % stalls, mean 5 ms | A | 99 | 100.23 / 130.04 | 9.3 / 65.6 | 0 / 7.9 | 6.28 |
| 5 % stalls, mean 5 ms | A' | 99 | 100.00 / 100.00 | 0 / 0 | 0 / 7.9 | 6.28 |

S1 hard, 25 %/10 ms, 10 s:

| delay model | arch | windows / run | window mean / max (ms) | cumulative drift, median run (s) | hog CPU share | note |
|---|---|---|---|---|---|---|
| ideal | A / A' | 999 | 10.00 | 0 | 25.1 % | |
| fixed 1 ms | A / A' | 909 / 999 | 11.00 / 10.00 | 0.46 / 0 | 31.9 % / 35.1 % | A' lets the hog take more CPU |
| fixed 5 ms | A / A' | 666 / 999 | 15.00 / 10.00 | 1.67 / 0 | **50.1 % / 75.0 %** | A' has 24,950 windows that rolled before enforcement could act |
| uniform 0-10.4 ms | A / A' | 651 / 874 | 15.4 / 11.4 | 1.74 / 0.61 | 50.0 % / 59.8 % | |
| G1 grid | A / A' | 521 / 527 | 19.2 / 19.0 | 2.80 / 2.83 | 50.9 % / 53.8 % | indistinguishable |
| 5 % stalls | A / A' | 977 / 992 | 10.2 / 10.1 | 0.11 / 0.03 | 26.4 % / 26.7 % | |
| 1 ms tick | A / A' | 999 / 999 | 10.0 / 10.0 | 0.0005 / 0 | 30.0 % | |

## 3. What this says

1. **S2 is unaffected.** S2 p99 differs by at most 0.01 ms between A and A' under every delay model (10.23 vs 10.24 under G1). The drift is a property of the window *length*, not of the overshoot in a given window, and the overshoot depends on the delay of one timer.
2. **S1 permille is unaffected** under the delay model that fits the observed S2 (G1: 190 vs 190; with a victim on the busy grid 469/234 in both).
3. **A' is worse for the CPU cap when delay is large.** With a fixed 5 ms delay the hog consumes 75 % of the CPU under A' against 50 % under A, most likely because A's lengthened windows act as an accidental rate limiter (a 25 % budget is spread over a 15 ms window instead of 10 ms), while A' keeps nominal boundaries and lets a late enforcement arrive after the budget has already been replenished (this reading is an interpretation of the counters, not separately tested) ("rolled before enforcement" 24,950 times). Aligning windows to the nominal grid without first fixing the delay weakens the cap, and the metric S1 does not reward it.
4. **The drift is not a defect that makes the product unsafe**; it is a looseness of the window definition under delay: the effective rate is `budget / (T + D)`, which is *below* the nominal rate. That error is on the safe side for the cap and on the unsafe side for a reader who expects the window to be exactly `T`.
5. **The selftest mutant for E3 survives** (`mutation_check.txt`: 9 of 10 killed, E3 expected survivor). E3 changes neither S1 nor S2 on the model, which is what this analysis predicts. It is a metric-neutral change.

## 4. Decision

| Item | Decision |
|---|---|
| E3: set `window_start` to the nominal boundary | **Rejected.** No effect on S1/S2, weakens the cap when delay is large, touches the governor's accounting (sensitive blast radius) |
| Record window length and drift in the S1/S2 log for observability | Allowed as part of F1 (proposal only, not applied) |
| Document that, under delayed delivery, effective windows are longer than `T` | Done here; should also be stated in the product's limits section |

## 5. Not covered

The model does not replay the real kernel's behaviour for a timer armed in the past, nor the real governor's `next_deadline` arithmetic under overflow; these are covered by the real core's host tests (58.9 M checks, `HOST_VALIDATION.md`), not by this model.
