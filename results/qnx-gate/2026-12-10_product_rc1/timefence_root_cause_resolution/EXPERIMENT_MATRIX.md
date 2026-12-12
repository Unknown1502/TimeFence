# EXPERIMENT_MATRIX — independently approvable packets

Written for: the TimeFence owner / engineering lead.

**Nothing in this file is approved.** Only the AR-1-min **dry-run** was approved earlier. No deployment, no guest execution, no CI-1, AR-3 or CI-2 execution is approved. Every packet below needs its own explicit approval, in the category named in its last row; approving one never approves another. Approval is consumed by one run.

Packet naming: `XP-n` here. Existing prepared packets keep their names (AR-1 to AR-12 in `../blocker_resolution/APPROVAL_REQUESTS.md`; AR-1-min in `../blocker_resolution/ar1_minimal/`); where an XP packet is the same activity, the mapping is stated and the existing packet's commands are used unchanged.

Approval categories (each separate): **H** host-only; **R** read-only guest access; **D** guest deployment (files copied to the guest); **T** target execution; **V** VM configuration change; **N** native hardware; **G** governor start (also needs approval of `docs/STARTUP_REPORT.md`).

## Order and dependencies

```
XP-1 (R) ---------------------------------------------------------------+
AR-1-min dry-run (approved) -> AR-1-min / AR-1 (D) -> XP-2 (T)  -> decides re-arm semantics (S1 regime)
                                                  -> XP-3 (T)  -> B, D3 viability; hypervisor vs guest-kernel
                                                  -> XP-4 (H analysis on XP-3 logs)  -> gates D2
XP-5 (V+T) 2 vCPU,  XP-6 (V) QEMU/KVM,  XP-9 (N) native: platform controls
XP-7 (T) SCHED_SPORADIC baseline: needs the owner's criteria first
XP-8 (T) trace: stage separation
XP-10 (G) instrumented S1/S2: only after F1 is applied and STARTUP_REPORT approved
```

Common rules for every packet that touches the guest: the first anomaly stops the batch; no retries; no automatic VM reset; no daemons or background processes; evidence is written to a new directory and never over existing evidence; each file copied is listed with its SHA-256 before copy and compared after; the guest alias, credentials and ports are those already in the repository's SSH config and are never printed.

## XP-1  Read-only environment record (category R)

| Field | Content |
|---|---|
| Hypothesis | none; establishes the facts every other packet assumes (QNX build, CPU count, clock period, uptime, free disk) |
| Purpose | remove the "environment unknown" caveat from all later results |
| Exact configuration | one SSH session, commands: `uname -a`, `pidin info`, `cat /proc/boot/.version 2>/dev/null`, `df -k /tmp`, `date`, `ls -la /tmp` (list only; no write) |
| Independent / dependent variables | none |
| Samples / duration | 1 / under 1 minute |
| Acceptance | commands return; output recorded; no change to the guest |
| Expected outcome | QNX 8.0.0, 1 CPU, ClockPeriod about 1 ms |
| Failure conditions | SSH refusal or timeout: stop, report, no retry |
| Cleanup | none (nothing created) |
| Evidence | `results/qnx-gate/<ts>_xp1_env/` with command output and SHA-256 of each file |
| Approval | category R |

## XP-2  Expired-timer re-arm and past-deadline semantics, TimeFence-free (categories D then T)

| Field | Content |
|---|---|
| Hypothesis | H-REARM: when a CPU-time timer has expired but its pulse has not yet been delivered, re-arming it (`timer_settime`) **cancels** the pending pulse (and a past absolute monotonic deadline fires only at the next delivery point, not immediately). Under this hypothesis the governor's per-entry re-arm erases budget pulses, which matches the frozen S1 logs (66-70 % of windows without a PULSE). The alternative (stale pulse is delivered) would not. |
| Purpose | decide between the model switches `stale_delivered` and `rearm_immediate`; these change S1 from about 200 to about 900 permille |
| Exact configuration | a new standalone program (to be written, host-built and hashed **before** the request; not written yet): one process, hog loop; CPU timer armed for 5 ms CPU; a monotonic timer fires at `t_expiry + offset` and re-arms the CPU timer (offsets -2, +0.5, +2, +5 ms, relative to the predicted CPU expiry); a second series arms an absolute monotonic timer already in the past |
| Independent variables | re-arm offset; pending vs not pending at re-arm; absolute-past vs relative |
| Dependent variables | pulses received per arm, lateness of each pulse versus CPU expiry, count of arms with no pulse |
| Samples / duration | 4 offsets x 200 trials, each at most 50 ms: under 1 minute of runtime; total packet under 5 minutes |
| Acceptance | counts and lateness recorded for all cells; a clear yes/no per cell for "pulse delivered after re-arm" |
| Expected outcome | the pulse is lost in the cells where re-arm follows expiry before delivery, if H-REARM holds |
| Failure conditions | any trial exceeds 1 s; guest unresponsive; received pulse-record count exceeds arm count (tool bug) |
| Cleanup | process exits by itself; remove the program from the guest directory it was copied to; verify with `pidin` that none remain |
| Evidence | `results/qnx-gate/<ts>_xp2_rearm/` raw CSV, summary, SHA-256 |
| Approval | D (copy the binary) and T (run it); both separate. The program does not start `timefenced`. |

## XP-3  Existing `timer_probe2` rows: idle, spin, cpu-xproc, exits (existing AR-3 and AR-5; categories D and T)

| Field | Content |
|---|---|
| Hypothesis | H-VM: the delay appears only when the vCPU executes without VM exits. H-GK: the delay is a guest-kernel timer tolerance. Rows: idle (control), spin, cpu-xproc, and an `exits` row (a loop forcing VM exits, for example by `cpuid`), plus the monotonic HRT variant (AR-5) |
| Purpose | split stage 2 (kernel) from stage 3 (hypervisor) of `LATENCY_BUDGET.md`; evaluate B and D3 |
| Exact configuration | the prepared tool and the exact lines printed by `run_one.sh --dry-run`, as in AR-3 and AR-5 (not re-typed here; the packet is not changed) |
| Independent variables | load type (idle / spin / cpu-xproc / exits); timer clock (CPU-time vs monotonic; tolerance on / off) |
| Dependent variables | lateness distribution (mean, p50, p90, p95, p99, max), missed samples |
| Samples / duration | AR-3 rows `p2a_mono_idle`, `p2a_mono_spin`, `p1_cpu_xproc_spin`, `p2a_mono_spin_exits`, each with a 120 s limit (the packet says about 10-20 s used), plus the AR-5 monotonic-HRT row; sample count per row as set by the tool (to be quoted from the dry run in the request) |
| Acceptance | every row finishes with its evidence directory; `missed_samples = 0` |
| Expected outcome | if H-VM: idle exact, spin about 10 ms, exits near 1 ms. If H-GK: exits row also late. If the HRT row matches the idle row on a monotonic timer, D3 is viable |
| Failure conditions | per AR-3: first anomaly stops the batch; `missed_samples > 0`; guest freeze (the in-guest watchdog cannot act in that case) |
| Cleanup | remove `/tmp/tf-blocker` files created by AR-1; list the directory before and after |
| Evidence | `results/qnx-gate/<ts>_timer_probe2/<label>/` |
| Approval | AR-1 (D), AR-3 (T), AR-5 (T). Same as the earlier packets; not modified here. |

## XP-4  Delivery-grid phase stability (analysis of XP-3 logs; category H after XP-3)

| Field | Content |
|---|---|
| Hypothesis | H-PHASE: in the busy case the delivery instants lie on a grid with stable phase (sigma <= 500 us over minutes), as the community diagnostic suggested (period 10.34-10.48 ms) |
| Purpose | the go/no-go for D2 (phase-locked arming); the model passes S2 only if sigma <= about 500 us |
| Exact configuration | host-only awk/C analysis (script to be written; it reads the XP-3 logs read-only); a longer 600 s spin row can be requested separately, same approval category as AR-3 |
| Variables | window of time (first minute vs the rest); idle vs busy |
| Samples / duration | all XP-3 samples; analysis under 1 minute |
| Acceptance | phase sigma and drift per minute reported with a confidence statement; the grid period with its spread |
| Expected outcome | sigma about 50-100 us (D2 viable) or sigma > 2 ms (D2 rejected) |
| Failure conditions | not enough samples; phase wanders linearly (drift): then a tracking loop would be needed, which is a new design question |
| Cleanup | none |
| Evidence | `results/qnx-gate/<ts>_xp4_phase/` |
| Approval | H for the analysis; the data requires XP-3 first |

## XP-5  Two-vCPU clone probe (existing AR-4; categories V, D, T)

| Field | Content |
|---|---|
| Hypothesis | with a second vCPU, a spin poller or a timer on the idle CPU is not delayed (C-spin feasibility); also tests whether a second CPU changes the delivery delay |
| Purpose | feasibility of C-spin; cross-check on the hypervisor cause |
| Exact configuration | AR-4 as written (throw-away clone `timefence-qnx-2vcpu-diag`, rows D0-D4); the VM port conflict noted in AR-4 must be resolved by the owner first |
| Samples / duration | as AR-4; under 30 minutes |
| Acceptance, failure | as AR-4. A frozen clone is recovered by powering off that clone only; never the running `timefence-qnx` |
| Cleanup | power the clone off; no change to the production VM |
| Evidence | `results/qnx-gate/<ts>_timer_probe2_2vcpu/` |
| Approval | V (clone start / settings) and D, T. A forced power-off of the clone needs its own approval, as in AR-4 |

## XP-6  QEMU/KVM control (alternative hypervisor; categories V and a download decision)

| Field | Content |
|---|---|
| Hypothesis | the delay is specific to VirtualBox NEM/WHP; the same QNX image under KVM shows delivery within 1-2 ms |
| Purpose | separate hypervisor from guest-kernel (H, and the decision whether the project needs a different supported platform) |
| Exact configuration | repository scripts `run_qemu.sh` / `deploy_qemu.sh` on WSL (`/dev/kvm` is present); same `timer_probe2` rows as XP-3. **Whether the QNX image and tools can be reused without any download or installation was not checked.** Any package installation (for example `qemu` via `apt`) is a separate request. |
| Samples / duration | as XP-3 rows, plus a VM start; under 1 hour |
| Acceptance | rows complete; comparison table VirtualBox vs KVM |
| Expected outcome | KVM: spin lateness about 1 ms (if H-VM), or about 10 ms (if H-GK) |
| Failure conditions | QNX does not boot or cannot get a network; stop and report |
| Cleanup | stop QEMU; delete only files this packet created; no change to existing VMs |
| Evidence | `results/qnx-gate/<ts>_qemu_control/` |
| Approval | V; `apt`/download needs its own yes (rule: ask before apt or downloads) |

## XP-7  `SCHED_SPORADIC` baseline (existing AR-8; categories D, T; criteria first)

| Field | Content |
|---|---|
| Hypothesis | the kernel's own budget mechanism meets a stated cap under the same guest delay |
| Purpose | candidate E; a different product claim |
| Exact configuration | existing `s11_apply` (dry-run by default, `--apply` is a separate act); **the owner must set the criteria first** (period, budget, replenishments); my tooling adds none |
| Samples / duration | to be set with the criteria |
| Acceptance / failure | the owner's criteria |
| Cleanup | undo the scheduling policy by terminating the test process; no system-wide change |
| Evidence | `results/qnx-gate/<ts>_s11/` |
| Approval | owner criteria + D + T |

## XP-8  Trace for stage separation (category T, a tracer on the guest)

| Field | Content |
|---|---|
| Hypothesis | timer interrupt and pulse timestamps can be extracted from the kernel trace for stages 2-6 of `LATENCY_BUDGET.md` |
| Purpose | stage-by-stage timing without changing production code |
| Exact configuration | `tracelogger` for at most 30 s around one XP-3 spin row; the exact command lines, trace buffer size and output path must be stated in the request; **tracelogger is not approved** |
| Samples / duration | one row; trace under 30 s |
| Acceptance | a trace file whose timestamps cover the timer events |
| Expected outcome | the interval between timer expiry and interrupt entry if the guest kernel sees it at all |
| Failure conditions | trace buffer overflow; guest slows (tracing itself perturbs timing); results must be flagged as perturbed |
| Cleanup | stop the tracer, delete the trace only after copying and hashing it |
| Evidence | `results/qnx-gate/<ts>_xp8_trace/` |
| Approval | T (tracer start) |

## XP-9  Native hardware (existing AR-11; category N)

| Field | Content |
|---|---|
| Hypothesis | with no hypervisor, design A passes S2 and S1-hard |
| Purpose | the primary recommendation (candidate G) |
| Exact configuration | per `NATIVE_HARDWARE_READINESS.md`: blocked, no suitable hardware or install plan is approved; no disk or USB write is permitted |
| Acceptance | the frozen criteria, three runs |
| Approval | N, plus G for the governor start |

## XP-10  Instrumented S1 and S2 re-run (categories D, T, G; after F1)

| Field | Content |
|---|---|
| Hypothesis | the observability patch F1 (pulse lateness, arm counts, stale and cancelled arms) turns the S1 mystery (no PULSE in 66-70 % of windows) into a measured cause |
| Purpose | confirm or refute H-REARM inside the real governor |
| Exact configuration | the standard S1 and S2 scenario, unchanged thresholds, with F1 counters; F1 is **not applied**; applying it is an AQG-gated source change (governor, `deep`) |
| Samples / duration | the frozen protocol: three runs |
| Acceptance | counters present in every window; no change to the pass criteria |
| Failure conditions | any change of the measured quantities vs an uninstrumented run beyond noise (a perturbation check is part of the packet) |
| Cleanup | stop `timefenced` in the standard way; remove deployed files |
| Evidence | `results/qnx-gate/<ts>_xp10_instrumented/` |
| Approval | the user must approve `docs/STARTUP_REPORT.md` first (a standing rule); then D, T, G |

## Not requested, to be explicit

No packet asks for: changing a frozen threshold; a hidden retry; a VM reset; a system-wide scheduler change; installing or upgrading QNX; changing kernel configuration; committing or pushing. If a packet needs one of these, it must be raised as a new request.
