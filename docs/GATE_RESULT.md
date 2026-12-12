# Feasibility gate result (Phase G)

Date: 2026-12-08. Gate definition: [GATE.md](GATE.md), criteria and decision rules fixed on 2026-12-08 **before** any spike ran.
They were **not** edited in this phase (only a path note and a pointer to this file were added to GATE.md; no criterion, threshold or rule changed).

## STATUS NOW (2026-12-10, post-validation): NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.

Governor lifecycle, resource-manager and selected control paths passed three runs. The pre-registered CPU-budget efficacy criteria S1 and S2 failed in all three runs.
The feasibility gate A-D passed 3/3 on this guest (1 vCPU, VirtualBox 7.2.22 NEM/WHP, QNX 8.0.0); a gate pass does not imply S1/S2 pass (the gate recorded B6 overshoot of about 9 ms p50 without gating it).
Multicore remains BLOCKED. No native-hardware or multicore claim is supported. S9 has been added to the harness and compiled but never executed. Patchset content verification and aggregate QSC registration are separate facts (content verified 233/233; aggregate not registered, user-only).
Offline root-cause analysis: `results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md` (most likely coarse timer-event delivery on this guest; not proven). Requirement map: [TRACEABILITY.md](TRACEABILITY.md).
Later the same day a TimeFence-free idle-versus-busy timer probe on the same guest showed the coarse (about 10.4 ms) delivery only while the vCPU is busy (idle: mostly 0 to 2 ms): `.../community_timer_diagnostic_20261210_144137/`. Observed, not a root cause; no governor was started; the status above is unchanged.

## UPDATE 2026-12-10 (product RC1 on the same guest; the gate criteria below are unchanged)

The full governor was built and run on the same 1-vCPU QNX 8.0 guest (VirtualBox 7.2.22, NEM/WHP). Three complete runs of the product suite: harness clean, no stop condition, restore failures 0;
control path, enforcement, restore, MODIFY and leak detection PASS x3. **The pre-registered product criteria S1 (25 %/10 ms victim miss <= 10 permille: measured 881-904) and S2 (p99 overshoot <= 2 ms:
measured 9.56-10.26 ms) FAIL x3**; they were not tuned. Multi-core remains BLOCKED (2-vCPU timer stall) and nothing here is a native-hardware result.
See [RESULTS.md](RESULTS.md), [LIMITS.md](LIMITS.md) and `results/qnx-gate/2026-12-10_product_rc1/three_run_evidence_20261209_234906/RUN_SUMMARY.md`.

## UPDATE 2026-12-09 (supersedes the BLOCKED status below for the evaluated environment)

**Status: ALL PRE-REGISTERED CRITERIA PASS in 3/3 complete runs on a real QNX 8.0 guest - with the caveats listed here. No criterion or threshold was changed.**
Evidence: [results/qnx-gate/2026-12-09_win_vbox_run1/](../results/qnx-gate/2026-12-09_win_vbox_run1/) (`gate-summary.md`, `results.json`, raw logs).

| Criterion | Result | Note |
|---|---|---|
| A1 A2 A3 A4 | PASS x3 | A2 ratio 959/968/964 permille over 1.15-1.17 s; CPU-clock tick 1 ms |
| B1 B2 B3 B4 B5 | PASS x3 | B2 20/20 (relative) and 20/20 (absolute, INFO) |
| B6 | recorded | overshoot p50 about 9 ms, max 10-19 ms for a 20 ms budget (VM-specific) |
| C1 C2 C3 | PASS x3 | root; 3/3 tids; demote and restore verified two ways |
| C4 | recorded | non-root: EPERM at `open(/proc/<pid>/ctl)`; `SchedSet` error code itself not reached |
| D1 D2 D3 | PASS x3 | |

Per the GATE.md decision rules (A, B, C pass; D passes) the planned architecture applies **for this environment**. Environment and limits:
VirtualBox 7.2.22 on Windows 11 using the **NEM/WHP backend** (not native VT-x), guest `QNX 8.0.0 2026/10/30-09:10:05EDT`, **1 vCPU**.
With the image's default **2 vCPUs the guest did not deliver timer wake-ups while another CPU was busy** (Spike A timed out with no output; kept as
`spike-a_2vcpu_attempt1_timeout.log`), so nothing here covers multi-CPU behaviour. SDP: 233/233 applicable `patchset806` pins verified installed (SHA-512 of every asset),
but the `patchset806` aggregate marker is not registered in QSC. These runs are not hardware results and the overshoot numbers must not be quoted as QNX performance.
This update is the assistant's evaluation of the logs against the frozen criteria; the owner should confirm it before the full governor is started.

*The text below is the 2026-12-08 record, kept unchanged as history.*

## **BLOCKED — QNX execution evidence unavailable**

No QNX 8.0 target exists on this machine, so no spike could be compiled or run. There is no GO, no NO-GO and no selected path.
Nothing in this file is an estimate of what the spikes will show.

### Why it is blocked (each item verified in this phase)

| Needed for the gate | State | Evidence |
|---|---|---|
| QNX SDP 8.0 (`qcc`, `~/qnx800/qnxsdp-env.sh`) | absent | `results/environment/2026-12-08_wsl_kinwise-ubuntu_run3.txt`: `qcc MISSING`, `~/qnx800/qnxsdp-env.sh MISSING`, exit 2 |
| `mkqnximage` | absent | same file |
| QEMU (`qemu-system-x86_64`, `qemu-img`) | absent | same file |
| A booted QNX 8.0 guest | none | no image directory exists |
| Spike binaries | none built | `build/qnx/` does not exist |

### Per-criterion status (copied from GATE.md; every row is NOT RUN)

| Criterion | Spike | Status | Raw evidence |
|---|---|---|---|
| A1 `clock_getcpuclockid(other pid)` returns 0 | A `spike_governor` | **NOT RUN** | none |
| A2 (frozen 2026-12-09) wall span T > 1e9 ns, 5C >= 4T, C <= T + CPU-clock tick, complete run, 12 samples x 100 ms | A | **NOT RUN** | none |
| A3 invalid pid gives nonzero (code recorded) | A | **NOT RUN** | none |
| A4 read after exit fails (code recorded) | A | **NOT RUN** | none |
| B1 `timer_create` on another process's CPU clock returns 0 | B `spike_timer` | **NOT RUN** | none |
| B2 pulse within 5 s in 20/20 trials | B | **NOT RUN** | none |
| B3 second timer on the same clock fails `EAGAIN` | B | **NOT RUN** | none |
| B4 `timer_create` succeeds again after `timer_delete` | B | **NOT RUN** | none |
| B5 disarmed timer delivers no pulse | B | **NOT RUN** | none |
| B6 overshoot distribution (recorded, not pass/fail) | B | **NOT RUN** | none |
| C1 enumeration finds `threads + 1` tids | C `spike_sched` | **NOT RUN** | none |
| C2 `SchedSet(prio=1)` on each thread, verified two ways | C | **NOT RUN** | none |
| C3 restore verified the same way | C | **NOT RUN** | none |
| C4 non-root error code recorded | C | **NOT RUN** | none |
| D1 `MsgRegisterEvent` + `procmgr_event_notify_add` succeed | D `spike_notify` | **NOT RUN** | none |
| D2 CREATE and DEATH pulses carry the child pid | D | **NOT RUN** | none |
| D3 no pulse after `procmgr_event_notify_delete` | D | **NOT RUN** | none |

### Decision rule outcome

| Rule (from GATE.md) | Applies? |
|---|---|
| A, B, C pass → planned event-driven architecture | cannot be evaluated |
| A passes, B fails → polling fallback | cannot be evaluated |
| C fails → hard SIGSTOP only | cannot be evaluated |
| D fails → `tf run` only | cannot be evaluated |
| A fails, or (B and polling fail) and C fails → NO-GO | cannot be evaluated |

**Selected path: none.** The full governor must not be started (rule from the Phase-2 brief and from GATE.md).

### Raw evidence inventory (`results/qnx-gate/`)

Empty by design apart from its README. Every file that will ever be placed there must be a verbatim capture from a real QNX 8.0 target
(source hash, build command and output, `uname -a`, `clock_getres`, QEMU command line, run output, exit status, errors, a result line, and
limitations). Failed runs are kept. No simulated, emulated-on-Linux or estimated result may be placed there.

### What changed since the gate was written (no criterion changed)

Phase-2 research (see [COMPETITIVE_AUDIT.md](COMPETITIVE_AUDIT.md)) found that the kernel `SCHED_SPORADIC` policy is the existing QNX 8.0
mechanism for capping a thread's CPU use, and a QNX engineer names it (with per-thread CPU clocks) as the 8.0 answer to "APS is gone".
GATE.md does not compare TimeFence against it. A **baseline spike** (proposed "Spike E", cross-process `SchedSet` to `SCHED_SPORADIC`) is
recommended in [READINESS_DECISION.md](READINESS_DECISION.md) as an *additional* pre-registered item. It adds evidence; it does not
alter A-D or the decision rules above.

### Phase-3 re-check (2026-12-08, 16:14Z onward): still BLOCKED, no criterion changed

- SDP re-inspected (`results/environment/2026-12-08_wsl_kinwise-ubuntu_run8_sdp_state.txt`): no `~/qnx800`, no `qnxsdp-env.sh`, no `qcc`/`mkqnximage`, no QNX installer or archive anywhere in WSL or on the Windows side. QEMU 8.2.2 is installed (run7), which is a different milestone from QNX.
- Every criterion is still **NOT RUN**. The desk review found and fixed three spikes that were weaker than their criteria (A2, B2 and C1) before any run; see the Phase-3 note in [GATE.md](GATE.md) and risk T24. The criteria and thresholds are unchanged. A2's interpretation was frozen on 2026-12-09, before any QNX execution (see the A2 freeze note in [GATE.md](GATE.md)): a measured wall span strictly greater than 1,000,000,000 ns (default 12 samples x 100 ms), CPU delta between 80 % of the span and the span plus one CPU-clock tick. That is enforced by host-tested code only; the freeze is not a measurement and not QNX validation. No A2 measurement exists.
- The later brief's spike descriptions differ from the pre-registered A-D (risk T25); the pre-registered ones stand. `SPAWN_HOLD` admission is not part of this gate.
- Host tests of the decision logic are not QNX evidence and are not counted in any row above.

### To unblock

See [ENVIRONMENT_AUDIT.md](ENVIRONMENT_AUDIT.md) (user actions) and [READINESS_DECISION.md](READINESS_DECISION.md) (sequence).

### Phase-4 resumption check (2026-12-08T20:36Z, WSL clock)

SDP arrival re-checked (`results/environment/2026-12-08_wsl_kinwise-ubuntu_run9_sdp_arrival_check.txt`): still no `~/qnx800`, `qnxsdp-env.sh`, `qcc`, `mkqnximage` or installer anywhere checked. **Gate: still BLOCKED.** No `qcc` compile, no spike cross-compile, no image, no guest, no spike run, no measurement. Criteria and thresholds, including the frozen A2 interpretation, are unchanged.

## Run 10: Software Center installed; SDP NOT installed (2026-12-09)

- Software Center 2.0.4 is installed (`/home/kinwise/qnx`) and its GUI runs under WSLg. **The SDP is not installed:** `/home/kinwise/qnx800` is empty; the earlier "231 packages installed" operation was a **phantom (metadata-only) install**; `com.qnx.qnx800.patchset806` (8.0.6.00398T202611040724L) is offered by the catalogue but was not requested or installed. Raw: `results/environment/2026-12-09_sdp_post_install_audit_phantom_install.txt`.
- Milestones: Software Center installed PASS; base SDP files BLOCKED; SDP 8.0.6 patchset BLOCKED; `qcc`/compile-link/image/boot/spikes BLOCKED; gate **BLOCKED**. No QNX execution evidence exists.
