# ROOT_CAUSE_ANALYSIS.md (Phase 2: ranked hypotheses, proven versus unproven)

Status line, unchanged: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

Read with `ENGINEERING_AUDIT.md` (same directory) for the code paths and my own re-verification of the frozen numbers (V1-V9). Nothing here was run on a target. Platform of every observation: QNX 8.0.0 guest, 1 vCPU, VirtualBox 7.2.22 NEM/WHP. No native or multicore statement is made.

## 1. The failure, stated as precisely as the evidence allows

| Statement | Status | Basis |
|---|---|---|
| S1 and S2 fail in 3 of 3 runs, adaptive and hard | **PROVEN (frozen evidence, re-counted)** | ENGINEERING_AUDIT V3, V4 |
| The governor reacts within about 8 us (hard) / 47 us (adaptive) of dequeuing a budget pulse | **PROVEN (re-computed)** | V6 |
| In hard mode the S2 overshoot is the CPU time consumed *before the pulse is handled* (about 99.95 %) | **PROVEN (re-computed)** | V5, N3 |
| The pulse is handled late relative to the budget, by a delay that is roughly uniform on [0, about 10 ms), median 5.3-5.6 ms | **PROVEN as a description of the data** | V4, V8 |
| Pulse and window events sit on a periodic grid of about 10.37-10.40 ms while the vCPU is busy | **PROVEN as a description of the data** (my own period scan, R 0.32-0.45 against 0.02 expected for random phase) | V7 |
| The same coarse delivery exists with no TimeFence code, for both CLOCK_MONOTONIC and CPU-time timers, and mostly disappears when the vCPU is idle | **OBSERVED** on this guest in a TimeFence-free diagnostic (inherited: `community_timer_diagnostic_20261210_144137/`, not re-run here) | earlier analysis section 7b |
| With exact timers the unmodified governor meets S1 and S2 in a deterministic model; with a 10.38 ms busy grid it fails both and reproduces the S2 distribution | **MODEL RESULT** (inherited: `sim_enforcement.c`; not re-run in this session) | earlier analysis section 5 |

Consequence: **late delivery of the kernel's budget/deadline timer events is sufficient to explain S1 and S2 and no governor defect has been found. Where that delay is introduced is not proven.**

## 2. Ranked hypotheses for *where the delay is introduced*

Ranking is by how well each fits the observations I can name, and by what contradicts it. Probabilities are not computed; the order is a judgment.

| Rank | Hypothesis | Supporting | Contradicting or weakening | Status |
|---|---|---|---|---|
| **H1** | **Hypervisor does not interrupt an exit-free busy vCPU promptly (VirtualBox NEM/WHP).** Guest timer interrupts wait for a host-side periodic wake-up of about 10 ms. | Lateness appears only while the single vCPU runs without halting (idle control ~0-2 ms, busy ~0-20 ms) on **both** clocks; delay support ends near 10 ms (N1); grid period 10.37-10.40 ms; VirtualBox issue #1003 describes the mechanism (third-party, Linux guest, unverified for QNX); 2-vCPU guest stalls timers | earlier notes say pinning the hog to either CPU on the 2-vCPU guest did not help, which a single "timer-vCPU" mechanism does not predict; no busy-with-VM-exits control and no host-side kick has been run; no second hypervisor or native run exists | **most likely, UNPROVEN** |
| **H2** | **Guest kernel configuration (tick/timer programming, `procnto` options) under this hypervisor** | QNX 8 is tickless with per-core timers, default timers are tick-aligned (QNX staff, third-party); busy-dependent behaviour could also come from guest idle/timer logic | tick alignment explains at most about 1 ms, not 10 ms; CLOCK_MONOTONIC and CPU-time timers behave alike (weakens a CPU-timer-specific cause) | **possible, UNPROVEN; not separable from H1 without another hypervisor or a trace** |
| **H3** | **CPU-time timer expiry in the QNX kernel is itself quantised (present natively too)** | nothing direct; declared tick is 1 ms | the coarse delivery also affects `CLOCK_MONOTONIC` and `nanosleep`; the lateness disappears when idle | **weak** (a native run is the only discriminator) |
| **H4** | **Host (Windows) scheduling or timer coalescing of the VirtualBox vCPU thread** | host timer resolution recorded as 0.977 ms; host load not measured during runs | not measured at all | **unknown, cannot be ranked up or down** |
| **H5** | **Kernel raised the pulse on time, the daemon ran late (dispatch or priority)** | the logs cannot show when the kernel raised the pulse | daemon priority 40 > hog 30 > victim 20, `FIXED_PRIORITY` channel, reaction 8-47 us once running, and the same lateness appears with no daemon (TimeFence-free probe) | **unlikely, not excluded** |
| **H6** | **Governor defect (arming arithmetic, accounting, handler)** | none | S2 overshoot is 99.95 % pre-pulse; post-pulse cost is microseconds; host tests, 42/44 mutants (inherited); model with exact timers passes; S3 hard utilisation matches budget plus measured overshoot | **refuted for the handler path; no defect found anywhere on the budget path** |
| **H7** | **Harness or workload distortion** | the follower `tf events --follow` runs at the suite's priority 45 above the hog (inherited, estimated not measured) | control run reproduces the model value (905); identical binaries in control and governed runs; the effect is also seen in the TimeFence-free probe | **not supported** |

## 3. A second, independent limit on S1 (adaptive mode)

Independently of the budget-timer delay, adaptive mode keeps the vCPU busy by design (a demoted hog still runs). If every guest timer is late while the vCPU is busy, the *victim's own* release wake-ups (`clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME)`, `tf_periodic.c:88`) are late too, even with a perfect governor. The inherited model (M6) puts that floor at about 107 permille for adaptive S1 on a 10.38 ms busy grid.

* Status: **MODEL-SUPPORTED, UNTESTED on the target.**
* Consequence if it holds: the adaptive S1 criterion cannot be met by *any* governor on this platform, while the hard-mode criterion (the hog is stopped, so the vCPU goes idle and timers are accurate, F7) is limited only by detection latency.
* It is testable without TimeFence (probe 2a under spin versus a victim-style wake-up pattern) and is part of the experiment matrix to come.

## 4. What I considered and rejected as "fixes"

| Idea | Why it is rejected |
|---|---|
| Arm the CPU timer early by a guard band G >= the grid period | The criterion only counts *positive* overshoot (`o<0 -> 0`, `product_suite_remote.sh:35`). A guard band of about 10 ms would turn S2 into a numeric pass while the hard cap fires up to 10 ms early (40 % of a 25 ms budget). That removes overshoot by creating undershoot, which the metric cannot see. It manufactures a pass and is not proposed. If bounded *undershoot* is ever wanted as a product property, that is a separate decision for the owner with its own criterion. |
| Poll with a periodic monotonic timer | Same grid (CLOCK_MONOTONIC is late alike while busy). |
| Raise governor priority or CPU-pin the daemon | The lateness occurs before the daemon is dispatched; there is no evidence the daemon waits behind anything. Changing priorities system-wide is also outside the mission's authority. |
| Enable high-resolution timers (`TIMER_PRECISE`, `TIMER_TOLERANCE`) for the CPU-time timer | Documented EINVAL on a CPU-time clock (inherited, to be re-checked in the QNX 8 reference during Phase 3); and it targets 1 ms tick alignment, not a 10 ms effect. For the monotonic deadline timer it could be tried as a *measurement* (probe 2b), not as a fix on this evidence. |
| Busy-spin governor | Unbounded busy loop, starves the hog by construction, and is forbidden by the mission. |
| Lower the S1 budget, enlarge windows, relax thresholds | Changes the frozen criteria. |

## 5. What would settle each question (no step here is approved or run)

| Question | Discriminating observation | Needs |
|---|---|---|
| Is the delay a hypervisor property (H1) or a guest-kernel one (H2)? | Same TimeFence-free probe on a **second timer implementation** (native x86_64, or another hypervisor): delay disappears -> hypervisor/host; persists -> guest kernel. | native hardware or another hypervisor (approval class: VM configuration / native) |
| Does exit-free execution cause it? | Busy loop that also produces regular VM exits (the `--exits` approximation in `timer_probe2`) versus a pure spin; optionally a host-side kick. | guest deployment + target execution approval (AR-1, AR-3) |
| Is lateness before or after the guest takes the interrupt? | Guest kernel trace (CI-1 then CI-2): interrupt entry timestamps against timer expiry. It cannot see the hypervisor. | CI-1/CI-2 approvals |
| Does the victim's own wake-up lateness set a floor on adaptive S1 (section 3)? | TimeFence-free victim-pattern probe under a spinning load. | guest deployment + target execution |

## 6. Proven versus unproven summary

| Proven (re-verified from frozen evidence) | Unproven |
|---|---|
| S1/S2 fail x3; numbers re-counted | root cause of the delay (hypervisor vs guest kernel vs host) |
| the delay accrues before the pulse is dequeued; the handler costs microseconds | whether native hardware shows the delay |
| timestamps lie on a 10.37-10.40 ms grid; overshoot is consistent with uniform [0, about 10 ms) | whether the S1 adaptive criterion is reachable by any governor here (M6 is a model) |
| frozen evidence and the five core source files are unchanged since the freeze | any multicore behaviour |

**Smallest change that addresses the *proven* failure:** none exists in the governor. The proven failure is detection latency in kernel timer delivery on this platform. Phase 3 will compare architectures; Phase 7 will prepare the narrowly scoped, separately approvable experiments that can attribute the delay.


## 7. Addendum (Phases 3-8, 2026-12-10, after the host model): what changed in the conclusions

Sections 1-6 above are unchanged. The new work (`MATHEMATICAL_MODEL.md`, `MODEL_RESULTS.md`, `host_model/`) changes three things and leaves the root cause unproven. All model statements are HOST SIMULATION.

1. **The S1 failure is mostly absent enforcement, not late enforcement.** Re-reading the six frozen S1 event logs (`host_model/out/target_s1_regime.txt`): 756-770 windows per 10 s run, of which 65.8-69.9 % contain neither a PULSE nor an ENFORCE; only 30-34 % are enforced; mean consumption per window is 9.4-9.7 ms against a 2.5 ms budget; hog CPU share 72-73 %; window interval p50 about 11.0 ms and p90 about 19.5 ms. This matches the TimeFence-free probe (`nanosleep(10 ms)` p50 11.1 ms, p90 19.8 ms). Section 1 described S1 as late detection; the logs say that in most windows detection never happened inside the window.
2. **Two kernel semantics now decide the S1 regime and are unverified:** (a) whether re-arming a CPU-time timer that has expired but whose pulse has not been delivered cancels that pulse; (b) whether an absolute monotonic deadline already in the past fires at once or at the next delivery point. In the model they move S1 between about 200 and about 900 permille. They are the subject of experiment packet XP-2 (`EXPERIMENT_MATRIX.md`), not approved. Only a family with an arm-relative delivery grid reproduces S1 at about 900 in both modes; it was chosen after seeing the data and does not match the enforced-window share (0.7-43 % against 30-34 %) or the interval distribution. Treat it as a hypothesis.
3. **Quantified bounds.** S2 can pass only if q99(D) + L <= 2 ms (observed q99 about 10 ms). S1 in hard mode can pass only if D <= 5.5 ms (model cliff between a fixed 5 ms and 6 ms). No design that waits for a delayed event can pass S2; a guard band passes only by giving up 3-5 ms of the 25 ms budget on average.

Also settled by the model: window drift (`acct.c:374`) is not a cause (`WINDOW_DRIFT_ANALYSIS.md`); dispatch starvation of up to about 2 ms cannot produce a 10 ms tail (`LATENCY_BUDGET.md`).

Still unproven: the cause of the delay (hypervisor, guest kernel, host); the re-arm semantics above; whether native hardware shows the delay; whether adaptive S1 is reachable on this platform (the model says it probably is not). Recommendation and classification of all candidates: `FINAL_ENGINEERING_DECISION.md`.
