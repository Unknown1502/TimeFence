# Feasibility gate

The full governor is **not** built until this gate passes or a fallback is chosen from
real results. The acceptance criteria below were fixed on 2026-12-08, **before** any spike
ran, so they cannot be tuned to fit the data.

## Current status: NOT RUN — blocked

> **2026-12-09 update:** the spikes have now run on a real QNX 8.0 guest (VirtualBox, NEM backend, 1 vCPU). Results and caveats: [GATE_RESULT.md](GATE_RESULT.md) and `results/qnx-gate/2026-12-09_win_vbox_run1/`. The table below is the original 2026-12-08 text and is not updated row by row; no criterion changed.

No QNX SDP / `qcc` on this machine (see [ENVIRONMENT.md](ENVIRONMENT.md)). The spike sources
in `tests/spike/` are written against the documented 8.0 APIs ([QNX_API_MATRIX.md](QNX_API_MATRIX.md))
but **have never been compiled or executed**.

| Capability | Spike | Result | Evidence |
|---|---|---|---|
| Process CPU clock (read another process) | A `spike_governor` | **NOT RUN** | — |
| CPU-time timer on another process's clock | B `spike_timer` | **NOT RUN** | — |
| Pulse delivery from that timer | B `spike_timer` | **NOT RUN** | — |
| Thread enumeration (`DCMD_PROC_TIDSTATUS`) | C `spike_sched` | **NOT RUN** | — |
| Cross-process `SchedSet` + independent verification | C `spike_sched` | **NOT RUN** | — |
| Process create/death notifications | D `spike_notify` | **NOT RUN** | — |

When run, each row gets PASS/FAIL plus the path of the raw log under `results/qnx-gate/`.
Failed runs are kept, never deleted.

> **Phase-2 note (2026-12-08), no criterion changed:** the evidence folder is `results/qnx-gate/` (earlier text said `results/gate/`).
> Status as of Phase 2 is recorded in [GATE_RESULT.md](GATE_RESULT.md): **BLOCKED — QNX execution evidence unavailable**.
> A proposed additive baseline (Spike E) is described in [READINESS_DECISION.md](READINESS_DECISION.md); it is not part of this gate.

> **Phase-3 note (2026-12-08), no criterion or threshold changed:** the desk review of the spike sources found three places where a spike was *weaker* than the criteria above, so it could have printed
> PASS for a result the criteria reject. All three were fixed before any run, so the code enforces the criteria as written (for A2 the approved reading is the A2 freeze below):
> **A2** only required non-decreasing readings (a stuck clock would pass). It was first tightened on 2026-12-08 with an *interim* reading that evaluated the CPU window on a measured span of "at least 0.9 s"
> (default 10 samples x 100 ms). **That interim reading was withdrawn the same day** (a 0.9 s span is not "over 1 s wall"); it is kept only as history in [DEVELOPMENT_LOG.md](DEVELOPMENT_LOG.md). The approved,
> frozen semantics are in the **A2 freeze** note below.
> **C1** only required "at least one tid"; it now requires exactly N + 1 tids, so `spike_sched` takes a required `--threads N`.
> **B2** compared arrivals with the trial count, so `--trials 3` with 3/3 would print PASS; it now requires all of at least 20 trials ("20/20"). The default and the documented command already use 20.
> Decision logic lives in `tests/spike/spike_criteria.h` and is host-tested (`tests/host/test_spike_criteria.c`, 133 checks; 37 mutants of the header: 35 killed, 2 documented equivalent, 0 survived; run by `scripts/validate_host.sh`, see DEVELOPMENT_LOG and TEST_PLAN). Regression tests prove: a 900 ms span fails; exactly 1,000 ms fails; more than 1,000 ms passes; a short, truncated or interrupted run, a failed read (including in the first sample) or a stuck clock cannot report PASS. B1, B3-B5, C2-C3 and D1-D3 were read against the criteria and need no change. These are host tests of decision logic only: nothing here was compiled with `qcc` or run on QNX.

> **A2 freeze (2026-12-09), approved by the user and recorded BEFORE any QNX execution.** This freezes the *interpretation* of A2; it is not a measurement and not QNX validation.
> Definitions: **T** = measured `CLOCK_MONOTONIC` elapsed time from the first to the last sample (ns); **C** = CPU-time delta of the target's CPU clock over the same two samples (ns);
> **tick** = the actual resolution of that CPU-time clock, from `clock_getres()` on the clock id returned by `clock_getcpuclockid` (not the resolution of `CLOCK_MONOTONIC`).
> A2 passes only when **all** of these hold: (1) `T > 1,000,000,000 ns` (strict; exactly 1 s fails); (2) `C >= 0.8 x T`, evaluated as the integer comparison `5*C >= 4*T`; (3) `C <= T + tick`;
> (4) at least 2 samples exist; (5) every required clock read, and the `clock_getres` call, succeeds with a positive resolution; (6) neither clock moves backwards; (7) the run is complete
> (the number of recorded samples equals the number configured). All arithmetic is overflow-safe integer arithmetic (inputs above about 1.15e18 ns are refused); no floating point is in the verdict.
> **Meaning of the CPU thresholds:** they express **80-100 % utilisation of the measured wall span, with one CPU-clock tick of upper tolerance**. They are *not* the absolute limits "0.8 s" and "1.0 s + 1 tick";
> those absolute numbers were written for a window of exactly 1 s, which cannot be sampled exactly and, for a sampled span above 1 s, would reject a correct 1-thread hog.
> **Sampling:** default 12 samples, 100 ms apart (11 intervals, about 1.1 s), no sleep after the last sample, at most 1000 samples, every wall and CPU reading recorded and printed as `CSV,spike_governor,...`.
> `--samples 10` (about 0.9 s) and `--samples 11` (about 1.0 s) print FAIL by design; no PASS is ever printed when the measured span is 1 s or less, whatever sample count was requested.
> Original wording of this criterion as first written on 2026-12-08, kept for the record: *"A2: 10 readings 100 ms apart are non-decreasing. With a 1-thread hog on an otherwise idle target, the CPU delta over 1 s wall is >= 0.8 s and <= 1.0 s + 1 tick."*
> Implementation: `sp_a2_tick_ns`, `sp_a2_window_ok`, `sp_a2_run_ok` in `tests/spike/spike_criteria.h`, used by `tests/spike/spike_governor.c`; tests in `tests/host/test_spike_criteria.c`.
> **Open risk (T27):** whether QNX 8.0 `clock_getres()` returns success and a positive resolution for a per-process CPU-time clock is not documented in what was read. If it does not, A2 prints FAIL with the `clock_getres` return code and errno; that result is reported as-is, and the criterion is not relaxed to rescue it.

## How to run (once the SDP and a QEMU target exist)

```sh
source ~/qnx800/qnxsdp-env.sh
scripts/build_qnx.sh                      # builds build/qnx/x86_64/spike_*
TF_TARGET=root@<qemu-ip> scripts/deploy_qemu.sh build/qnx/x86_64/spike_*
# on target:
./spike_hog --threads 2 --seconds 30 &    # prints its pid
./spike_governor <pid>                    # Spike A
./spike_timer <pid> --trials 20 --budget-ms 20   # Spike B
./spike_sched <pid> --threads 2           # Spike C (run as root, then as a non-root uid); --threads must equal the hog's N
./spike_notify                            # Spike D
```

Each program prints `RESULT <name> PASS|FAIL <reason>` lines and CSV rows prefixed `CSV,`.
Record the QNX build (`uname -a`), the `clock_getres` ticks (CLOCK_MONOTONIC and the target CPU-time clock), QEMU command line and CPU count with every run.

## Acceptance criteria (fixed in advance)

**Spike A: process CPU clock**
- A1: `clock_getcpuclockid(hog_pid)` returns 0 when called from another process.
- A2 (frozen 2026-12-09, see the A2 freeze note above): 12 readings 100 ms apart (default) with a 1-thread hog on an otherwise idle target. With T = measured wall span first-to-last sample and C = CPU-clock delta over the same samples: `T > 1,000,000,000 ns`, `5*C >= 4*T` (80-100 % of the span), `C <= T + tick` (tick = resolution of the CPU-time clock); all reads succeed, neither clock goes backwards, the run is complete.
- A3: an invalid pid gives a nonzero return. The code is recorded (expected: `ESRCH`).
- A4: reading the clock after the hog exits fails. The code is recorded.

**Spike B: CPU-time timer + pulse**
- B1: `timer_create(hog_clock, SIGEV_PULSE→own channel)` returns 0 from a different process.
- B2: the budget pulse arrives within a 5 s watchdog in **20/20** trials (budget 20 ms, 1-thread hog).
- B3: a second `timer_create` on the same clock fails with `EAGAIN`.
- B4: after `timer_delete`, `timer_create` on that clock succeeds again.
- B5: a timer disarmed (`it_value = 0`) before expiry delivers **no** pulse while the hog uses ≥ 2× the old budget.
- B6 (recorded, not pass/fail): overshoot. Overshoot = CPU time read at pulse receipt − (CPU at arm + budget). Recorded for relative and `TIMER_ABSTIME` arming, with p50/p99/max, and pulse latency in `CLOCK_MONOTONIC`.

**Spike C: threads + priority**
- C1: enumeration finds exactly `threads + 1` tids for `spike_hog --threads N`.
- C2: `SchedSet(pid, tid, policy, prio=1)` succeeds on each hog thread when run as root.
  - Verification must be independent: `SchedGet` and `procfs_status.real_priority` both report 1.
- C3: restoring the original policy and priority is verified the same way.
- C4: when run as a non-root uid with no extra abilities, the error code is recorded (expected `EPERM`). This documents least privilege.

**Spike D: process notifications**
- D1: `MsgRegisterEvent(&ev, SYSMGR_COID)` and `procmgr_event_notify_add` succeed for both CREATE and DEATH.
- D2: spawning a child produces a CREATE pulse and a DEATH pulse carrying that child's pid.
- D3: after `procmgr_event_notify_delete`, a second child produces no pulse within 1 s.

## Decision rules

These rules were fixed before any spike ran.

| Outcome | Path |
|---|---|
| A, B, C pass | Planned architecture: event-driven governor, CPU-time timers, adaptive (priority) enforcement |
| A passes, B fails | **Polling fallback**: a `CLOCK_MONOTONIC` periodic pulse to self. Every member's CPU clock is read each period. The overshoot bound becomes threads × period. |
| C fails (no cross-process `SchedSet`) | Enforcement only via **hard mode** (`SIGSTOP`/`SIGCONT`), and only for workloads explicitly opted in. Otherwise NO-GO for enforcement. |
| D fails | Membership only via `tf run` (spawn → register → release). No automatic child tracking. Documented as a limitation. |
| A fails, or (B and polling fail) and C fails | **NO-GO**: report honestly and stop building the governor |
