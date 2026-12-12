# ARCHITECTURE_EVALUATION — Candidates A to H against the frozen S1 and S2 criteria

Written for: the TimeFence owner / engineering lead.

Frozen criteria (unchanged): S1 victim miss <= 10 permille at 25 %/10 ms; S2 p99 overshoot <= 2 ms at 25 %/100 ms. Observed on the current guest (QNX 8.0.0, VirtualBox 7.2.22 NEM/WHP, 1 vCPU): S1 881-904 permille (adaptive and hard), S2 p99 9.56-10.26 ms, three runs each, all failing.

Every "model" statement below is **HOST SIMULATION** (`MODEL_RESULTS.md`). Every "QNX" statement is either from the QNX 8.0 headers/documentation that were read, or from frozen target evidence, and is marked as such. Nothing here was run on the guest. No approval to do so exists.

Classification vocabulary (as required): PROVEN VIABLE, PROMISING BUT UNVALIDATED, REQUIRES QNX TARGET VALIDATION, REQUIRES NATIVE HARDWARE, UNSUPPORTED, REJECTED. **No candidate is PROVEN VIABLE**: that label needs a passing run on the target, and there is none.

## 0. The two constraints every candidate must meet

1. **S2 needs q99(delivery delay D) + L <= 2 ms** (`MATHEMATICAL_MODEL.md`). Any architecture that *waits for an event the platform delays* inherits the delay. The observed S2 tail (about 10 ms) is more than 4x over.
2. **S1 needs D <= 5.5 ms at every window** (hard-mode bound; model cliff between 5 and 6 ms). Adaptive mode has a second, delay-independent floor (M6: 107 permille in the real core simulation, 0 in hard mode) because it leaves the hog runnable at low priority.

So a candidate can only pass by one of: (a) removing the delay, (b) predicting the delay, or (c) giving the CPU back early and disclosing the loss (not an acceptable pass of "S2 without weakening" unless the user says so).

## 1. Summary table

| Cand. | Idea | S2 (model) | S1 (model) | QNX 8.0 support | Cost / blast radius | Classification |
|---|---|---|---|---|---|---|
| A | existing: CPU-time timer + SIGEV_PULSE, re-arm in `evaluate()` | p99 10.30 ms, 0 % pass | 190-469 permille | in use | none | **Baseline. Proven failing on the current guest. Whether it passes elsewhere: REQUIRES NATIVE HARDWARE** |
| A' | A with windows on nominal boundaries (E3) | p99 10.29 | unchanged; hog share 75 % vs 50 % at 5 ms delay | trivial | governor accounting (sensitive) | **REJECTED** (no effect on criteria, weakens cap) |
| B | high-resolution timers (`TIMER_TOLERANCE`, HRT) | identical to A if the delay is not guest-kernel quantisation | same | tolerance is accepted on monotonic timers only; **CPU-time timers returned EINVAL** (frozen evidence) | small | **REQUIRES QNX TARGET VALIDATION**; expected no gain if the cause is the hypervisor |
| C-poll | enforcement by polling the CPU clock | p99 8.34-8.75 ms (worse or equal) | not better | supported (`clock_gettime(CLOCK_THREAD_CPUTIME_ID)` / process CPU clock) | a poller thread; wakeups are timer-delayed too | **REJECTED** |
| C-spin | poller spinning on a second CPU | p99 0.00 ms, 100 % pass; burns one whole core | n/a | needs a 2nd CPU and cross-CPU enforcement latency (IPI) unknown | needs 2 vCPUs, wastes a core, changes the product claim | **UNSUPPORTED on the current 1-vCPU target; REQUIRES QNX TARGET VALIDATION on a 2-vCPU VM; not a general product design** |
| D1 | A + guard band (enforce early by G) | G=8 ms: p99 2.29 (still fails); G=10.4: 0.00 | unchanged (190) | trivial | mean budget under-use 3.1 ms at G=8, 5.2 ms at G=10.4 (of 25 ms); 90 % windows early | **REJECTED as a way to pass**; permitted only as a disclosed, two-sided-reported operating mode |
| D2 | phase-locked arming: learn the delivery grid, aim the arm so the delay lands on the stop point | p99 1.62 ms at sigma 50 us (100 % pass); 2.58 at 500 us; fails if no grid | hard mode 0-4 permille (pass); adaptive cannot pass | only needs monotonic timers + CPU clock reads (supported); **the grid itself is an unproven property of the guest** | governor timer logic (sensitive); risk of early enforcement; must be reported two-sided | **PROMISING BUT UNVALIDATED. Needs target evidence that a stable phase exists.** |
| D3 | monotonic (HRT-capable) timer armed for the wall-clock bound of remaining budget, plus a CPU-clock read at fire | at best = D2/B depending on the probe | same | monotonic timers accept tolerance (header-checked; target not tried) | small to medium | **REQUIRES QNX TARGET VALIDATION** (probe `timer_probe2`, not run) |
| E | scheduling-aware: kernel `SCHED_SPORADIC` as the cap | not modelled (kernel replenishment timers may carry the same delay) | not modelled | documented in QNX 8.0 as the kernel's per-thread budget mechanism; APS is **not** in 8.0 | different mechanism and different product claim; the criteria were defined for TimeFence's own governor | **REQUIRES QNX TARGET VALIDATION** (baseline S11, criteria not yet set by the owner) |
| F | kernel-assisted (a kernel hook, in-kernel CPU budget, or a custom timer path) | would remove stages 2-6 if the delay were in a user-visible path; it is not, if the cause is the hypervisor | same | **no supported user-written kernel extension on QNX 8.0**; changing kernel configuration is outside this mission | very high | **UNSUPPORTED** here |
| G | native hardware (x86 or ARM, no hypervisor) | model: with a 1 ms tick, S2 p99 1.00 ms and S1 0 permille pass | adaptive: depends on the M6 floor | n/a | needs a machine; a USB/disk install is not approved | **REQUIRES NATIVE HARDWARE** |
| H | other hypervisor (QEMU/KVM, VMware, Hyper-V Gen2) | same as G if the delay is VirtualBox-specific | same | QNX 8.0 images run on QEMU (repo has `run_qemu.sh`); `/dev/kvm` exists in WSL | a VM and config change (needs approval) | **REQUIRES QNX TARGET VALIDATION**; a cause-isolating control, not by itself a product fix |

## 2. Candidate detail

### A: existing design (baseline)

*What it is.* Per-process CPU-time timer with `SIGEV_PULSE` (prio 40) re-armed in `evaluate()`; an absolute `CLOCK_MONOTONIC` deadline timer for window rolls re-armed after every governor entry; enforcement `SIGSTOP`/`SIGCONT` (hard) or priority 1 (adaptive).

*Evidence.* The host core is exhaustively tested (58.9 M checks, 44 governor mutants: 42 killed, 2 equivalent, 0 surviving). On the target it fails S1 and S2 for a reason that is not in the logic: in the model with ideal timers it meets both criteria; with delivery delay it fails exactly like the target.

*New observation.* In the frozen S1 logs, 66-70 % of windows contain neither a PULSE nor an ENFORCE: enforcement is mostly **absent**, not just late. The existing logic cannot be blamed for that until the kernel behaviour of re-arming an expired but undelivered CPU timer is known (the model's `rearm`/`stale` switches change S1 from about 200 to about 900). This is the single most useful unknown to resolve (packet XP-2).

*Classification.* The code is correct as a host-validated logic unit. As a product on this guest it is **proven failing**. Whether it passes on any other platform is unknown: **REQUIRES NATIVE HARDWARE**.

### A': nominal windows (E3)

See `WINDOW_DRIFT_ANALYSIS.md`. No effect on S1/S2, and it weakens the CPU cap under large delay. **REJECTED.**

### B: high-resolution timers

Facts: `TIMER_TOLERANCE` on CPU-time timers returns `EINVAL`; `TIMER_PRECISE` had no observable effect; the independent probe `nanosleep(1 ms)` returned a p50 of 10.3 ms when the CPU was busy, with the host timer resolution at 0.977 ms. A 1 ms vs 10 ms difference rules out coarse guest tick quantisation as the whole story (tick 1 ms is passing in the model), and points at the delivery path. B can only help if the 10 ms is a *guest-kernel timer tolerance* artefact (coalescing), which the mono-HRT probe (`timer_probe2`, built and hashed, **never run**) is designed to distinguish. The model gives B no advantage under G1 (identical to A). **REQUIRES QNX TARGET VALIDATION**; do not expect a gain.

### C: CPU-time enforcement by polling

C-poll: a periodic poller reads the CPU clock and enforces. Its wake-ups are timer events too, so they are delayed by the same mechanism; the model gives p99 8.75 ms (worse than a pulse) and, with lookahead, early enforcement in 8 % of windows and still 8.34 ms. **REJECTED.**
C-spin: a spinning poller on a second CPU is the only reactive design that passes in the model (p99 0.00 ms, under-use 0.9 ms of 25 ms because of the polling period). It occupies a whole core, which contradicts the product's purpose (bounding the CPU use of a process on a *shared* CPU), and it is impossible on 1 vCPU. **UNSUPPORTED on the current target.**

### D: hybrids

* **D1 guard band.** A guard `G` only moves the mean, not the spread. For the observed delay D ~ U[0, 10.4 ms], p99 <= 2 ms requires `G = 0.99*10.4 - 2 = 8.3 ms`. The model confirms: G=8 ms gives p99 2.29 ms (still failing) at a mean under-use of 3.07 ms; G=10.4 ms passes S2 but in 90.5 % of windows enforces early and gives away 5.2 ms of the 25 ms budget on average. That changes what the criterion measures. **REJECTED as a pass-maker.** If ever shipped it must be a documented mode that reports both overshoot and under-use. A self-measured guard (q 0.99) is worse (p99 3.66 ms, 30 % pass, under-use 4.66 ms).
* **D2 phase-locked arming.** If delivery is aligned to a stable grid (the busy-loop period was measured at 10.34-10.48 ms in the community diagnostic, idle nearly exact), the governor can learn the phase from its own observed timer firings and arm each budget timer so that the grid point lands just after the expected exhaustion, then stop the hog by a monotonic timer at the predicted instant. Model: sigma 50 us -> S2 p99 1.62 ms (100 % pass), S1 hard 0-4 permille (pass); sigma 500 us -> 2.58 ms (84 %); sigma 2 ms -> fail; no grid -> baseline. **Caveats:** (i) the first window of each run is not phase-locked (max about 10.25 ms; the frozen statistic of 99 windows ignores one outlier under `i=int(0.99*n+0.5)` but this must be disclosed); (ii) adaptive S1 cannot pass; (iii) the frozen S1 logs show missing pulses, which the delay model for D2 does not describe, so the claim that D2 would handle the real S1 regime is **not supported**; (iv) enforcement before exhaustion within the tick is allowed by the product definition, but any earlier must be counted. **PROMISING BUT UNVALIDATED.**
* **D3 monotonic HRT-armed detection.** Arm a monotonic timer for the *wall-clock* bound of the remaining budget (CPU time cannot be consumed faster than wall time, so this never fires late relative to exhaustion *if* the timer is on time), and read the CPU clock at fire. Conditional on probe 2b. **REQUIRES QNX TARGET VALIDATION.**

### E: scheduling-aware

`SCHED_SPORADIC` is QNX's in-kernel per-thread budget (replenishment period, initial budget, low priority, max replenishments). APS, the partition scheduler, is not part of QNX 8.0. This is a different product design: not the governor, not claiming the criteria S1/S2 which were set for the governor. Its replenishment is itself timer-driven, so it may or may not suffer the same delivery delay; this is unknown and not modelled. It is worth a baseline run (the repo's S11 tooling exists, unfrozen and unrun; the owner has not set criteria for it). **REQUIRES QNX TARGET VALIDATION.** It must not be described as a hard reservation or as an APS replacement.

### F: kernel-assisted

An in-kernel enforcement path would remove the user-space dispatch (stages 4-6) but not stage 3, if the delay is in the virtual timer. QNX 8.0 offers no supported way for a customer to add kernel code, and changing kernel configuration is outside this mission. **UNSUPPORTED.**

### G: native hardware

If the delay is a VirtualBox NEM/WHP property (the VirtualBox issue about a busy, exit-free vCPU not being interrupted for about 10 ms), a bare-metal tick of 1 ms would give S2 p99 about 1.0 ms and S1 hard 0 permille in the model, with the existing code. This is the only candidate that needs no code change. It is **not available now** (no suitable hardware or install plan is approved; `NATIVE_HARDWARE_READINESS.md` in the blocker folder). **REQUIRES NATIVE HARDWARE.** It would still leave adaptive-mode S1 to be measured (the M6 floor).

### H: another hypervisor

A control with the same guest image on QEMU/KVM (or Hyper-V) would separate "VirtualBox NEM" from "QNX guest kernel" as the cause. If the delay disappears, the cause is the hypervisor and G becomes credible (and the project could define a supported virtual platform). If it persists, the cause is in the guest kernel and B/D3/E become the main lines. It changes the evaluation platform, not the product. **REQUIRES QNX TARGET VALIDATION** (a VM configuration change, own approval category).

## 3. Distinctions required by the mission

| Question | Mathematically feasible | Supported by QNX | Proven by host simulation | Proven on the current guest | Proven on native hardware |
|---|---|---|---|---|---|
| A passes S1/S2 | only if D is small (D <= 5.5 ms for S1; q99(D)+L <= 2 ms for S2) | yes (in use) | passes only with delay <= those bounds, i.e. not under G1 | **no: fails S1 and S2 x3** | not tested |
| B reduces D | only if D is a guest-kernel tolerance | monotonic only, CPU timers EINVAL | no effect under G1 | not tested | not tested |
| C-poll passes | no (same delayed wake-up) | yes | no | not tested | not tested |
| C-spin passes | yes, with 2 CPUs | hardware-dependent | passes, at a core's cost | impossible (1 vCPU) | not tested |
| D1 guard passes S2 | yes, only with G >= about 8 ms and disclosed loss | yes | passes at G=10.4 ms, with 5.2 ms mean under-use | not tested | not tested |
| D2 passes S1-hard and S2 | yes if a stable phase exists | yes (monotonic timers) | passes if sigma <= 500 us; fails otherwise | **not tested; phase stability unmeasured** | not tested |
| D3 | yes if timers are on time | probably | n/a | not tested | not tested |
| E | unknown | yes (kernel feature) | not modelled | not tested | not tested |
| G | yes (tick 1 ms satisfies both) | yes | passes in the model | n/a | **not tested** |
| H | same as G if the cause is hypervisor-local | yes (QEMU image) | n/a | n/a | n/a |

## 4. Recommendation (full rationale in `FINAL_ENGINEERING_DECISION.md`)

* **Primary: G, the existing design A unchanged, on a platform with timer delivery of at most about 1-2 ms**, preceded by the cause-isolation packets that tell whether the current guest can be that platform (H, probe 2b).
* **Fallback: D2 phase-locked hard-mode arming, behind an explicit gate**: not implemented until the target shows a stable delivery phase (packet XP-4).
* Not recommended: C-poll (worse), C-spin (needs a core), D1 as a pass (gives budget away), A' (no effect), F (unsupported).
* Neither recommendation is proven. If the owner requires a pass on the current 1-vCPU VirtualBox guest with adaptive S1 <= 10 permille, **the model says that may be unattainable on that platform**, and the correct engineering result is then to state so and record the measured limit.
