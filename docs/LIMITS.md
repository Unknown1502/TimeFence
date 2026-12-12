# Limits of TimeFence RC1 (what it does not do, and what was measured)

Supersedes the "No QNX result exists yet" row of [LIMITATIONS.md](LIMITATIONS.md), which stays as the design-time list. Classes: **prevented**, **detected** (happens, noticed, corrected), **out of scope**.
Evidence for the measured rows: [RESULTS.md](RESULTS.md).

## What is claimed

*Bounded, event-driven CPU-overrun control for enrolled workloads.* Nothing stronger. In particular **not**: a hard reservation, a minimum-share guarantee, zero overshoot,
certified isolation, a replacement for QNX Adaptive Partitioning ([APS_MIGRATION.md](APS_MIGRATION.md)), or fork-proof enrolment.

Status: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Governor lifecycle, resource-manager and selected control paths passed three runs. The pre-registered CPU-budget efficacy criteria S1 and S2 failed in all three runs.
Every measured limit below applies only to VirtualBox 7.2.22 (NEM/WHP), QNX 8.0.0, 1 vCPU. No native-hardware or multicore claim is supported. No QNX kernel performance comparison is made.

## Measured limits (QNX 8.0, 1 vCPU, VirtualBox NEM/WHP guest)

| # | Limit | Class | Evidence |
|---|---|---|---|
| L1 | **Short windows are not enforced within budget on this guest.** At 25 % / 10 ms the victim still misses 88-90 % of deadlines (control 90.5 %); S1 FAIL x3 (pre-registered, not tuned) | measured, platform-bound | S1 |
| L2 | **Overshoot is milliseconds, not microseconds.** Hard mode, 100 ms window: overshoot p50 5.3-5.6 ms, p99 9.6-10.3 ms, max up to 16 ms; the pre-registered 2 ms limit FAILS x3. CPU-time timer expiry on this guest is 5-19 ms late (spike B6) | measured, platform-bound | S2, B6 |
| L3 | **Children are not enrolled.** A process forked by an enrolled process runs unaccounted (0 members after 10 forks). `tf run` enrols the command itself held before its first instruction, not its descendants | out of scope | S6 |
| L4 | **A thread can raise its own priority back.** It is detected and re-demoted at the next leak scan (at most every max(window/4, 5 ms)); between scans it runs. Detected, not prevented | detected | S5 (182-187 LEAK events) |
| L5 | **SIGKILL or a crash of `timefenced` cannot restore** demoted threads (they stay at priority 1) or CONTinue stopped members. SIGTERM/SIGINT restore exactly (S8) | out of scope | S8-KILL |
| L6 | **Adaptive mode does not cap an idle CPU.** A demoted hog still uses about 96 % of an otherwise idle system. Hard mode caps (about 25 % for a 20 % budget) at the cost of stopping the process | by design | S3 |
| L7 | **Hard mode can stall others.** A stopped process that holds a lock or owes an IPC reply blocks its dependents. Use only on self-contained workloads | by design | not measured; design review |
| L8 | **Root only.** Non-root `SchedSet` on another process fails with `ESRCH` (not `EPERM`) even for the same uid; the governor must run as root; `ctl` is 0600 | by design | C4 observation, I4 |
| L9 | **One CPU-time timer per process clock.** A second `timer_create` on the same clock fails with `EAGAIN`; another tool arming that clock conflicts. CPU timers do not survive `exec` (EINVAL), so enrolment must follow `exec` | measured | spikes B3, product bring-up |
| L10 | **Thread table bound.** At most 32 threads per member are saved and demoted; further threads are counted (`truncated`), not demoted. Limits: 16 partitions, 64 members, one partition per pid | by design | unit tests |
| L11 | **Priority 1 is not "off".** Demoted work still competes with other priority-1 work and runs when nothing else is ready | by design | S3 |
| L12 | **IPC priority inheritance (S9) is NOT RUN.** Work done in a server on behalf of a demoted client is not attributed back (expected from the QNX message-passing model, **not measured**). S9 was not implemented in the harness during the three runs; it has since been added (`workloads/tf_ipc.c`, scenario `s9`), compiled with qcc and host-tested, and has **never been executed**. A real run starts the governor and needs separate explicit approval | out of scope | not tested |
| L13 | **Root cause of the S1/S2 failures is not proven.** Most likely coarse timer-event delivery on this guest (about 10.4 ms while the vCPU is busy); no governor logic defect was found. Whether it arises in the virtualization layer or the guest kernel configuration is not separable offline; native hardware is unknown. One unverified candidate mechanism from a third-party VirtualBox issue (#1003: NEM does not interrupt a vCPU that runs guest code without VM exits) fits the busy-CPU grid and the 2-vCPU stall; it was not reproduced with a QNX guest. A TimeFence-free idle-versus-busy probe (2026-12-10) observed the coarse delivery only while the vCPU is busy (idle: mostly 0 to 2 ms), which is consistent with that mechanism but does not separate hypervisor from guest (section 7b of the RCA; confidence that it arises in the virtualization layer is now MEDIUM, not proven). QNX staff state that default timers are tick-aligned (1 ms); that explains at most about 1 ms, not 10.4 ms | open | `s1_s2_root_cause_analysis.md` section 7a |
| L14 | **Plan deviations of the executed harness** (S1/S2 10 s not 60 s; S2 executed as hard 25 %/100 ms, overshoot only; plan-conformant S2 not run; S3 at 100 ms; S7 time-to-demote and S10 per-window overshoot not measured) mean the verdicts describe the scenarios as executed | measured | [RESULTS.md](RESULTS.md), [TRACEABILITY.md](TRACEABILITY.md) |
| L15 | **Unexplained historical anomaly.** One guest hang occurred during ad-hoc debugging (a hand-written script at default priority, outside the harness discipline). The cause was not established; it did not recur under the harness | open | [STARTUP_REPORT.md](STARTUP_REPORT.md) section 8 |

## Platform and scope limits

* **1 vCPU only.** The 2-vCPU guest stalls timer wake-ups (BLOCKED, `results/qnx-gate/2026-12-10_2vcpu_timer_diag`). No multi-core claim; the budget maths for N CPUs is host-tested only.
* **Not native hardware.** All numbers come from VirtualBox on the NEM/WHP backend; do not quote them as QNX performance. Hyper-V, VBS and related Windows features were not changed.
* **Single guest build** (`2026/10/30-09:10:05EDT`). Patchset **content verification** (233/233 applicable `patchset806` pins, 28 N/A) and **aggregate registration** in QSC (not registered; user-only) are two separate facts.
* **Test scope.** Workloads were the harness's own `tf_hog` and `tf_periodic`; no third-party or production workload was enrolled.
* **Mutation equivalents** (2) are documented in `tests/host/mutation_check_governor.sh` with reasons; they are argued, not proven.
