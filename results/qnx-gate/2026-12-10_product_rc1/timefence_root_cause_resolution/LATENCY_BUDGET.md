# LATENCY_BUDGET — the enforcement chain in ten stages

Written for: the TimeFence owner / engineering lead.

Status of the numbers: the "model" column is **HOST SIMULATION** (`host_model/tfmodel.c`, delay model G1: absolute 10.38 ms grid, busy-only, idle wake +1 ms; S2 hard 25 %/100 ms). The "target evidence" column is only what the frozen target logs actually measured. **No stage between 2 and 4 has ever been measured separately on the target**; only their sum is observable.

## 1. Stage table

| # | Event (timestamp) | Subsystem | Expected | Target-measured today? | Jitter source | Instrumentation that would measure it |
|---|---|---|---|---|---|---|
| 1 | Hog thread consumes the last nanosecond of window budget | Application CPU | exact (by definition) | n/a | none | derived from `ClockCycles` and the CPU clock at stage 4 |
| 2 | Kernel decides the CPU-time timer has expired | QNX kernel, CPU-time clock, tickless | at a clock-tick or clock-interrupt boundary, <= 1 ms with ClockPeriod 1 ms | **no** | clock tick granularity; when ticks are suppressed while a thread is running | probe that reads the CPU clock inside the pulse handler and compares with the timer expiry |
| 3 | Timer interrupt asserted by the (virtual) timer hardware | Hypervisor / virtual LAPIC timer | immediate | **no** | VirtualBox NEM/WHP: a vCPU executing without VM exits is not interrupted until the host timer or an exit fires (candidate, VBox #1003); unproven | none inside the guest: needs the 2b probe (a loop with forced exits) or a native / KVM comparison |
| 4 | Guest kernel runs the timer ISR and queues the SIGEV_PULSE | QNX kernel interrupt path | microseconds | **no** | interrupt masking, guest tick coalescing | pulse timestamp minus expiry timestamp |
| 5 | Pulse is placed on the governor channel | QNX IPC | microseconds | no | none significant | trace events (`tracelogger`, not approved) |
| 6 | Governor thread (prio 40) is made ready and dispatched | QNX scheduler | immediate on one CPU if the hog is at lower priority | **no** | a higher-priority thread; scheduler quantum on a 1 ms clock | `MsgReceivePulse` return time versus pulse send time |
| 7 | `evaluate()` reads accounting and decides | TimeFence governor | 8 us mean, 47 us max (host harness, real code) | partly (governor time is logged in S1 runs) | cache, page faults | existing governor timing; F1 observability patch |
| 8 | Enforcement call issued (`SIGSTOP`/`kill` in hard mode, `SchedSet` to prio 1 in adaptive mode) | QNX kernel | microseconds | no | none | stage 8-9 timestamps |
| 9 | Hog thread stops consuming CPU (S2 `WINDOW.b`) | QNX scheduler | immediate | derived: `WINDOW.b` is measured | none | derived |
| 10 | Test harness records the overshoot | Harness | n/a | yes: S2 `overshoot = max(WINDOW.a - WINDOW.b, 0)` | harness's own clock reads | existing |

Reading order: the observable S2 overshoot is the interval from stage 1 to stage 9. The frozen S2 logs give that sum (p50 5.29-5.59 ms, p99 9.56-10.26 ms, max 9.8-16.2 ms). Nothing in the logs says in which of stages 2-6 the time is spent.

## 2. What the model says about the split (HOST SIMULATION)

| Component | mean | p50 | p99 | max | note |
|---|---|---|---|---|---|
| Stage 2 to 4, timer delivery (G1) | 5.19 ms | 5.18 | 10.28 | 10.40 | by construction: this is the delay model |
| Stage 4 to 6, dispatch, no starvation | 0 | 0 | 0 | 0 | one CPU, governor prio 40 above hog |
| Stage 4 to 6, dispatch, p=0.10 delay U[0,2 ms] | 0.094 | - | 1.78 | 2.00 | what a plausible starvation adds |
| Stage 6 to 9, governor and effect | 8 us | - | - | - | measured in the real governor core (8 us mean, 47 us max) |
| End to end, G1 | 5.20 | 5.19 | 10.29 | 10.41 | = overshoot |
| End to end, ideal timers | 0.008 | 0.008 | 0.008 | 0.008 | one model step plus 8 us |

In the model, **99.9 % of S2 overshoot is stage 2-4**. This is an assumption of the model (the delay was put there), not a finding. What it does show is the budget arithmetic:

| Requirement | Per-stage allowance |
|---|---|
| S2: p99(overshoot) <= 2.0 ms | q99(stage 2 to 4) + q99(stage 4 to 6) + 8 us <= 2.0 ms. Dispatch alone can use up to about 1.8 ms (see starvation row), so timer delivery must be about 0.2-2 ms at p99 to leave dispatch room |
| S1: zero misses (victim 2.5 ms of 10 ms, blocked by the hog at most B) | D + L <= T_v - C_v - B = 5.5 ms (derivation in `MATHEMATICAL_MODEL.md` section 2); model confirms the cliff between 5 ms (0 permille) and 6 ms (114 permille) |
| Observed (target) | stage 2-4 is somewhere around 5 ms median and 10 ms at the tail: about 2.5x over the S2 allowance at the median, 5x at p99 |

## 3. Dispatch starvation cannot explain the failure on its own (HOST SIMULATION)

| Scenario | S2 p99 (ms) | runs passing S2 |
|---|---|---|
| ideal delivery, no starvation | 0.01 | 100 % |
| ideal delivery, 10 % of events delayed U[0, 0.5 ms] | 0.46 | 100 % |
| ideal delivery, 10 % delayed U[0, 2 ms] | 1.80 | 100 % |
| ideal delivery, 50 % delayed U[0, 2 ms] | 1.98 | 96.5 % |
| ideal delivery, every event delayed U[0, 5 ms] | 4.96 | 0 % |
| G1 delivery, 10 % delayed U[0, 2 ms] | 10.39 | 0 % (adds about 0.1 ms to the mean) |

To produce a 10 ms p99 by dispatch alone, a higher-priority thread would have to hold the CPU for about 10 ms in a large fraction of windows. In the S2 workload there is only the hog (below the governor) and the harness. This does not exclude a pathological scheduler behaviour, but it makes delivery-side delay the more economical explanation. **It remains unproven.**

## 4. What is missing to turn this table into evidence

1. Stage 2 and stage 3 separation needs one probe: a CPU-time timer armed at a known CPU time, pulse handler reading `ClockCycles` and the CPU clock, in a busy loop and in a loop that forces VM exits. That is experiment packet E3 in `EXPERIMENT_MATRIX.md` (needs its own approval; none was given).
2. Stages 4-6 need a pulse-send versus receive timestamp pair. F1 in `FIX_PLAN.md` proposes logging it in the governor; it was **not applied**.
3. Stage 7 is already measured on the host with the real core (8 us mean).
