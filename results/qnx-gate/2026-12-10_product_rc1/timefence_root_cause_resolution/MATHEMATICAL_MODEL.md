# MATHEMATICAL_MODEL — what S1 and S2 demand, and what the model assumes

Status: HOST ANALYSIS. Nothing here is a QNX measurement. Companion files: `MODEL_RESULTS.md` (numbers), `LATENCY_BUDGET.md`, `WINDOW_DRIFT_ANALYSIS.md`, `host_model/tfmodel.c` (the executable form of this document).
Frozen criteria are untouched: S1 victim miss <= 10 permille at 25 %/10 ms; S2 p99 overshoot <= 2 ms (hard, 25 %/100 ms, hog alone, percentile rule `i = int(n*p/100 + 0.5)`, overshoot = `max(WINDOW.a - WINDOW.b, 0)`).

## 1. Notation

| Symbol | Meaning | Value in the frozen tests |
|---|---|---|
| B | CPU budget per window = `window * ncpu * bp / 10000` | S1 2.5 ms, S2 25 ms |
| W | nominal window | S1 10 ms, S2 100 ms |
| tick | enforcement epsilon, `tf_budget_should_enforce` fires at `remaining <= tick` | 1 ms |
| T_v, C_v | victim period / work (tf_periodic) | 10 ms / 2 ms |
| D | delivery delay of one timer event (expiry -> governor can run) | **unknown, platform-dependent; this is the whole problem** |
| L | governor processing + effect time | measured 8 us (hard), 47 us (adaptive), `ENGINEERING_AUDIT.md` |
| O | per-window overshoot = consumed at roll - B, clamped at 0 | S2 metric |

## 2. What the criteria physically demand (real-time theory)

**S2 (one-sided detection latency).** In hard mode the hog is the only runnable thread, so CPU time equals wall time while it runs. Budget exhaustion is at a known instant t_x. A reactive governor learns of it at t_x + D (+L) and stops the hog then, so

    O = max(D + L - e, 0)          e = how early the timer was armed (0 in the shipped design; `tick` only changes the enforce threshold)

S2 passes iff the 99th percentile of O (over about 99 windows, rule above) is <= 2 ms, i.e. `q99(D) + L <= 2 ms`. This is a statement about the delivery path, not about governor logic.

**S1 (response-time analysis).** The hog (prio 30) outranks the victim (prio 20), so in fixed-priority response-time analysis the hog is an interferer for as long as it is runnable and undemoted. A burst can start right when the victim is released and lasts at most B + D (+L) before the governor reacts. The victim's worst-case response is

    R_v <= C_v + (B + D + L)         miss iff R_v > T_v

so a zero-miss guarantee needs `D <= T_v - C_v - B - L = 10 - 2 - 2.5 = 5.5 ms`. The host model confirms the cliff: fixed D = 5 ms gives 0 permille, 6 ms gives 114, 7 ms gives 160, 8 ms gives 218 (`MODEL_RESULTS.md` table 2). Note that S1's tolerance (5.5 ms) is looser than S2's (about 2 ms); S2 is the binding constraint for a reactive design.

**Who controls what.** The application controls B, W, L, the priority layout and which timer type is armed. The kernel/hypervisor/hardware control D. D is outside the governor's authority; the governor can only be built to tolerate, predict or avoid it.

## 3. Consequences (derived, then checked in the model)

1. **A reactive design cannot beat its delivery distribution.** If D is exogenous and unpredictable with distribution F, the signed enforcement error `e = D + L` has the spread of D. Shifting the timer earlier by a guard G moves the mean, not the spread: `p99(O) = max(q99(D) - G, 0)` while `E[undershoot] = E[max(G - D, 0)]`.
   For D ~ U[0, Dm]: `q99 = 0.99 Dm`, and the guard needed for p99 <= 2 ms is `G = 0.99 Dm - 2 ms`; the mean budget given away is `G^2 / (2 Dm)`. With Dm = 10.4 ms: G = 8.3 ms, mean under-use 3.3 ms of a 25 ms budget (13 %), p99 under-use about 8 ms (about a third of the budget). The model reproduces this (`tfmodel --selftest` T7 asserts the analytic mean undershoot within 0.25 ms; G = 8 ms gives p99 2.29 ms, mean under-use 3.07 ms vs analytic 3.08 ms).
   A guard therefore changes S2 from "late" to "early" with a disclosed cost. It does not produce a deterministic cap. It is rejected as a way to claim S2 (it is exactly what the task forbids: a numeric pass bought with invisible undershoot, because the frozen metric clamps negative overshoot to 0).
2. **Structure in D is the only free lunch, and only if it exists.** If D is a deterministic function of a learnable phase (the 10.38 ms grid hypothesis), a design can choose the instant at which the hog resumes so that budget exhaustion meets a predicted delivery instant (phase-locked arming, "D2"). Then the error is set by the phase-prediction error, not by the grid period. Cost: none in hard mode as long as `resume_delay + B <= W - roll_lag`, because the window length is fixed. Risk: it only works while the grid hypothesis is true and stable; on a platform without a grid it degrades to the baseline (model: "phase-locked on a NON-grid platform" p99 10.29 ms) and cannot fail worse than the baseline.
3. **Polling does not help while the poller itself is woken by a delayed timer.** A poller's detection time is `poll period + D`; with a lookahead it enforces early (undershoot) instead. Only a poller that is not woken by the delayed mechanism (a spinning poller on another CPU) removes D, at the price of a whole core and a different dependency (inter-processor interrupt delivery), and it is impossible on a 1-vCPU guest.
4. **Adaptive mode has a victim-wake floor.** Adaptive enforcement demotes but does not stop the hog, so the CPU stays busy and the victim's own `clock_nanosleep` wake-ups ride the same delayed delivery as every busy-CPU timer. The model's M6 (exact governor timers, victim on the busy grid) leaves a 107 permille S1 floor in adaptive mode and 0 in hard mode (hard mode idles the CPU). This is a property of the platform plus the mode, independent of governor logic (reproduced from `tests/host/sim_enforcement.c`, validated in `HOST_VALIDATION.md`).
5. **Pulse liveness depends on D versus the window.** The CPU timer is re-armed at every window roll. If D can exceed the window (S1: W about 10-11 ms, D up to about 10-20 ms), a pulse that has expired but not yet been delivered can be cancelled by the next re-arm, and the window is never enforced. The frozen S1 event logs show exactly that signature: **about two thirds of the windows contain no PULSE at all** (`host_model/out/target_s1_regime.txt`). Whether the kernel really discards such a pulse is an unverified kernel semantic (experiment E1 in `EXPERIMENT_MATRIX.md`).

## 4. The simulation framework (`host_model/tfmodel.c`)

Time-stepped, dt = 10 us, deterministic (splitmix64, seeded). One CPU, a hog partition (prio 30), an optional victim (prio 20, 2 ms / 10 ms, miss when `done - release > 10 ms`, permille by integer division), a governor (prio 40) with these decisions copied from `src/core/governor.c` and `src/core/acct.c`:

- on budget pulse: observe consumed, enforce if `remaining <= tick`, else re-arm `rel = max(remaining, tick)`;
- on deadline timer: record WINDOW (overshoot = consumed - B, clamped), restore, `window_start = handling time` (acct.c:374), re-evaluate, re-arm the CPU timer;
- the absolute deadline timer is re-armed after **every** governor entry (`timefenced.c rearm_deadline`);
- hard mode stops the hog, adaptive mode demotes it to priority 1; governor events are serialised (single dispatch thread).

Delivery models (what the platform may do to each timer): `ZERO` (ideal), `FIXED d`, `UNIFORM [0,d]` i.i.d., `GRID P` (absolute grid, optional jitter, optionally busy-only with a fixed idle wake), `RELGRID P` (grid anchored at the arm time), `STALL` (random host stalls). Delays apply separately to CPU-time pulses, monotonic timers and the victim's wake-ups. A separate dispatch-starvation layer delays the governor's start by U[0, Lb] with probability q.

Architectures: A (existing), A' (absolute window boundaries), B (high-resolution timers = A with the quantisation component removed), C (CPU-clock polling, wake-up timer or spinning poller on a second CPU), D1 (disclosed guard band, fixed or self-measured quantile), D2 (phase-locked arming), plus E (dispatch starvation, as a delay layer). Outputs per window: overshoot, undershoot, early enforcement, enforcement latency, window length, drift, roll lag; per run: S1 permille, utilisation, governor CPU %, wake-ups.

Calibration and validation are in `HOST_VALIDATION.md`: the abstract model reproduces the real, unmodified governor core (`tests/host/sim_enforcement.c`) on every scenario it has (M0, M4, M5, M6; S1 adaptive/hard medians over 8 phases and S2 p50/p99) exactly on the S1 medians and to within 70 us (0.7 %) on the S2 percentiles (M5: p50 5160 vs 5150 us, p99 10280 vs 10210 us; the 10 us offset in M0/M6 is one simulation step), and the per-phase S1 vectors match (adaptive `904 469 469 469 905 469 469 469` in both).

## 5. What the model does **not** represent

Interrupt controller behaviour, hypervisor internals, QNX scheduler details beyond strict priority, round-robin slicing, the adaptive leak scan, multi-CPU, cache effects, governor CPU cost beyond the fixed L, and the real distribution of D (it is assumed, not measured per event). The kernel semantics of re-arming an expired-but-undelivered timer and of arming an absolute time in the past are modelled as switches (`stale_delivered`, `rearm_immediate`) because they are **not known**. A model that is consistent with the frozen data is not thereby true: several delay families fit different subsets of the data and none fits all of it (`MODEL_RESULTS.md` section 6).
