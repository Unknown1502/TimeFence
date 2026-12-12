# ENGINEERING_AUDIT.md (Phase 1: implementation and evidence audit)

Status line, unchanged: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

Scope of this document: read-only audit of the existing implementation, harness and frozen evidence. **Nothing was executed on any guest or VM, `timefenced` was not started, no production source, threshold or frozen evidence file was changed, nothing was committed.** Only host-side reads and host-side arithmetic on the frozen logs were done. Platform of every measured number: QNX 8.0.0 x86_64 guest, 1 vCPU, VirtualBox 7.2.22, NEM/Windows Hypervisor Platform. Nothing here is a statement about native hardware or multicore.

Approval state at the time of writing (from the mission text): only the AR-1-min **dry-run** is approved. No guest deployment, CI-1, AR-3, CI-2, governor start, S1/S2 target run, VM change, reboot, install or kernel change is approved.

## 1. What I verified myself versus what I inherited

| # | Claim | How I checked it in this session | Result |
|---|---|---|---|
| V1 | Frozen evidence is intact | `sha256sum -c SHA256SUMS.txt` in `three_run_evidence_20261209_234906/`, plus a search for files not in the manifest | **383/383 OK, 0 unlisted files** |
| V2 | Product source is unchanged since the freeze | `sha256sum` of `governor.c`, `acct.c`, `budget.c`, `timefenced.c`, `platform_qnx.c` against the hashes in `s1_s2_root_cause_analysis.md` | all five prefixes match (`71847caa`, `bbcb6b85`, `d3340637`, `36f8dff1`, `fdf5a7a5`) |
| V3 | S1 numbers | recounted from `run{1,2,3}/suite_run1/s1_*_10ms.periodic` | adaptive 884/902/904, hard 895/881/897, control 905/908/905: identical to `RESULTS.md` |
| V4 | S2 numbers | recomputed from `s2_hard.events` with my own awk (WINDOW `a - b`) | p99 (harness rule) 10.26/9.66/9.56 ms, p50 5.59/5.44/5.29 ms, 99 windows per run: identical |
| V5 | S2 "overshoot" equals PULSE `a - b` | recomputed from the PULSE events | identical distribution (p50 5.59, p99 10.26, max 11.42 ms, run 1) |
| V6 | Governor reaction after the pulse is fast | PULSE to ENFORCE timestamp gap, run 1 | S2 hard p50 7.7 us / p99 12.3 us / max 18.5 us; S1 hard 6.7 / 15.8 / 36.5 us; S1 adaptive 46.7 / 431.7 / 664.2 us |
| V7 | Event timestamps sit on a ~10.4 ms grid | my own period scan 9.0-12.0 ms in 5 us steps over PULSE+WINDOW timestamps (S2 hard + S1 hard + S1 adaptive) | best period **10.375 / 10.400 / 10.370 ms**, resultant length R 0.32 / 0.36 / 0.45 against a random-phase expectation of about 0.02 (n about 2200 per run) |
| V8 | S2 overshoot is spread like a uniform delay | pooled 297 values, Kolmogorov-Smirnov against U[0, 10.4 ms) | D = 0.061 (5 % critical 0.079): **not rejected**. See new observation N1 below |
| V9 | Control (no TimeFence) behaves as the model says | read the control lines | 905/908/905 permille |

Not re-verified in this session (inherited from earlier work and labelled as such wherever used): the host test counts (979, 58.9 M, mutation 42/44), the qcc build results, the target unit-test logs, every guest-side fact (clock_getres 1 ms, ClockPeriod, kernel type), VirtualBox log lines, and all third-party statements (issue #1003, QNX forum thread). I did not run `make test` in this session.

### New observations (not in the earlier analysis)

* **N1: the delay support appears to end near 10.0 ms, not 10.4 ms.** In 297 S2 samples, 3 are at or above 10 ms; a uniform delay on [0, 10.4) predicts about 11 (Poisson probability of 3 or fewer: about 0.3 %). The timestamp grid has period 10.37-10.40 ms, but the maximum lateness looks bounded at about 10 ms. That fits "a host-side callback at a nominal 10 ms plus jitter" slightly better than "a guest-side 10.4 ms period". It is a weak, single-dataset observation; it does not separate hypervisor from guest and is not used as evidence for either.
* **N2: S2 fails on p50, not only on the tail.** The limit is p99 <= 2 ms; the median is already 5.3-5.6 ms. The verdict does not depend on how p99 is computed. The p99 value itself is fragile with 99 windows per run: the harness rule (`i = int(n*p/100+0.5)`) takes the second-largest value, the nearest-rank rule takes the largest. Run 3 gives 9.56 ms versus 16.22 ms depending on the rule. Neither changes FAIL. The planned 60 s run would have given about 600 windows per run and a stabler p99.
* **N3: the S2 "overshoot" is by construction a pre-pulse detection latency.** In hard mode the member is stopped at the pulse, so `WINDOW.a - WINDOW.b` equals `PULSE.a - PULSE.b` (V5). The post-pulse part is about 1 us. S2 therefore measures exactly "how late does the kernel deliver the CPU-budget pulse", and nothing about the governor's own speed (V6).
* **N4: there is no independent observer in the frozen S2.** The consumed value in WINDOW/PULSE events comes from the same `clock_gettime(cpu clock)` the governor uses. The plan's second half of S2 (agreement with an independent measurement) was not measured. This does not affect the verdict (the failure is on the first half) but it limits what the S2 evidence can prove about accounting accuracy.

## 2. Repository map (files that matter for S1/S2)

| Area | File | Lines | Role |
|---|---|---|---|
| Core, pure C | `src/core/governor.c` | 686 | state machine: `evaluate`, `enforce_part`, `restore_part`, `roll_part`, `observe_all`, event ring, `tf_gov_on_budget`, `tf_gov_on_timer`, `tf_gov_next_deadline` |
| Core | `src/core/acct.c` | 393 | partitions, per-member CPU bases, `tf_acct_window_roll`, `tf_acct_remaining` |
| Core | `src/core/budget.c` | 46 | integer budget arithmetic, `tf_budget_should_enforce`, `tf_budget_arm_share` |
| Core | `src/core/config.c` | 351 | control-text parser (not on the S1/S2 path) |
| QNX platform | `src/qnx/platform_qnx.c` | 224 | `timer_create`/`timer_settime` on CPU clocks, `clock_getcpuclockid`, `SchedGet/SchedSet`, `SIGSTOP/SIGCONT` |
| Daemon | `src/qnx/timefenced.c` | 455 | one dispatch channel, pulse attach, deadline timer, resource manager |
| CLI | `src/qnx/tf.c` | 283 | `tf run/create/show/events` |
| Workloads | `workloads/tf_hog.c`, `tf_periodic.c` | | CPU hog (prio 30), victim (prio 20, 10 ms period, 2 ms work) |
| Harness | `tests/target/product_suite_remote.sh` | | `run_case` (lines 41-73), `s_s1` (96-107), `s_s2` (109-118) |
| Host model | `tests/host/sim_enforcement.c` | | real governor sources against a simulated scheduler and timer model |

## 3. Engineering dependency map

Every line number below was read in this session.

### 3.1 Timer creation and configuration

| Step | Code | Behaviour | Notes |
|---|---|---|---|
| CPU clock id | `platform_qnx.c:145` `clock_getcpuclockid(pid, &cid)` | process CPU-time clock of the member | one clock per process; QNX allows one timer per CPU clock id, so one timer per member (`find_timer`, 117-125) |
| Event | `platform_qnx.c:151` `SIGEV_PULSE_INIT(&ev, coid, pulse_prio, budget_code, pid)` | pulse at the daemon priority (default 40), value = pid | stale pulses can be attributed (`tf_gov_on_budget` returns `TF_ENOENT` for a departed pid, `governor.c:550-552`) |
| Create | `platform_qnx.c:153` `timer_create(cid, &ev, &t->timer)` | default timer: **no `TIMER_PRECISE`, no `TIMER_TOLERANCE`, no high-resolution ability** | documented EINVAL for `TIMER_TOLERANCE` on a CPU-time clock (inherited, `RESEARCH_SOURCES.md` B1) |
| Arm | `platform_qnx.c:167` `timer_settime(t, 0, &it, NULL)` | **relative**, one-shot, value `rel_ns`; `rel_ns == 0` disarms (called from `enforce_part` line 245 and `tf_gov_shutdown`) | no periodic rearm in the kernel; every rearm is a governor decision |
| Window deadline | `timefenced.c:71-86` `rearm_deadline`, created at 378 `timer_create(CLOCK_MONOTONIC, SIGEV_PULSE prio)` | **absolute** `TIMER_ABSTIME`, re-armed after every pulse, command and death event | earliest window end or leak deadline from `tf_gov_next_deadline` (`governor.c:613-636`) |
| Tick | `timefenced.c:329` `tfq_clock_tick_ns()` = `clock_getres(CLOCK_MONOTONIC)` = 1 ms on this guest | used as epsilon for `should_enforce` and as the floor for arm shares; minimum window = 5 ticks (`governor.c:407`) | |

### 3.2 Timer event delivery and pulse handling

| Step | Code |
|---|---|
| Channel | `timefenced.c:348` `ChannelCreate(_NTO_CHF_FIXED_PRIORITY | ...)`; daemon thread set to SCHED_RR `prio` (default 40) at 341 before the channel exists |
| Pulse codes | `timefenced.c:360-363` `pulse_attach(MSG_FLAG_ALLOC_PULSE)` for budget, death, timer, stop |
| Loop | `timefenced.c:428-440` `dispatch_block` / `dispatch_handler`; single thread; no polling; blocks in `MsgReceive` when idle |
| Budget pulse | `on_budget` (90-96) -> `tf_gov_on_budget` (`governor.c:547-559`): `observe_all` (reads every member CPU clock), emit PULSE (`a` = consumed, `b` = budget), `evaluate` |
| Deadline pulse | `on_timer` (106-112) -> `tf_gov_on_timer` (`governor.c:578-611`): roll every partition whose `window_start + window <= now`, then leak scan |

### 3.3 Governor scheduling

* Daemon priority 40, hog 30, victim 20, watchdog 55 (suite), suite shell and children 45 (inherited by `tf events --follow`, which wakes every 100 ms; `tf.c:153-157`). Pulse priority equals daemon priority (`timefenced.c:151/377`).
* `_NTO_CHF_FIXED_PRIORITY` prevents a low-priority client from lowering the daemon on receive (design note at `timefenced.c:346-347`; verified by suite check I2, 40r before and after).
* Where "priority" could matter: only if the kernel raised the pulse on time and the daemon ran late. The measured reaction (V6) and the 40 > 30 ordering make this unlikely; it is **not excluded** by the logs, because the logs cannot see when the kernel raised the pulse.

### 3.4 CPU accounting

* `acct.c:306-316` consumed = retired + sum over members of (`last - base`); `acct.c:318-325` remaining = budget - consumed, floored at 0.
* `acct.c:246-268` `tf_acct_observe`: monotone update; a backwards clock rebases and sets `incomplete`.
* `budget.c:10-20` budget_ns = window * ncpu * bp / 10000 (25 %/100 ms gives 25 000 000 ns; 25 %/10 ms gives 2 500 000 ns).
* Accounting reads happen only at pulses, window rolls, joins and exits (`observe_all`); there is no sampling timer.

### 3.5 Enforcement

* `governor.c:351-379` `evaluate`: observe, then `enforce_part` if `gp->enforced || remaining <= tick (1 ms)`, otherwise re-arm each member at `max(remaining / nmembers, tick)` (`budget.c:38-46`).
* **Early-enforcement margin:** enforcement fires when remaining is at most one tick, so a pulse that arrives *on time* leaves up to 1 ms of budget unused. This is an undershoot of up to 1 ms per window by design. The S2 overshoot metric clamps negative values to 0 (`product_suite_remote.sh:35`, `if(o<0)o=0`), so undershoot never appears in the numbers.
* `governor.c:229-269` `enforce_part`: disarm the member timer; hard mode `SIGSTOP` (246-253), adaptive mode `demote_member` (159-227) to priority 1 keeping the policy. Adaptive mode schedules a leak scan at `max(window/4, TF_LEAK_MIN_NS)` (262-268).

### 3.6 Recovery and restoration

* Window roll `governor.c:381-392`: observe, `tf_acct_window_roll`, emit WINDOW, `restore_part`, `evaluate` (re-arm).
* **`acct.c:374` `p->window_start_ns = now_ns`**: the new window starts at the handling time of the roll, not at the nominal boundary. A late roll lengthens the effective window (W + lateness) and shifts every later boundary. Observed 10 ms windows were about 11 ms apart (p50), from the earlier analysis. See finding E3 below.
* Shutdown `tf_gov_shutdown` (638-654) restores everything and disarms timers. SIGKILL cannot restore (documented limit).

### 3.7 Measurement and acceptance calculation

| Item | Where | Definition |
|---|---|---|
| S1 victim miss | `workloads/tf_periodic.c:85-108` | releases at `t0 + j*period` (absolute `CLOCK_MONOTONIC`, 10 ms), work = 2 ms of the thread CPU clock, miss when `response > period`; `jobs = seconds*1000/period`; permille = `misses*1000/jobs` (integer, truncating) |
| S1 harness | `product_suite_remote.sh:96-107` | control run first (`miss >= 500` makes the test meaningful), then 10 ms and 100 ms windows in adaptive and hard modes; only the 10 ms rows carry the pre-registered limit `<= 10 permille` |
| S2 harness | `product_suite_remote.sh:109-118` | `run_case s2_hard hard 100ms 25 $SECS 0`; overshoot per WINDOW event = `max(a - b, 0)`; percentile `i = int(n*p/100 + 0.5)` clamped to `[1, n]`; limit `p99 <= 2 000 000 ns` and `n >= 20` |
| Victim head start | `run_case` lines 51-55 | the victim starts, sleeps 1 s, then the hog starts; hence the control run's 905 permille (about 95 of 1000 jobs run unloaded) |
| Clock sources | monotonic for releases and event timestamps; per-process CPU clocks for consumed |

## 4. Exact code paths of the failures

**S2 (hard, 25 %/100 ms).** window start -> `evaluate` arms `timer_settime(25 ms)` on the hog's CPU clock (`platform_qnx.c:167`) -> hog runs alone on the vCPU -> kernel expires the CPU-time timer -> pulse delivered at priority 40 -> `on_budget` -> `observe_all` reads the hog's CPU clock (**value = budget + lateness**) -> `enforce_part` `SIGSTOP`. Everything after the pulse costs about 8 us (V6). The measured overshoot (5.3-5.6 ms p50, about 10 ms p99) is therefore the time between the kernel's timer expiry and the daemon reading the clock, and the daemon cannot tell how much of it was spent before the pulse was queued.

**S1 (25 %/10 ms, victim period 10 ms).** same path with a 2.5 ms budget; the pulse lands on the next delivery point (about 6.3 ms of consumption beyond the budget at p50, V3 and earlier analysis), commonly at the same instant as the window-deadline timer, so only about one window in three sees a pulse before the roll. The hog (prio 30) keeps running at 70-73 % and the victim (prio 20) misses about 90 % of its jobs, as it does with no governor at all.

## 5. Findings about the implementation (none is a proven cause of S1/S2)

| ID | Finding | Evidence | Effect on S1/S2 | Action |
|---|---|---|---|---|
| E1 | The budget path has no defect that produces milliseconds of delay after the pulse | V6, `governor.c` read in full for the paths above | none | none |
| E2 | Enforcement fires up to one tick (1 ms) early by design (`remaining <= tick`) | `governor.c:362`, `budget.c:33-36` | undershoot only; invisible in S2 because negative overshoot is clamped to 0 | document in LIMITS as a measured property if not already; no code change |
| E3 | Windows start at the handling time (`acct.c:374`), so a late roll stretches the window and shifts later boundaries; long-run allowed share becomes `bp * W / (W + lateness)` | code; effective 10 ms windows about 11 ms apart (earlier analysis) | makes the cap *stricter* over time, not looser; unrelated to the failing detection latency | candidate refinement to evaluate on the host model only (nominal-boundary rolls with catch-up), expected neutral for S1/S2; **not** a fix and not to be presented as one |
| E4 | The accounting observer and the governor share one clock read | `observe_all` | cannot show accounting accuracy independently (N4) | an independent observer exists only as a prepared item (B11), needs the governor and approval |
| E5 | The harness uses `SECS=10`, hard-mode 25 %/100 ms for S2, and does not measure the plan's accounting-agreement half | `product_suite_remote.sh:14,109-118` | verdict direction unchanged; scope narrower than the plan | **preserved and reported** (section 6) |

No finding E1-E5 is a defect that would explain 5-10 ms of detection delay.

## 6. Deviations from the written plan (preserved, not corrected)

| Scenario | `docs/TEST_PLAN.md` | executed | Consequence |
|---|---|---|---|
| S1 | 60 s with and without TimeFence | 10 s (`SECS=10`), 1000 jobs | smaller sample; 884-905 permille is far from 10, so the direction cannot flip |
| S2 | 25 %/10 ms, 60 s, plus per-window accounting agreement | **hard 25 %/100 ms**, 10 s, overshoot only, 99 windows | the plan's S2 was **not run**; the verdict applies to the executed variant |
| S3 | 20 %/10 ms | 20 %/100 ms | variant |
| S6 | children accounted to the parent | children not enrolled (INFO) | the product does not do what the plan asked |
| S7 | time-to-demote measured | >= 10 threads demoted, time not measured | partial |
| S10 | windows 2/5/10/20/50/100 ms | 20/50/100/200 ms | variant |
| S9 | IPC priority inheritance | implemented later, **never executed** | NOT RUN |
| S11 | SCHED_SPORADIC baseline | not implemented, criteria never frozen | NOT RUN |

## 7. Sources of truth still unread

I read in full: `governor.c`, `platform_qnx.c`, `timefenced.c`, `budget.c`, the second half of `acct.c` (230-393), `tf_periodic.c`, the first 140 lines of `product_suite_remote.sh`, `DESIGN.md`, `RESULTS.md`, the earlier root-cause analysis, `MASTER_BLOCKER_REGISTER.md`, `VIRTUALBOX_NEM_ANALYSIS.md`, `S1_S2_DIAGNOSTIC_DESIGN.md` (sections 1-5), and the codelab recommendations (R1-R9). Not yet read line by line: `README.md`, `LIMITS.md`, `GATE_RESULT.md`, `STARTUP_REPORT.md`, `LIMITATIONS.md`, `TEST_PLAN.md`, `DEVELOPMENT_LOG.md`, `READINESS_DECISION.md`, `APS_MIGRATION.md`, `TRACEABILITY.md`, `tf_hog.c`, `tf.c`, the first half of `acct.c`, the CI-0 scripts, the AR-1-min packet, `sim_enforcement.c`. None of the conclusions in `ROOT_CAUSE_ANALYSIS.md` depends on them; they are on the list for Phases 3-5.
