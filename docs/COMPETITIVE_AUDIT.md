# Competitive audit (Phase H)

Research date 2026-12-08, web sources fetched this session. Everything below is either quoted/paraphrased from a page named in the
"Source" column or is labelled as judgement. **No uniqueness claim is made anywhere in this project**, and none should be inferred from this document.

Evidence classes: **[D]** QNX documentation page, **[V-vendor]** vendor product/press page (marketing, unverified claims), **[F]** QNX staff forum post
(authoritative about intent, not a spec), **[T]** third-party hackathon page (self-reported), **[J]** my judgement, **[N]** not researched / not verified.

## 1. What QNX 8.0 already offers

| Mechanism | What it is | Source | Class | Overlap with TimeFence |
|---|---|---|---|---|
| **Adaptive Partitioning (APS)** | Guaranteed minimum CPU percentages per partition (QNX 6.x/7.x). **Not available in QNX 8.0**: "it doesn't fit with the new scheduler design, which guarantees constant time, low-latency, scheduling". The same QNX engineer says the "only real use case is to prevent high-priority threads from going rogue, which can be achieved through other means available in SDP 8 (sporadic scheduling, per-thread runtime clocks)". | https://community.qnx.com/sf/go/post122632 (post by a QNX employee, 2024-07-23) | [F] | Defines the gap TimeFence targets *and* shows QNX considers existing primitives sufficient. |
| **`SCHED_SPORADIC`** | Per-thread cap: initial budget C at normal priority, then drop to a low priority until replenishment after period T. Documented limits: "at most one pending replenishment per sporadic thread" on QNX; interaction with priority inheritance and mutex protocols can change the effective priority; a poorly configured system erodes the budget by blocking. | https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.sys_arch/topic/kernel_Sporadic_scheduling.html ; https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.prog/topic/overview_Sporadic_scheduling.html | [D] | **Closest technical competitor.** Same effect (priority drop on budget exhaustion), enforced in the kernel. |
| **CPU-time clocks** | `clock_getcpuclockid()`, `pthread_getcpuclockid()`, `ClockId()`, `CLOCK_PROCESS_CPUTIME_ID`. | https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.prog/topic/timing_execution_times.html | [D] | The primitive TimeFence builds on (Spike A/B). |
| **`RLIMIT_CPU`** | Listed among the rlimits a QNX Container can apply (`prlimit`). POSIX meaning is a cumulative CPU-seconds cap, not a periodic rate budget; the QNX semantics were not read. | https://www.qnx.com/developers/docs/8.0/com.qnx.doc.containers.user_guide/topic/appendix_container_config.html | [D] list, semantics [N] | Cumulative cap, not per-window. |
| **QNX Containers** | OCI runtime, kernel support added in 8.0.5. Config page lists `rlimits`, `cpu_affinity` / `cpu_cluster` (placement), memory/CPU "isolation". **No CPU-rate budget or share property appears on that page.** | same page; https://www.qnx.com/developers/docs/8.0/com.qnx.doc.containers.user_guide/topic/overview.html | [D] absence on one page only | Placement and limits, not rate budgets. Absence on one page is not proof that no such control exists. |
| **Tickless timers** | QNX 8 is tickless with per-core timers; default timers are tick-aligned (1 ms), changed only at boot with `procnto -C`; `ClockPeriod()` can no longer set it. | https://community.qnx.com/sf/go/post122617 | [F] | Bounds CPU-time timer accuracy (risk T4, T10). |
| System Profiler / kernel tracing (`tracelogger`, `traceprinter`, libtracelog) | Observability, not enforcement. Known here only through two hackathon pages that use them. | see §3 | [T] only, **[N] from QNX docs** | Complementary (diagnosis). |
| QNX Hypervisor | `mkqnximage --type=qvm` builds a hypervisor host. CPU partitioning of guests was **not** researched. | mkqnximage reference | [D] option only, behaviour **[N]** | Not assessed. |

## 2. MotionWise Schedule (TTTech Auto, now presented under the TrustMotion brand)

Sources: https://www.tttech-auto.com/software-products/motionwise-schedule-qnx-sdp-8-and-qos-8 (product page, redirects to trustmotion.com),
press release 2024-12-10 https://www.tttech-auto.com/newsroom/blackberry-qnx-and-tttech-auto-launch-new-motionwise-scheduling-solution-qnx-8 . Class **[V-vendor]**.

Stated by the vendor (no independent verification):
- Add-on for QNX SDP 8.0 downloaded from the QNX Software Center, licensed through QNX; also "MotionWise Schedule Certified for QNX OS for Safety 8.0".
- Certified to ISO 26262 (ASIL B) and ISO/SAE 21434 (CAL 4).
- Design-time **global scheduling**: schedule configurations generated automatically (cloud generation service, VS Code extension, CLI) from timing requirements,
  data dependencies and resource needs.
- **Time-triggered execution**: tasks activated in precomputed offline schedule tables; "strong time isolation between tasks"; mixed-criticality on one core "without a hypervisor".
- Activity Sequencer (DAG execution), computation chains with end-to-end deadlines.
- **Task monitoring**: aliveness and deadline monitoring "without requiring source code changes", configurable task-level reactions.
- Supports SoCs with ARMv8; 3-month "Experience Kit" with cloud tooling. The page lists no x86_64 or QEMU target.

Assessment [J]:
- Different class of product: offline-planned, certified, commercial, integrated with the kernel "at the deepest level" (QNX COO quote). TimeFence is a
  runtime, on-line, uncertified mechanism with no design-time tooling. It cannot be positioned as a MotionWise alternative and the README says so.
- Overlap is real in the *problem* (timing interference between workloads on QNX 8). Whether MotionWise Schedule enforces CPU-time budgets on arbitrary,
  non-time-triggered processes is **not stated on the pages read** (neither confirmed nor denied here).
- Practical difference: MotionWise's listed targets are ARMv8; the hackathon can be done on x86_64 QEMU, where TimeFence can run without a licence or toolchain.
- Risk: a judge from QNX knows MotionWise and `SCHED_SPORADIC`. The pitch must state what TimeFence does that neither does, with measured evidence, or not claim it.

## 3. Existing hackathon submissions (sampled, **not exhaustive**)

Coverage limits, stated plainly:
- The official project gallery (https://qnx.devpost.com/project-gallery) is not published yet ("The hackathon managers haven't published this gallery yet").
  Submissions were found only through web search of devpost.com, in four differently worded queries. About 10 projects surfaced.
- The participants page shows 4,097 participants on 2026-12-08. Most drafts and submissions are not indexed. Entries can still appear until 2026-12-15 14:00 ET.
- **Absence of a matching result here is not evidence of absence of competition.**

| Project | What it does (from its own page) | Overlap with TimeFence |
|---|---|---|
| **Latewatch** https://devpost.com/software/latewatch | Deadline supervision + timing-fault black box on QNX 8.0: per-task checkpoints/deadlines, escalation ladder (log, degrade signal, restart, withhold hardware watchdog), kernel-trace ring buffer that classifies SELF OVERRUN / INTERFERENCE / BLOCKED, least-privilege `secpol`. States that QNX 8.0 no longer includes APS. Reports a 33-check scenario passing on QNX 8.0 under QEMU+KVM in WSL2 Ubuntu 24.04 (images from `mkqnximage`). | **Adjacent, not duplicate.** Detects and reacts to lateness; does not enforce per-group CPU-time budgets. Strongest example of the evidence bar: real QNX 8.0 runs, enforced security policy, `-Werror` builds. |
| **QNX deadline debugger** https://devpost.com/software/qnx-deadline-debugger | Host tool that explains a missed deadline from kernel trace events and shows the effect of a priority fix (all 20 control jobs missed with a priority-30 background thread, none after lowering it to 10). | Diagnostic; its workload is the same interference pattern TimeFence's scenario S1 targets, but it fixes it by a manual priority change. |
| **DODGE-1** https://devpost.com/software/dodge-1 | Satellite debris-avoidance demo on a Raspberry Pi. Lists "use QNX adaptive partitioning to guarantee CPU budgets" as future work. | None. (Its plan assumes APS, which QNX staff say is absent in 8.0. The page also shows another hackathon as its submission target.) |
| qnx-devkit https://devpost.com/software/qnx-devkit-host-side-tooling-for-qnx-neutrino-8-0 | Host tooling that scaffolds QNX projects; snippet mentions SPORADIC scheduling among templates. | Scaffolding only [snippet-level reading]. |
| rtcollector, qnx-uci-bench, SentinelNode-QNX, landfall, qvcan | Tracing collector, latency bench, reliability monitor, porting helper, CAN resource manager. | None found from snippets; **not read in full**. |

Conclusion for this section [J]: no sampled submission enforces per-group CPU-time budgets with CPU-time-clock timers and priority demotion. The sample is small
and unrepresentative, so this is a weak negative result.

## 4. Where TimeFence could still be different [J, unproven until measured]

What the documentation says about `SCHED_SPORADIC`: it caps **a thread**. It does not say it aggregates a **group** of threads/processes under one budget,
reports consumption, or can be reconfigured for a whole group at run time. If that reading is right, TimeFence's differentiators are:
1. a budget shared by all threads of all enrolled processes (a partition), including processes the author does not control,
2. admission control (the sum of budgets cannot exceed 100%), run-time `modify`, per-window statistics (consumed, overshoot, incomplete),
3. event-driven (timer pulse) rather than polling, with overshoot **measured** and published.

Each point is a design intent, not a result. Two counter-arguments the project must answer with evidence, not rhetoric:
- A governor could simply apply `SCHED_SPORADIC` to every member thread with `SchedSet` (needs the same cross-process ability as Spike C). That would put enforcement in the
  kernel (no timer-pulse overshoot, no governor on the hot path) and leave TimeFence as configuration and reporting. This option is not in GATE.md. It is the reason for the proposed Spike E.
- Per-thread budgets cannot express "these 6 threads together get 20%". Whether that matters to a QNX judge is a product question [J].

## 5. Implications for the plan

1. Do **not** write "no competition" or "unique" anywhere. README already says no uniqueness claim is made; it now also names `SCHED_SPORADIC` and MotionWise.
2. Add a baseline arm to the evidence plan: a `SCHED_SPORADIC` configuration of the same hog (proposed S11 / Spike E in [READINESS_DECISION.md](READINESS_DECISION.md)).
3. Raise the evidence bar to the level of Latewatch: real QNX 8.0 runs with raw logs. The official rules require the repository to "show that the project genuinely builds for or runs on QNX 8.0,
   not merely that QNX 8.0 is named in the README" and a demo video "showing the Project functioning on the device" (https://qnx.devpost.com/rules). Today TimeFence has no QNX build.
4. Expect the judges' technical question: "why not `SCHED_SPORADIC`?" Prepare the measured answer or drop the claim.

## 6. Not researched

QNX System Profiler documentation, QNX Hypervisor CPU controls, `on` command scheduling options, `procnto -P`/`-C` semantics beyond the forum quotes, Linux cgroup comparisons,
other commercial QNX products. The first two could change §1.
