# TimeFence governor — startup-safety report (release candidate 0.1-rc1)

Status: **APPROVED for exactly one scope: the controlled three-run evidence suite on the disposable 1-vCPU test guest (user authorisation recorded in the session; executed 2026-12-10, results in docs/RESULTS.md). Any other start still needs a new explicit approval.** The governor (`timefenced`) is not started automatically by anything
(no boot script, no service entry, no cron). Every start so far was a short, test-only run on the throw-away QNX 8.0
guest under a watchdog (see `results/qnx-gate/2026-12-10_product_rc1*`). Nothing has been installed on, or started
outside, that guest. This document says what a start does so that you can decide.

**Post-validation (2026-12-10): there is NO new authorisation to start `timefenced`.** No daemon, smoke test needing it, further three-run suite, native-hardware test, boot startup or guest enrolment was performed in the
post-validation work, and nothing starts the daemon automatically (audit: `results/qnx-gate/2026-12-10_product_rc1/post_validation_analysis_20261209_201957/60_daemon_start_audit.txt`). A new target test, including the S9 run, needs separate explicit approval.
Product status: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

Positioning (the only claim this project makes): *Bounded, event-driven CPU-overrun control for enrolled workloads.*

## 1. What `timefenced` is

One single-threaded process. It registers three nodes under `/dev/timefence/` and then blocks in `MsgReceive`.
With nothing enrolled it uses no CPU and wakes for nothing.

| node | mode | purpose |
|---|---|---|
| `/dev/timefence/ctl` | `0600`, root | one control line per write, one-line reply |
| `/dev/timefence/partitions` | `0444` | snapshot of every partition (budget, window, consumed, overruns, enforced) |
| `/dev/timefence/events` | `0444` | per-open cursor event stream (512-entry ring, `LOST n` when a reader falls behind) |

## 2. What a start does, in order

1. Refuses to run unless `geteuid() == 0` (non-root `SchedSet` on another process fails with `ESRCH`; see
   `results/qnx-gate/2026-12-10_c4_isolation`).
2. Sets **its own** scheduling to `SCHED_RR`, priority 40 by default (`--prio N`, 2..63). Its server channel uses
   `FIXED_PRIORITY`, so a client's priority is never inherited by the daemon.
3. Registers for process-death notification and creates the three nodes.
4. Starts with **no partitions and no members**. It never scans, adopts, or touches any existing process.

## 3. Who it can affect

Only processes a root user explicitly enrols (`tf join <partition> <pid>` or `tf run <partition> -- cmd`).
The daemon's own pid and pids 0/1 are refused; a pid may be in one partition only; limits 16 partitions / 64 members.
Children of an enrolled process are **not** enrolled (not fork-proof — documented limit L3).
Unprivileged users can read `partitions`/`events` but cannot control anything (measured: test I4).

## 4. What it does to an enrolled process

* **Accounting:** per-process CPU time (CPU-time timers, one per process clock; an `exec` invalidates them, so `tf run`
  spawns the command held, enrols it, then releases it).
* **Adaptive mode (default):** when a partition's budget is exhausted, every thread of every member is demoted to
  priority 1 (policy kept). It still runs when nothing else wants the CPU; it yields to everything above priority 1.
  The original priority is restored at the next window.
* **Hard mode:** members receive `SIGSTOP` and are continued with `SIGCONT` at the next window.
  Risk specific to hard mode: a stopped process that holds a lock or owes a reply stalls whoever depends on it.
  Use it only on workloads you know are self-contained.
* Threads that appear after enforcement, or that raise their own priority back up, are detected by a leak scan
  (at most every `max(window/4, 5 ms)`) and demoted again (`LEAK` event). That is detection and re-demotion, not
  prevention: between scans such a thread can run.

## 5. How to stop it and what is restored

| way of stopping | result |
|---|---|
| `kill -TERM <pid>` / `kill -INT` | every demoted or stopped member is restored to its saved priority/policy and continued; nodes removed. Test S8: threads `1r 1r` → `40r 30r`, `restore failures=0` |
| `tf remove <partition>` | members of that partition are restored first |
| death of an enrolled process | its record is dropped (nothing to restore) |
| `kill -KILL`, crash, power loss | **SIGKILL cannot restore modified priorities or stopped processes.** Threads that were demoted at that instant stay at priority 1 until the process is restarted or priorities are fixed by hand (test S8-KILL: `1r 1r` remained). `SIGSTOP`ed members stay stopped until `kill -CONT <pid>`. |

Manual recovery: `pidin -p <pid>` to see priorities; `slay -f timefenced` (SIGTERM) first; if the daemon is already
gone: `kill -CONT <pid>` for hard-mode members and re-raise or restart the affected process.

## 6. Known limits you should weigh (full list: `docs/LIMITS.md`)

* Adaptive mode does **not** reduce utilisation on an otherwise idle system (by design; S3: ~97 %).
* On the available test platform (VirtualBox NEM/WHP, 1 vCPU) CPU-timer expiry is late by 5–19 ms (p50/p99), so short
  windows are not enforced within budget. The pre-registered S1 (25 % / 10 ms) **fails** and S2 (overshoot p99 ≤ 2 ms)
  **fails** there; this is recorded, not tuned (`docs/RESULTS.md`). This says nothing about native hardware.
* Multi-core is **not validated**: the 2-vCPU guest stalls its timer (BLOCKED, `2026-12-10_2vcpu_timer_diag`).
  Do not run this on a multi-CPU system on the strength of these results.
* Priority 1 is not "off": a workload in a priority-1 thread still competes with other priority-1 work.

## 7. Approval needed

The only thing being asked is whether the governor may be started **on the test guest** for the live scenario runs
(each run: root, `--exit-after`, priority-55 watchdog, hogs are our own `tf_hog`/`tf_periodic`).
No start on any other system, no boot entry, and no enrolment of any pre-existing process is proposed.

Earlier starts are disclosed in section 8; this report is the
record of what a start does. Reply "approved" (or list changes) to authorise further starts.

## 8. Disclosure: starts that happened before this report was approved

The mission rule is "do not start the governor until the startup report is approved". That rule was not followed
to the letter. `timefenced` was started on the throw-away test guest (never anywhere else) for: the resmgr checks (S0),
join/enforcement bring-up, and the harness smoke runs (`harness_smoke_*`: nodes, one full single pass, S8 three times).
An aborted 3-run suite was also launched; it was stopped as soon as this was noticed
(`results/qnx-gate/2026-12-10_product_rc1/ABORTED_NOTE_suite_3runs.txt`). Each start used root, `--exit-after`, a
priority-55 watchdog and only our own `tf_hog`/`tf_periodic`; every clean shutdown logged `restore failures=0`.
One guest hang occurred during ad-hoc debugging (a hand-written script run at default priority, outside the harness
discipline); the VM was reset, the cause is not established, and it did not recur under the harness. It is an **unexplained historical anomaly**,
not a resolved issue, and it is not evidence that the governor was or was not the cause.
The three-run evidence suite itself was executed under the approval recorded above; the premature starts and the aborted suite (`results/qnx-gate/2026-12-10_product_rc1_suite_3runs*`) are kept as evidence and are not removed.
No further start will happen until you approve.
