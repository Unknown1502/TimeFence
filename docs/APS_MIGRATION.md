# Moving from QNX Adaptive Partitioning (APS) thinking to TimeFence: what carries over and what does not

**TimeFence is not an APS replacement and must not be presented as one.** APS gave guaranteed *minimum* CPU shares. TimeFence only *limits* over-budget work after it is detected. This page exists so that nobody migrates a system on the assumption that the two do the same job.

Positioning (the only claim): *Bounded, event-driven CPU-overrun control for enrolled workloads.*
Status: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Everything measured applies only to VirtualBox 7.2.22 (NEM/WHP), QNX 8.0.0, 1 vCPU. No native-hardware or multicore claim is supported.
This page makes no QNX kernel performance comparison; only TimeFence's own measurements are cited.

## 1. What is known about APS and QNX 8.0 (and how well it is known)

| Statement | Class | Source |
|---|---|---|
| APS offered guaranteed minimum CPU percentages per partition in QNX 6.x / 7.x | vendor documentation, background knowledge; not re-verified in this project | [COMPETITIVE_AUDIT.md](COMPETITIVE_AUDIT.md) section 1 |
| APS is **not available in QNX 8.0**; a QNX staff member gives the reason "it doesn't fit with the new scheduler design" and names `SCHED_SPORADIC` and per-thread runtime clocks as the 8.0 means of preventing rogue high-priority threads | QNX staff forum post (authoritative on intent, not a specification) | `https://community.qnx.com/sf/go/post122632`, cited in COMPETITIVE_AUDIT.md |
| `SCHED_SPORADIC` is the QNX 8.0 kernel mechanism for a per-thread CPU cap | QNX documentation | COMPETITIVE_AUDIT.md section 1 |
| MotionWise Schedule (TTTech Auto) is a certified, time-triggered scheduling add-on for QNX 8.0 | vendor claims, unverified here | COMPETITIVE_AUDIT.md section 2 |

Nothing in this project measured APS, `SCHED_SPORADIC` or MotionWise. S11 (a `SCHED_SPORADIC` baseline) was proposed but its criteria were never frozen, so it is NOT RUN. Whether TimeFence does anything useful that `SCHED_SPORADIC` does not is **an open question, not a result**.

## 2. Concept mapping (intent only; not behavioural equivalence)

| APS concept | Nearest TimeFence concept | Where they differ |
|---|---|---|
| Partition with a guaranteed minimum percentage | Partition with a *budget* percentage (`budget=<pct>`) | A TimeFence percentage is an **upper limit for enrolled work per window, never a reservation**. It never boosts anything, so a partition can be starved by others and TimeFence will not help |
| Scheduler-integrated, in-kernel budget accounting at scheduling-decision granularity | User-space governor reading per-process CPU-time clocks, reacting to timer pulses | TimeFence reacts after the budget is gone, by a latency that is bounded only by measurement. On the measured guest that latency is milliseconds (S2 p99 9.56-10.26 ms against a pre-registered 2 ms limit: FAIL x3) |
| Threads are placed in partitions by the system configuration | Processes are enrolled explicitly by root (`tf join`, `tf run`) | Children of an enrolled process are **not** enrolled (S6: not fork-proof). A thread can raise its own priority back; this is detected and corrected at the next leak scan, not prevented (S5: 182-187 LEAK events) |
| Load-dependent sharing of unused budget | Adaptive mode (demote to priority 1) | A demoted hog still uses about 96 % of an otherwise idle system (S3). Only hard mode caps it, by stopping the process, with the lock/IPC stall risk (L7) |
| Critical budget, inheritance of the client's partition by a server | none | Not implemented. Server-side CPU billing under message passing is the S9 question: implemented in the harness, **never run** (NOT RUN) |
| Dynamic reconfiguration | `modify` | Applies from the next window; no restart (S4 PASS x3 on this guest) |
| Multicore | none validated | The 2-vCPU guest stalls timer wake-ups (BLOCKED). Nothing multicore is claimed |

## 3. What can honestly be migrated

TimeFence may fit a workload only if **all** of these hold, and each must be checked, not assumed:

1. The goal is to *limit* runaway CPU use by a known set of processes, not to *guarantee* CPU to anything.
2. The window is much larger than the measured timer-delivery lateness of the target platform. On the only platform measured, timer events arrive on a grid of about 10.4 ms while the CPU is busy, so 10 ms windows are not enforceable there and 100 ms windows overshoot by 5-10 ms. Whether native hardware differs is **unknown**; measure it first (the proposed timer-quality diagnostic is PLANNED, not implemented: [DESIGN.md](DESIGN.md) section 7).
3. The workload is a single enrolled process tree entered through `tf run`, or its children are enrolled explicitly. Fork-heavy workloads escape.
4. Occasional detected self-escalation (a thread re-raising its priority) is acceptable.
5. The platform is single-CPU. There is no multicore evidence.
6. The daemon's failure mode is acceptable: SIGKILL or a crash leaves demoted threads at priority 1 and stopped members stopped (S8-KILL), and nothing restores them automatically.
7. No safety claim is required. TimeFence is not certified (no ISO 26262 or other certification).

## 4. What cannot be migrated

* Guaranteed minimum shares and any real-time guarantee derived from them.
* Zero or microsecond overshoot (not measured; the guest result is milliseconds).
* Scheduling guarantees for message-passing servers working on behalf of a demoted client (S9 NOT RUN).
* Certified or safety-case use.
* Multicore deployments.

## 5. Suggested evaluation order for someone considering a migration

1. Read [LIMITS.md](LIMITS.md) and [RESULTS.md](RESULTS.md).
2. Run the TimeFence-free timer probe (`results/qnx-gate/2026-12-10_product_rc1/tickprobe.c`) on the **target** hardware to find its real timer-delivery lateness. This is the single most informative check, and it does not need the governor.
3. Compare against `SCHED_SPORADIC` for the same workload before choosing (S11 is the unfrozen, unexecuted version of this).
4. Only then run the pre-registered S1/S2 on that platform. Any such run on a new platform is a new, separately authorised target test.
