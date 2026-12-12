# Test plan

Acceptance criteria were fixed on 2026-12-08, **before** any target measurement.
If a result misses its criterion, the result is reported as a miss. The criterion is not moved.

## 1. Host unit tests

`make test` runs on Linux/WSL with ASan and UBSan. They prove the portable logic only.

| Req | Behaviour locked | Tests |
|---|---|---|
| R1 | Budget = bp × W × N in integer ns. Rounds down. No overflow at the limits (compile-time proof). | `test_budget`: `budget_*` |
| R2 | Invalid configuration rejected: bp ∉ 1..10000, window outside [floor, 10 s], ncpu ∉ 1..1024, bad name, total > 100 %, table full | `test_budget`: `validate_rules`; `test_acct`: `create_rejects_invalid`, `total_never_exceeds_100_percent`, `partition_table_full`, `pending_increase_reserves_budget` |
| R3 | Consumption = Σ(last − base) + retired. Only post-join CPU counts. Multicore budgets may exceed the window length. Saturates and never wraps. | `test_acct`: `consumption_sums_members`, `multicore_*`, `sums_saturate_*` |
| R4 | Membership: one partition per pid. Exit keeps the observed CPU and flags the window *incomplete*. Leave with a final reading is exact. Pid reuse is allowed after exit. | `test_acct`: `join_rules`, `exit_*`, `leave_*` |
| R5 | Arm share = remaining / members, floored at one tick. Enforce when remaining ≤ ε. Unfloored shares never over-commit. | `test_budget`: `arm_share_*`, `enforce_threshold` |
| R6 | Window roll: summary (consumed, overshoot, incomplete), stats, rebase. Pending reconfiguration applies at the next window. A clock going backwards is flagged, and nothing is lost or invented. | `test_acct`: `window_roll_*`, `modify_*`, `clock_going_backwards_*` |
| R7 | Control-protocol parser: strict, with a reason on every rejection, bounded input, no locale dependence. | `test_config`: all |

Added in the Phase-2 audit (see [PARSER_SECURITY_AUDIT.md](PARSER_SECURITY_AUDIT.md)):

| Suite | Content | Checks (default run) |
|---|---|---|
| `test_parser_audit` | table-driven boundary and invalid-input tests, regression tests F1-F5, engine atomicity (a rejected call changes nothing), pending-reconfiguration admission, NULL arguments, zero-ns budgets, characterisation of id reuse and sub-tick budgets | 889 |
| `test_spike_criteria` | the pure PASS/FAIL logic the spikes use for gate criteria A2 (frozen 2026-12-09: measured wall span T > 1,000,000,000 ns, 5C >= 4T, C <= T + CPU-clock tick; whole-run verdict incl. failed/disordered reads, incomplete, short or interrupted runs, unknown clock resolution), B2 (all of at least 20 trials) and C1 (exactly N+1 tids): boundaries (900 ms fails, exactly 1,000 ms fails, 1,000,000,001 ns passes; exactly 80 % passes, one ns below fails; 100 % + one tick passes, one ns more fails, for several tick sizes), integer exactness at the sanity cap, fail-closed input, sample cap. 37 mutants of `tests/spike/spike_criteria.h` (`tests/host/mutation_check_spike_criteria.sh`, now part of `scripts/validate_host.sh`): 35 killed, 2 documented equivalent, 0 survived, 0 invalid; the script fails on any unexpected survivor, invalid or unapplied mutant, stale equivalence claim, wrong count or broken baseline. **Host logic only, proves nothing about QNX.** | 133 |
| `test_properties` | seeded xorshift64\* property tests: raw bytes, NUL-terminated vs length-delimited agreement, generator round-trip against a model, mutated commands, random engine operations with invariants. **Deterministic generator, not coverage-guided fuzzing.** | 58,900,754 (200000 iterations/property) |
| `tests/scripts/test_deploy_args.sh`, `test_qnx_scripts_guards.sh` | argument handling and refusal paths of the QNX-facing scripts with **stub** `ssh`/`scp`/`mkqnximage`/`qcc`. Shell logic only; says nothing about QNX | 24 + 16 |
| `tests/scripts/test_mutation_check_spike_criteria.sh` | the A2 mutation script itself, in a scratch copy: a killed mutant and a documented equivalent exit 0; an undetected mutant (SURVIVED), a mutant that does not compile (INVALID), a pattern that matches nothing (NOT APPLIED) and a stale equivalence claim (EQUIV-KILLED) exit 1; a broken baseline exits 2; the real tree is untouched and the scratch directory removed. Shell logic only | 11 |

The tests' sensitivity is checked by `tests/host/mutation_check.sh`. It applies 18 deliberate bugs to a temp copy (non-compiling mutants are reported INVALID, not "killed"), and every one must make the suite fail.
Last run (reproduced by `scripts/validate_host.sh` on 2026-12-09): 18/18 killed. The A2/B2/C1 decision logic has its own mutation run inside the same script: 37 mutants, 35 killed, 2 documented equivalent (below), 0 survived, 0 invalid. The two equivalent mutants are `dcpu < 0` loosened (a negative delta already fails `5*C >= 4*T` once T > 1e9) and `n < 2` loosened to `n < 1` (n = 1 has span 0, which fails the T > 1e9 floor). Everything is reproducible with `scripts/validate_host.sh`, which writes `results/host/validation_summary.md`.
Coverage (gcov): budget.c 100% of lines, acct.c 99.10%, config.c 99.54%; the three unexecuted lines are defensive returns (finding I-4).

## 2. Feasibility gate (target)

See [GATE.md](GATE.md) for Spikes A–D and their pass criteria.

## 3. Target scenarios S1–S10 (after the gate)

**Common setup.**
- QNX 8.0 x86_64 under QEMU/KVM on WSL2.
- Every run records `uname`, `clock_getres`, CPU count and the QEMU command line.
- Each scenario runs ≥ 3 times, and all runs are kept.
- Workloads are the real programs in `workloads/`.
- "Window" means a TimeFence accounting window. "Tick" means the measured clock resolution.

| # | Scenario | Setup | Pass criterion (fixed in advance) |
|---|---|---|---|
| S1 | Starvation protection | `tf_periodic` (10 ms period, 2 ms work, prio 20, not enrolled) vs `tf_hog` (threads = CPUs, prio 30, enrolled at 25 %/10 ms, adaptive). 60 s with and without TimeFence. | Without TimeFence, the miss rate is ≥ 50 % (the scenario is meaningful). With it, the miss rate is ≤ 1 %. Max lateness is reported in both cases. |
| S2 | Budget accounting accuracy | `tf_hog` enrolled at 25 %/10 ms, 60 s | Per-window consumed vs budget from governor stats and the independent CPU clock agree within 1 tick per member. p99 overshoot ≤ ncpu × (tick + 1 ms). The full distribution is published either way. |
| S3 | Idle sharing (adaptive ≠ cap) | `tf_hog` alone, 20 %/10 ms; adaptive, then hard (opt-in) | Adaptive: hog utilisation is **> 20 %** on an idle system. This is documented behaviour, not a failure. Hard: utilisation ≤ 20 % + measured overshoot. |
| S4 | Runtime reconfiguration | `modify` 20 %→40 % mid-run | New budget visible in stats from the next window boundary. No governor restart. No thread left demoted at window start. |
| S5 | Priority escape | Enrolled workload raises its own priority after demotion | Escape **detected** and re-demoted within one leak-check period. Classified as prevented, detected or out of scope in [LIMITATIONS.md](LIMITATIONS.md). |
| S6 | Child process | Member forks/spawns 10 children | Children are accounted to the parent's partition. CPU used before the join is measured and published as the race window. `tf run` (SPAWN_HOLD) shows zero unaccounted CPU for the first process. |
| S7 | Thread creation | Member creates 8 threads after demotion | New threads demoted on the next enforcement scan. Time-to-demote measured. |
| S8 | Governor termination | SIGTERM, then SIGKILL, while threads are demoted | SIGTERM: every thread restored to its original policy and priority, verified independently. SIGKILL: outcome documented truthfully. No fail-open claim unless implemented **and** tested. |
| S9 | IPC / priority inheritance | Demoted client → server at prio 30 | Server-side CPU billed to the server, not the client partition. Measured and documented as a known escape. |
| S10 | Window sweep | 25 % budget, windows 2/5/10/20/50/100 ms | Overshoot, pulses/s and governor CPU (its own CPU clock) reported per window. A window size where governor CPU > 5 % of one CPU is marked **not viable**. |
| S11 *(proposed 2026-12-08, before any measurement; additive)* | `SCHED_SPORADIC` baseline | the S1 workload with the hog's threads set to `SCHED_SPORADIC` (budget 25 % of 10 ms) instead of TimeFence | Pass criteria **to be frozen in writing by the user before the first run**. Reported side by side with S1/S2 so the comparison is explicit. See [COMPETITIVE_AUDIT.md](COMPETITIVE_AUDIT.md). |

## Execution status (added 2026-12-10; no criterion above was changed)

Where each row stands is kept in [TRACEABILITY.md](TRACEABILITY.md). In short: S1 adaptive, S1 hard and S2 FAILED in all three runs as pre-registered; S3, S4, S5, S7, S8 (SIGTERM) PASSED; S6, S8 (SIGKILL) and S10 are INFORMATIONAL;
**S9 is implemented in the harness and compiled but has never been executed (NOT RUN)**; S11 is not implemented (its criteria were never frozen by the user). The harness executed several scenarios in variant form
(S1/S2 10 s not 60 s; S2 as hard 25 %/100 ms with overshoot only; S3 at 100 ms): the deviations are listed in `results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md` section 8 and in RESULTS.md.
The S9 evaluator uses only the criterion stated in the S9 row (server-side CPU billed to the server, documented as a known escape); no additional threshold was invented.
