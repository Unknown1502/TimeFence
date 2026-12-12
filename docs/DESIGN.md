# TimeFence design (RC1, as built)

Positioning (the only claim): *Bounded, event-driven CPU-overrun control for enrolled workloads.*
Status of the product: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**
Measured results apply only to **VirtualBox 7.2.22 (NEM / Windows Hypervisor Platform), QNX 8.0.0 guest, 1 vCPU**. No native-hardware or multicore claim is supported.

Every statement below carries one of these tags, so that built, tested and merely intended behaviour are never mixed:

| tag | meaning |
|---|---|
| **IMPL+HOST** | implemented, and exercised by host tests (portable logic, ASan/UBSan, mutation-checked where stated). Says nothing about QNX |
| **IMPL+TARGET** | implemented, and exercised on the QNX 8.0 guest in the three-run evidence suite (1 vCPU, VirtualBox NEM/WHP only) |
| **IMPL, UNVERIFIED** | code exists; it has not been executed where its result matters (compiled only, or never run) |
| **PLANNED** | not implemented |
| **FAILED ON TARGET** | implemented, executed, and missed its pre-registered criterion |

## 1. Purpose and non-goals

TimeFence gives a group of enrolled processes (a *partition*) a CPU-time budget per accounting window. When the group has used its budget, TimeFence takes CPU away from it until the window ends, by demoting its threads (adaptive mode, default) or stopping them (hard mode, opt-in).

Not goals, and not claimed: a CPU **reservation** or minimum-share guarantee; zero overshoot; a replacement for QNX Adaptive Partitioning (see [APS_MIGRATION.md](APS_MIGRATION.md)); fork-proof enrolment; safety certification; multicore operation; native-hardware performance.

## 2. Architecture

```
            ctl / partitions / events   (/dev/timefence/*, resource manager)
                          |
tf (CLI) ------------ timefenced (single-threaded, SCHED_RR prio 40, FIXED_PRIORITY channel)
                          |   pulses: per-member CPU-budget, process death, monotonic window deadline
                 +--------+--------------------------+
                 |  src/core (pure C, no QNX calls)  |   tf_platform_t  (function table)
                 |  governor.c  acct.c  budget.c     | <------------------ src/qnx/platform_qnx.c
                 |  config.c (control-text parser)   |                      (QNX syscalls only here)
                 +-----------------------------------+
```

| Layer | Files | Role | Status |
|---|---|---|---|
| Budget arithmetic | `src/core/budget.c`, `include/timefence/budget.h` | `tf_budget_ns`, `tf_budget_validate`, `tf_budget_should_enforce`, `tf_budget_arm_share`; integer ns, rounds down, no overflow at the limits | IMPL+HOST (unit + property + mutation) |
| Accounting engine | `src/core/acct.c` | partitions, members, per-member CPU bases, window roll, pending reconfiguration, admission rules (one partition per pid, total <= 100 %), saturating sums | IMPL+HOST |
| Control parser | `src/core/config.c` | strict ASCII text protocol, <= 255 bytes, reason on every rejection; shared by the resource manager and config files | IMPL+HOST (889 audit checks, 58.9 M property checks); IMPL+TARGET (I3 bad commands refused) |
| Governor | `src/core/governor.c` | `tf_gov_command`, `tf_gov_on_budget`, `tf_gov_on_timer`, `tf_gov_on_exit`, `tf_gov_next_deadline`, `tf_gov_shutdown`; `evaluate` / `enforce_part` / `restore_part` / `roll_part`; leak scan; 512-entry event ring | IMPL+HOST (979 checks, 44 mutants: 42 killed, 2 argued-equivalent, 0 survived); IMPL+TARGET |
| Platform layer | `src/qnx/platform_qnx.c` | `p_now`, `p_read_cpu`, `p_list_tids`, `p_get_sched`, `p_set_sched`, `p_arm_cpu`, `p_release`, `p_stop`, `p_cont` over `clock_getcpuclockid`, `timer_create` (SIGEV_PULSE), `/proc/<pid>/ctl` thread enumeration, `SchedSet` | IMPL+TARGET (compiled with qcc `-Werror`; executed in 3 runs) |
| Daemon and resource manager | `src/qnx/timefenced.c` | event loop on one channel; nodes `/dev/timefence/ctl` (0600 root), `partitions` (0444), `events` (0444, per-open cursor); `--exit-after`, `--prio` | IMPL+TARGET (I1-I5 PASS x3) |
| CLI | `src/qnx/tf.c` | `status`, `show`, `events [--follow]`, `create`, `modify`, `mode`, `join`, `remove`, `run <part> -- cmd` | IMPL+TARGET |

The core never calls QNX. Everything QNX-specific is behind `tf_platform_t`, which lets the same governor code run against a **simulated platform** on the host (`tests/host/sim_enforcement.c`, see section 8).

## 3. Control flow of one enrolled partition

1. **Create / join.** `create <name> budget=<pct> window=<dur> [mode=...]` is parsed, validated and admitted (`tf_acct_create`). `join <name> pid=<pid>` reads the member's CPU clock as its base (only post-join CPU counts), arms a CPU-time timer for `remaining / members` (floored at one tick) and starts the window. IMPL+HOST, IMPL+TARGET.
2. **Detect (event driven).** The per-member CPU-time timer fires a pulse on the governor's channel when the member has consumed its share. No polling loop exists in the budget path. IMPL+TARGET. **FAILED ON TARGET at short windows**: on this guest the pulse is late (section 6).
3. **Evaluate.** `evaluate` reads every member's CPU clock, recomputes `remaining`; if `remaining <= epsilon` the partition is enforced, otherwise the timers are re-armed for the new remaining share. IMPL+HOST, IMPL+TARGET.
4. **Enforce.** Adaptive: every thread of every member is saved (up to 32 per member; more are counted as `truncated`, not demoted) and set to priority 1, policy kept. Hard: `SIGSTOP`. IMPL+TARGET (S3, S4, S7).
5. **Window roll.** One monotonic absolute deadline timer, re-armed after every entry, fires at the earliest window end. The roll restores demoted/stopped members, emits a summary (consumed, overshoot, incomplete), applies pending reconfiguration and sets `window_start_ns = now_ns` (the handling time, so the effective window is `W + lateness`). IMPL+TARGET.
6. **Leak scan.** While enforced, at most every `max(window/4, 5 ms)`, threads that raised their own priority or were created after enforcement are demoted again (`LEAK` event). This is **detection and correction, not prevention**. IMPL+TARGET (S5, S7).
7. **Shutdown.** SIGTERM/SIGINT: every demoted or stopped member is restored and the nodes are removed (`tf_gov_shutdown`). IMPL+TARGET (S8: restore failures 0). SIGKILL or a crash: **cannot restore**; threads stay at priority 1 and stopped members stay stopped. Documented, measured, not mitigated.

`tf run <part> -- cmd` spawns the command held (`SPAWN_HOLD`), enrols it, then releases it, so the first process has no unaccounted CPU. Children of an enrolled process are **not** enrolled (S6, documented limit L3). IMPL+TARGET (INFO only; the plan's S6 criterion was not what was measured: [TRACEABILITY.md](TRACEABILITY.md)).

## 4. Two enforcement modes

| | adaptive (default) | hard (opt-in) |
|---|---|---|
| Mechanism | demote to priority 1, restore at window end | `SIGSTOP` / `SIGCONT` |
| Caps an otherwise idle CPU | **No** (a demoted hog still used 96.4-96.9 % of an idle system, S3) | Yes (24.4-25.1 % for a 20 % budget, S3) |
| Main risk | none beyond L6/L11 | a stopped process holding a lock or owing an IPC reply stalls its dependents (L7, design review only, not measured) |
| Restoration after SIGKILL of the daemon | no | no |

## 5. Security and robustness properties

* The daemon refuses to run unless root; `ctl` is 0600; the daemon's own pid and pids 0/1 are refused; its server channel is `FIXED_PRIORITY`. IMPL+TARGET (I1, I2, I4).
* The parser is the only untrusted-text boundary. Findings F1-F5 of the parser audit are fixed and pinned by regression tests ([PARSER_SECURITY_AUDIT.md](PARSER_SECURITY_AUDIT.md)).
* The engine is single-threaded by contract (no locks); it is not race-tested.
* The daemon is **not started by anything automatically** (no boot entry, service or cron). Only an explicit run of `scripts/windows/run_product_tests_qnx.ps1` starts it, and only after the approval described in [STARTUP_REPORT.md](STARTUP_REPORT.md). Audit: `results/qnx-gate/2026-12-10_product_rc1/post_validation_analysis_20261209_201957/60_daemon_start_audit.txt`.

## 6. Where the design is known not to hold (measured)

Budget detection depends on kernel timer events arriving promptly. On the only platform measured, they do not:

* S1 (25 % / 10 ms, victim miss <= 10 permille): adaptive 884 / 902 / 904, hard 895 / 881 / 897 permille. **FAILED ON TARGET x3.**
* S2 (hard, 100 ms window, p99 overshoot <= 2 ms): 10.26 / 9.66 / 9.56 ms. **FAILED ON TARGET x3.**
* Most likely cause (not proven): CPU-time and monotonic timer events are delivered on a grid of about 10.4 ms while the vCPU is busy, a property of this guest. The governor's reaction after a pulse is fast (about 47 µs adaptive, 7-8 µs hard). A deterministic model that uses the real governor code reproduces the failures with a 10.4 ms grid and passes both criteria with exact timers, which shows the timer behaviour is *sufficient* to explain the failures, not that it is the cause. Full analysis, confidence and the alternatives not excluded: `results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md`.
* No governor logic defect was found and no production source was changed in the post-validation work. Thresholds, budgets and windows were not changed to obtain a pass.

## 7. Implemented but never executed, and planned

| Item | State |
|---|---|
| S9 IPC / priority-inheritance scenario (`workloads/tf_ipc.c`, `tests/target/s9_collect.sh`, `s9_eval.awk`, scenario `s_s9` in the suite script) | **IMPL, UNVERIFIED.** Compiled with qcc (0 warnings, ELF64 x86-64). Evaluator and collector host-tested (23 checks, 14/14 mutants killed). **Never executed on QNX.** The real run is NOT RUN and needs separate explicit approval |
| Timer-quality diagnostic in `timefenced` (warn when effective timer lateness exceeds window / 5) | **PLANNED.** Not implemented: it changes the frozen binary and needs a target run to verify |
| S11 `SCHED_SPORADIC` baseline | **PLANNED.** Criteria were never frozen by the user |
| Multicore operation | **BLOCKED.** The 2-vCPU guest stalls timer wake-ups; nothing multicore is claimed. The N-CPU budget arithmetic is host-tested only |
| Plan-conformant S2 (25 % / 10 ms, 60 s, per-window accounting agreement within 1 tick) | **NOT RUN.** The executed S2 is a hard-mode 25 % / 100 ms, 10 s variant; the accuracy half was not measured |
| Crash recovery after SIGKILL | **PLANNED / not claimed.** No fail-open claim is made |
| Boot-time startup, service entry | **NOT IMPLEMENTED, by decision** |

## 8. Verification layers (what each proves and does not prove)

| Layer | Proves | Does not prove |
|---|---|---|
| Host unit, audit and property tests (`make test`, ASan + UBSan) | portable logic: arithmetic, admission, accounting, parser, governor state machine against a stub platform | anything about QNX scheduling or timers |
| Mutation checks (`tests/host/mutation_check*.sh`) | the tests are sensitive to deliberate defects (governor 44 mutants: 42 killed, 2 argued equivalent, 0 survived; core 18/18; spike criteria 37: 35 killed, 2 equivalent; S9 evaluator 14/14) | that surviving "equivalent" mutants are *proven* equivalent (they are argued) |
| Static check (`scripts/static_check_core.sh`) | strict gcc at -O0/-O2/-O3 and `-fanalyzer`: 0 diagnostics; 18 advisories reviewed, not gating | absence of all defects |
| Deterministic simulation (`tests/host/sim_enforcement.c`, `make sim`, part of `make test` as `--selftest`) | with the real governor code, which timer model reproduces the measured S1/S2 outcomes; exact timers meet the criteria | the real cause on the guest; behaviour on native hardware |
| Target suite (`tests/target/product_suite_remote.sh`, three runs) | behaviour on this guest only (VirtualBox NEM/WHP, 1 vCPU) | native hardware, multicore, other QNX builds |

Traceability from each requirement to its tests and evidence: [TRACEABILITY.md](TRACEABILITY.md).
