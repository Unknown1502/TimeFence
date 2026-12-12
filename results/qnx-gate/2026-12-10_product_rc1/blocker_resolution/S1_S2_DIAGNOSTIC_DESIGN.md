# S1_S2_DIAGNOSTIC_DESIGN.md

P0: root cause of the S1/S2 failures. This document records the offline source inspection and frozen-evidence analysis. At its original preparation snapshot, the probes were built and host-tested but not executed. Subsequently, one approved AR-3 `cpu-xproc --load spin` run completed on `timefence-qnx` without starting `timefenced`; see `../approved_ar3_cpu_xproc_20261211_1320/AR3_ANALYSIS.md`. The frozen product results remain unchanged:

| | run 1 | run 2 | run 3 | pre-registered limit |
|---|---|---|---|---|
| S1 adaptive miss rate (permille) | 884 | 902 | 904 | <= 10 |
| S1 hard miss rate (permille) | 895 | 881 | 897 | <= 10 |
| S2 p99 overshoot (ms) | 10.26 | 9.66 | 9.56 | <= 2 |

Status: **NOT RELEASE-READY. S1/S2 still fail.** A standalone CPU-time timer reproduces multi-millisecond overrun without TimeFence, so governor re-arming is not required for the delay. Attribution between QNX guest timer service and VirtualBox NEM/Windows Hypervisor Platform scheduling is not fully proven.

---

## 1. What the implementation does (source inspection, read-only)

| Question | Answer | Where |
|---|---|---|
| Which clock creates the budget timer? | The **target process's own CPU-time clock**: `clock_getcpuclockid(pid)` then `timer_create(cid, &ev, ...)`. | `src/qnx/platform_qnx.c` `p_arm_cpu` |
| Who owns the timer? | The governor daemon `timefenced` (one timer per member process, kept in `tfq_ctx_t.timers[]`, released on exit/remove). The kernel allows one timer per CPU-time clock id (timer_create doc), so the design is forced to one per member. | `p_arm_cpu`, `p_release` |
| What does expiry do? | `SIGEV_PULSE` to the daemon's dispatch channel, code `budget_code`, pulse priority = the daemon's priority (default **40**; the hog runs at 30, the periodic task at 20). | `p_arm_cpu` (`SIGEV_PULSE_INIT(..., x->pulse_prio, ...)`); `timefenced.c` `--prio` default 40 |
| Which thread receives it, at what priority? | The daemon's dispatch thread, SCHED_RR 40, channel created with `_NTO_CHF_FIXED_PRIORITY` so that a message or pulse cannot lower it to the sender's priority. | `timefenced.c` around lines 340-350 |
| Periodic or re-armed? | **One-shot, relative, re-armed** by `evaluate()` on every event: `share = remaining / members` (never below one tick) per member. A zero value disarms it. | `governor.c` `evaluate`, `include/timefence/budget.h` `tf_budget_arm_share` |
| What is the window-roll timer? | A separate `CLOCK_MONOTONIC` `TIMER_ABSTIME` deadline for window roll and leak scans. It is not the failing timer. | `timefenced.c`, `governor.c` `roll_part` |
| How is the CPU time captured? | Handler time: after the pulse is received, `observe_all()` reads each member's CPU clock (`clock_gettime(cid)`), then enforcement runs. The `PULSE` event stores that reading in `a`. | `governor.c` `observe_all`, `evaluate`, `enforce_part` |
| What does "lateness/overshoot" measure? | `WINDOW.a - WINDOW.b` = consumed minus budget at the window roll, and `PULSE.a - PULSE.b` = consumed minus budget **at the moment the handler read the clock**. Both are CPU time of the member, not wall time. | `emit(... TF_EV_WINDOW ...)`, `TF_EV_PULSE` |
| Can missed pulses or queueing explain the data? | A pulse is not queued behind other work in the daemon: the handler path takes about 7 us (section 2). The kernel caps timer events at 50 per tick, irrelevant at one timer per member. No pulse was missing in the frozen runs (every budgeted window has its PULSE event). | section 2 |

## 2. What the frozen events already show (read-only analysis, new)

`prepared/analysis/overshoot_decomposition.awk` splits the overshoot of each budgeted window with the governor's own events. Output: `host_validation/overshoot_decomposition_run1.txt` (all three runs, S2 hard and S1 10 ms hard/adaptive; frozen files untouched).

| Scenario (3 runs) | windows with a pulse | pre-pulse overshoot p50 / p95 / p99 / max (ms) | post-pulse overshoot p50 / p99 (us) | pulse to enforce handler p50 / p99 (us) | share of window overshoot accrued before the pulse |
|---|---|---|---|---|---|
| S2 hard 100 ms, run 1 | 99 | 5.59 / 9.54 / 11.42 / 11.42 | 0.85 / 33.4 | 7.7 / 18.5 | 99.96 % |
| S2 hard, run 2 | 99 | 5.44 / 9.30 / 9.79 / 9.79 | 0.79 / 78.3 | 7.4 / 24.9 | 99.95 % |
| S2 hard, run 3 | 99 | 5.29 / 9.30 / 16.22 / 16.22 | 0.79 / 64.0 | 7.3 / 13.4 | 99.94 % |
| S1 hard 10 ms, runs 1/2/3 | 255 / 232 / 264 | p50 6.27 / 6.23 / 6.25, p99 7.46 / 7.69 / 7.45 | 0.74 / 0.68 / 0.66 | 6.7 / 6.7 / 6.5 | 99.77-99.97 % |
| S1 adaptive 10 ms, runs 1/2/3 | 252 / 235 / 244 | p50 6.32 / 6.33 / 6.33, p99 7.48 / 7.40 / 7.50 | p50 0, **p99 9.9-10.1 ms** | 46.7 / 47.0 / 46.9 | 94.6-96.7 % |

What this establishes (evidence in the frozen files, not a hypothesis):

1. **In hard mode, 99.77-99.97 % of the overshoot accrues before the daemon handles the budget pulse (S2: 99.94-99.96 %).** After the pulse is handled, the member consumes about 1 us more CPU before it is stopped. Enforcement itself is not the problem; the pulse arrives late.
2. **The daemon's own path is fast:** about 7 us from the pulse to the end of the enforce handler (p99 under 25 us). The governor code between "pulse received" and "member stopped" cannot explain milliseconds.
3. **The lateness distribution looks like a roughly uniform delay from 0 up to about 10 ms** (S2 pre-pulse p50 5.3-5.6 ms, p95 9.3-9.5 ms), with an occasional second period (max 16.2 ms in run 3). That shape is what a pulse would show if CPU-time timer expiry were serviced only when something happens about every 10 ms. It matches the roughly 10.4 ms grid the TimeFence-free community diagnostic found for both CLOCK_MONOTONIC and CPU-time timers on a busy vCPU. This is a **shape observation, not a proof** (the distribution was not tested statistically here).
4. **The S1 failure follows from point 1 arithmetically:** with a 10 ms window and 2.5 ms budget, the hog runs the budget plus a p50 of 6.3 ms before the pulse, leaving the prio-20 periodic task (needs 2 ms of every 10) little CPU. The miss rate of 88-90 % is consistent with that; it is not independent evidence of a second cause.
5. **Adaptive mode has a different, expected post-pulse component:** in the upper tail of windows (p99 about 10 ms in all three runs; p95 between 0.35 and 8.9 ms depending on the run) the hog consumes up to about 10 ms after demotion. Adaptive mode demotes rather than stops, so an otherwise idle system lets the hog keep running ("adaptive is not a cap", documented in TEST_PLAN S3). This is not a defect; it does mean S1 adaptive cannot meet its limit through a faster pulse alone.

What it does **not** establish: why the pulse is late (hypervisor wake-up granularity, guest kernel tick delivery, host scheduling of the VirtualBox vCPU thread, or something else). Section 3 separates those.

## 3. Hypotheses, and what separates them

| ID | Hypothesis | Prediction that would support it | Prediction that would refute it | Status |
|---|---|---|---|---|
| H1 | **Hypervisor wake-up granularity**: the vCPU runs guest code without VM exits, so VirtualBox NEM services guest timers only at its ~10 ms host callback (issue #1003 class) | Lateness collapses when the guest produces regular VM exits during the busy phase; 2-vCPU stalls follow the last vCPU | Lateness unchanged by exits; lateness appears with the busy task on a different vCPU than the timer vCPU | possible, consistent with the community data; untested |
| H2 | **Guest kernel services CPU-time timers only on a coarse event** | CPU-time timers late but CLOCK_MONOTONIC timers on time | CLOCK_MONOTONIC timers equally late when busy | **weakened** by the frozen community data (both clocks show the ~10.4 ms grid when busy, ~1 ms lateness when idle) |
| H3 | **Governor artefact** (arming, handler path, accounting) | Post-pulse lateness or handler time of milliseconds; or overshoot appearing only with TimeFence | Handler path microseconds and the same lateness without TimeFence | **refuted for the handler path** by section 2 and by the TimeFence-free diagnostic (the lateness exists without the governor) |
| H4 | **Host scheduling** of the VirtualBox vCPU thread (Windows, power state) | Lateness correlates with host load; differs between runs at different host load | Same distribution across idle and loaded host | unknown; no host-side measurement exists |

The unified reading "guest timer interrupts are late whenever the vCPU does not exit, because the host side services them at ~10 ms" would combine H1 and H4. It is **only consistent with the data**. It becomes a supported cause only if probe 3 (below) behaves as predicted, and it becomes a verified root cause only with a second platform in which the lateness disappears (native hardware, `NATIVE_HARDWARE_READINESS.md`).

## 4. The probes and execution status

All three are one program, `prepared/timer_probe2/timer_probe2.c`, with pure logic in `p2_core.h` (host tests: 90 checks, 63 mutants, 60 killed, 3 documented equivalent, none survived). The program contains no TimeFence code, never opens `/dev/timefence`, never starts a daemon, and touches only threads and one child process it creates itself.

Execution status: only the `cpu-xproc --load spin` series has run (four budgets, 40 samples each, zero missed); the idle monotonic control, busy monotonic control, busy-with-exits series, HRT comparison, and 2-vCPU matrix remain unrun.

Common behaviour:

* strict argument parser: `--probe cpu-xproc|mono|mono-hrt`, `--label` (required, `[A-Za-z0-9_-]`, 1-47 chars), `--load idle|spin`, `--spinner-cpu N`, `--receiver-cpu M` (0..7), `--exits`, `--allow-hrt`, `--limit 20..600` (default 60). Every option at most once; unknown options, missing values, empty values and out-of-range values are refused; semantic rules refuse impossible combinations (an idle process never reaches a CPU budget; `mono-hrt` needs `--allow-hrt`; `--allow-hrt` only with `mono-hrt`; a spinner CPU needs a spinner; `--exits` needs a spinner).
* **bounded**: `alarm(limit)`; a monotonic deadline of `limit - 8` s checked by every series, by the spinner thread and by the spinner child; a missed pulse ends that series (nothing blocks without a timeout: every receive has a `TimerTimeout`); 4 series x 40 samples.
* **pinning is verified, never silent**: `ThreadCtl(_NTO_TCTL_RUNMASK, ...)` return codes are checked; the program refuses to run a different configuration than requested (CPU not online, pin failed). The run mask is per thread and is not inherited, so each thread pins itself.
* outputs `S <series> <idx> <requested_ns> <target_mono_ns> <receipt_mono_ns> <mono_elapsed_ns> <cpu_elapsed_ns> <status>` per sample and `D <series> n= min= p50= p95= p99= max= missed=` per series, plus `#` lines with the configuration, `clock_getres`, `ClockPeriod` and the exit status. The clock domains are kept apart (monotonic wall, target CPU clock).

| Probe | Question | Construction | Series |
|---|---|---|---|
| **1** `--probe cpu-xproc --load spin` | Does a CPU-time timer on **another process's** clock, armed exactly as the governor arms it (one-shot, relative, SIGEV_PULSE, no TimeFence), arrive late with the same distribution? | forked spinner child (SCHED_RR 5) is the target; receiver thread SCHED_RR 20; `timer_create(clock_getcpuclockid(child), SIGEV_PULSE)`; arm 2.5 / 5 / 10 / 25 ms of the child's CPU time; overshoot = child CPU advance between arming and receipt minus budget | `cpu_xproc_pulse_{2500,5000,10000,25000}us`, 40 samples each |
| **2a** `--probe mono` | Is a plain CLOCK_MONOTONIC one-shot timer late in the same way (this isolates "CPU-time timer" from "any timer")? | absolute one-shot timers 1 / 2.5 / 5 / 10 ms; lateness = receipt - target; idle vs `--load spin` (+ optional `--exits`) | `mono_pulse_{1000,2500,5000,10000}us` |
| **2b** `--probe mono-hrt --allow-hrt` | Does the documented HRT configuration change lateness on a clock where it **is** supported? | same as 2a but `timer_settime(TIMER_TOLERANCE, 1 ns)` on the inactive timer first (`PROCMGR_AID_HIGH_RESOLUTION_TIMER` needed); if it fails the series is skipped and the errno is recorded | `mono_hrt_pulse_*us` |
| **3** `--spinner-cpu N --receiver-cpu M` on a 2-vCPU guest | Does lateness depend on **which vCPU** runs the busy task and the receiver, relative to the timer vCPU (the last one)? | the same binary, pinned | conditions below |

Not done, on purpose: HRT is **not** applied to CPU-time timers (documented EINVAL, `RESEARCH_SOURCES.md` B1); an `inb`-style exit generator is not implemented (privileged I/O from an unreviewed loop). `--exits` adds a 1 ms periodic waker, which exercises frequent timer reprogramming and kernel entries; it is an approximation of "busy with VM exits", not a proof that every iteration exits.

### Probe 3 condition matrix (VirtualBox 7.2.22 NEM/WHP; each row is one separate run)

| ID | vCPUs | busy task | receiver | last vCPU (timer vCPU) state | question answered |
|---|---|---|---|---|---|
| C0 | 1 | none | - | idle | idle control for the new tool; expected ~1 ms lateness per the community data |
| C1 | 1 | spinner | CPU 0 | the only vCPU, busy | reproduces the frozen busy condition with the new tool (expected: ~10 ms grid) |
| C1x | 1 | spinner + `--exits` | CPU 0 | busy with kernel entries | H1 test: does lateness collapse toward idle? |
| D0 | 2 | none | - | idle | idle control on the 2-vCPU guest |
| D1 | 2 | spinner on CPU 0 | CPU 0 | **idle** | #1003 predicts **no stall** here; the earlier notes (hog pinned to either CPU did not help) say stall. This is the decisive row. |
| D2 | 2 | spinner on CPU 0 | CPU 1 (last vCPU) | idle except the receiver | same, receiver on the timer vCPU |
| D3 | 2 | spinner on CPU 1 (last vCPU) | CPU 0 | **loaded** | #1003 predicts the freeze here |
| D4 | 2 | spinner on CPU 1 | CPU 1 | loaded | receiver and spinner share the timer vCPU |

Each row runs probe 2a (`mono`) and probe 1 (`cpu-xproc`) in separate invocations. HRT (2b) is optional and last.

### How to read the outcomes (interpretation table, not acceptance criteria)

| Observation | Reading |
|---|---|
| C1 reproduces ~10 ms lateness for both `mono` and `cpu-xproc` | confirms the earlier data with an independent tool; the cause is not the governor (H3 refuted again) |
| C1x lateness falls toward idle | supports H1 (exit-free vCPU) |
| C1x lateness unchanged | weakens H1; H2/H4/other guest-side causes remain |
| D1 no stall and idle-like lateness | consistent with #1003's mechanism and with the 1-vCPU data |
| D1 stalls (as the earlier notes recorded) | #1003's single-mechanism reading is incomplete for this guest; a second cause exists |
| D3 stalls, D1/D2 do not | strong support for the timer-vCPU mechanism |
| lateness depends on the receiver's vCPU | the delivery path, not the spinner, is involved |
| `mono-hrt` lateness equals `mono` | HRT does not help on this platform; the documented fix does not apply |
| `mono-hrt` TIMER_TOLERANCE fails | ability or API not available: record errno, no further HRT work |

No outcome of these probes proves a root cause on its own: they discriminate hypotheses on one hypervisor. A verified root cause needs a platform where the lateness disappears (native hardware or a different hypervisor).

## 5. Runtime, resources, watchdog, outputs, stop conditions

* Runtime: each invocation is bounded by `--limit` (default 60 s; the series need about 10-20 s of the deadline). The host driver adds `limit + 60` s. Resources: one child process, up to two helper threads, a few hundred kilobytes of output. No network, no disk beyond `/tmp/tf-blocker`.
* Guest wrapper `prepared/target_scripts/probe_remote.sh` identifies processes by the executable basename in `argv[0]`, so its own `timer_probe2` argument is not mistaken for a running probe. A live QNX run exposed an additional QNX-shell incompatibility in `field()`; the parser now uses awk. The corrected copy was hash-verified on the guest, and the successful AR-3 `scan_before`/`scan_after` both reported `STATUS=OK PROBES=- TF=- UNIDENT=-`.
* The wrapper refuses an unknown tool, a bad label or limit; refuses to start when a probe process, any TimeFence process or `/dev/timefence` exists; passes `--limit` itself; runs a **priority-55 watchdog** that kills only the recorded pid after `limit + 10` s; verifies cleanup with `pidin`; writes identity, process lists before/after and a status file with `exit_code=`.
* Host driver `prepared/target_scripts/run_one.sh`: refuses an existing destination (evidence is never overwritten), validates every argument against a safe character set, enforces `limit + 60` s, collects with `scp`, writes `SHA256SUMS`, and exits non-zero on any anomaly. **It never retries.** `--dry-run` prints the exact commands without contacting anything (exercised during this mission; the output is in the approval packet).
* Evidence directory: a **new** timestamped directory `results/qnx-gate/<YYYYMMDD_HHMMSS>_timer_probe2/<label>/`, never an existing one.
* Stop conditions: any non-zero exit, `WATCHDOG_FIRED`, `CLEANUP_FAIL`, a TimeFence process seen, a missing end marker, a missed sample, or an ssh/scp failure stops the batch. The failed run is kept and reported; it is not repeated.
* Rollback: nothing persistent changes except files under `/tmp/tf-blocker`. For the 2-vCPU rows the VM is the throw-away clone, never the baseline.

## 6. Plan-conformant S2 (prepared, not executed)

TEST_PLAN row S2: "`tf_hog` enrolled at 25 %/10 ms, 60 s | Per-window consumed vs budget from governor stats and the independent CPU clock agree within 1 tick per member. p99 overshoot <= ncpu x (tick + 1 ms). The full distribution is published either way."

The frozen S2 was a **variant** (hard 25 %/100 ms, 10 s, overshoot only; the agreement half was never evaluated). Prepared:

* `prepared/s2_plan/s2_plan_eval.awk`: applies exactly the two plan statements to two inputs, the governor's `ev=WINDOW` events and an independent observer's samples `S t=<mono ns> cpu=<member CPU ns>`. Per window: `|a - (I(t_k) - I(t_{k-1}))| <= tick` (agree), p99 overshoot against `ncpu x (tick + 1 ms)`. Host tested with synthetic data under mawk and gawk (34 checks each), including the exact boundaries (1 tick agrees, 1 tick + 1 ns disagrees, p99 exactly at the limit passes).
* **Ambiguity found in the plan (needs the user):** the plan does not say *where or how often* the independent clock is read. The independent clock can be read only at sample instants, so a per-window comparison within one tick is meaningful only if the samples bracket each window boundary closely. The evaluator therefore adds one **data-validity rule** (`maxgap_ns`): a window whose bracketing samples are further apart than `maxgap_ns` is `UNDETERMINED`, and any `UNDETERMINED` window makes the accuracy half `INCONCLUSIVE` (never PASS, never FAIL). This rule can only turn a PASS into INCONCLUSIVE. It is not an acceptance criterion; its value must be agreed before the run. The sampler itself (an observer process reading the member's CPU clock at a fixed fast interval) is **not implemented** (it is a workload addition, not production code). Also unspecified: adaptive or hard mode (the frozen S2 used hard) and 10 ms versus 100 ms window (the plan says 10 ms).
* A run starts the governor: it needs the separate approval in `APPROVAL_REQUESTS.md` (AR-7), and a user decision on the three open points above.

## 7. What is still open after all of this

* The standalone CPU-time timer reproduces substantial overshoot without TimeFence. This supports a platform timer-delivery/scheduling bottleneck, but does not isolate QNX guest service from VirtualBox NEM/WHP host scheduling. The monotonic and CPU-time comparison and vCPU-placement probes remain outstanding.
* Whether native hardware removes the lateness is untested (no suitable target).
* Whether 8.0.6 changes it is untested (the release notes do not mention it).
* S1 adaptive has a second, expected component (adaptive is not a cap) that no timer fix removes.
* No claim about multicore or native performance is made or supportable.
