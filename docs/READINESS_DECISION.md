# Readiness decision (Phase I)

Date 2026-12-08 (7 days before the submission deadline, 2026-12-15 14:00 ET, from https://qnx.devpost.com/rules).

> **Superseded status banner (2026-12-10):** this is the Phase I record of 2026-12-08, kept as history. Current status: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS** ([RESULTS.md](RESULTS.md), [GATE_RESULT.md](GATE_RESULT.md), [TRACEABILITY.md](TRACEABILITY.md)). The feasibility gate A-D has since passed 3/3 on a 1-vCPU VirtualBox guest; the product criteria S1 and S2 failed 3/3. No native-hardware or multicore claim is supported.

## Decision

**NO READINESS LABEL CAN BE ISSUED. The gate is BLOCKED ([GATE_RESULT.md](GATE_RESULT.md)).**

| Label offered by the brief | Supportable? | Why |
|---|---|---|
| READY FOR GOVERNOR IMPLEMENTATION | **No** | needs A, B, C passing on a real QNX 8.0 target; nothing has run |
| READY WITH A REDUCED FEATURE SET | **No** | a reduced set (polling, hard mode only, `tf run` only) is selected by a *failed* spike; none has run |
| FALLBACK ARCHITECTURE REQUIRED | **No** | no spike has failed, so no fallback is indicated |
| NO-GO | **No** | no spike has failed; blocked is not failed |

What *is* established: the portable core (budget math, accounting, parser) is built, host-tested and security-reviewed
by its author ([PARSER_SECURITY_AUDIT.md](PARSER_SECURITY_AUDIT.md), `results/host/validation_summary.md`). That is a necessary condition and
says nothing about whether the QNX mechanisms work.

Evidence classes for this decision: environment state **verified by execution**; hackathon requirements **verified from the official rules**;
QNX API limits **verified from QNX documentation**; everything about how TimeFence will behave on QNX is **assumption / not tested**.

## Why this is time-critical [D: https://qnx.devpost.com/rules]

The rules require that the repository "show that the project genuinely builds for or runs on QNX 8.0, not merely that QNX 8.0 is named in the README",
that build/run instructions name the QNX version, target and toolchain, and that the demo video "show footage of the Project functioning on the device for which it was built".
Stage One is pass/fail on whether the project "reasonably applies the required APIs/SDKs". With **zero** QNX build evidence today, a submission as it stands
is at risk of failing Stage One. Free SDP access exists (same page); the install is the critical path.

## Exact next sequence

Steps 1-2 need the user. Each later step is blocked on the previous one. Nothing is skipped.

| # | Step | Done when | Evidence file |
|---|---|---|---|
| 1 | User gets SDP 8.0 (free route in the rules) into `~/qnx800` in WSL; user approves `sudo apt install qemu-system-x86` | `source ~/qnx800/qnxsdp-env.sh && qcc -V` lists the variants | terminal capture → `results/qnx-gate/` |
| 2 | `python3 tools/environment_check.py` | `qcc -Vgcc_ntox86_64 compile+link PASS`, exit 0 | `results/environment/..._run4.txt` |
| 3 | `mkqnximage --help=brief` | CPU/RAM option names recorded (they are not on the reference page) | `results/qnx-gate/mkqnximage_help.txt` |
| 4 | `scripts/build_qnx.sh` | all 5 spike programs build; **every compile error and warning kept**; fixes recorded as diffs, no test removed or weakened | `results/qnx-gate/build.log` |
| 5 | `scripts/run_qemu.sh start`, then deploy and run `spike_hog --threads 1 --seconds 1` on the guest | guest answers ssh; `uname -a`, `clock_getres`, CPU count, QEMU command line captured | `results/qnx-gate/target_identity.txt` |
| 6 | Run Spikes A, B, C, D exactly as in [GATE.md](GATE.md) (B: 20 trials; C: as root and as non-root) | every `RESULT` line and raw CSV saved, failures included | `results/qnx-gate/<date>_spike_<x>_run<n>.txt` |
| 7 | Fill [GATE_RESULT.md](GATE_RESULT.md) from the raw files; apply the decision rules **unchanged** | each criterion PASS/FAIL with its file | GATE_RESULT.md |
| 8 | Spike E baseline (below), pre-registered *before* it runs | thresholds frozen in writing before any run | `results/qnx-gate/` |
| 9 | Choose the architecture per the rules; **only now** start the governor | path A/B/C/D recorded | READINESS_DECISION.md (update) |
| 10 | Independent `/audit` (deep) of the parser (needs the user's authorisation to send code to external auditors; provider, destination, retention and training facts and the exact file list are in [EXTERNAL_AUDIT_DISCLOSURE.md](EXTERNAL_AUDIT_DISCLOSURE.md); **nothing sent**) | findings adjudicated | ledger |

### After step 9 (governor), in this order, each with host or target tests first

1. `src/gov/` event loop: private channel, pulse dispatch, window timer, using only the verified path from the gate.
2. Process registry and `tf run` (`SPAWN_HOLD` → register → arm → release), reusing `tf_acct_join`.
3. Arming plan → CPU-time timers per member (`tf_budget_*`); one-timer-per-clock errors reported, never retried silently.
4. Enforcement: demote with `SchedSet`, **verify independently** (`SchedGet` + procfs), restore at window roll and on SIGTERM; no crash-recovery claim (S8).
5. Resource manager `/dev/timefence/ctl`: write size capped below `TF_CMD_MAX_LEN`, one command per write, file permissions decided deliberately; parser entry is `tf_cmd_parse_buf`.
6. `tf` CLI, workloads `tf_hog` / `tf_periodic`, scenarios S1-S10 from [TEST_PLAN.md](TEST_PLAN.md), results to `results/qnx-gate/` (gate) and `results/scenarios/`.
7. README, demo video (<3 min, shows the guest running), instructions naming QNX 8.0, QEMU and `qcc`.

### Proposed Spike E: `SCHED_SPORADIC` baseline (additive; not part of the pre-registered gate)

Reason: [COMPETITIVE_AUDIT.md](COMPETITIVE_AUDIT.md) §1 and §4. A QNX engineer names sporadic scheduling as the 8.0 answer to "APS is gone", and a governor that applies
it with `SchedSet` could replace TimeFence's timers and demotion.

- E1: `SchedSet(pid, tid, SCHED_SPORADIC, ...)` succeeds on each hog thread from another process (as root). The exact `sched_param` fields and
  `SchedSet` contract **must be read from the QNX 8.0 docs before the code is written**; they have not been read in this session.
- E2: `SchedGet` confirms the policy on every thread.
- E3: with a competitor at a priority between low priority L and normal priority N, the hog's CPU share over 10 s stays at or below C/T plus a tolerance.
  **The tolerance is deliberately left blank here: the user must freeze it in writing before the run**, in the same way the A-D thresholds were frozen.
- Outcome use: if E passes, the architecture question becomes "orchestrator over `SCHED_SPORADIC`" versus "timer + demotion governor", decided on measured overshoot,
  group semantics and complexity. If E fails, the competitive risk drops.

## Recommended architecture [J, pending the gate]

Event-driven governor with adaptive (priority) enforcement remains the planned architecture because it is the only one the pre-registered gate evaluates.
The gate may overturn it. Spike E may change it.

## Contingency [J]

If no working `qcc` and no booted guest exist by end of 2026-12-09, the project cannot meet the "builds for or runs on QNX 8.0" requirement in time. The honest options at that
point are the user's to choose: extend effort on the SDP install, or reduce scope to what can be shown on a real target. This document does not pre-select one.
No fallback that fakes or simulates QNX execution is acceptable under the project rules.
