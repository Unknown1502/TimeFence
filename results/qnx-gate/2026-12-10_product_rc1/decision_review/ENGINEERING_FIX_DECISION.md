# ENGINEERING_FIX_DECISION: one primary path, one fallback

Written for: the TimeFence owner / engineering lead.

## 0. Decision

| Role | Choice |
|---|---|
| **Primary** | **Keep the current architecture unchanged and validate it on native hardware**, with the F1a observability changes (section 4 of `F1_AQG_DEEP_AUDIT.md`) as an enabler only. |
| **Fallback** | **Phase-locked hard-mode arming (design D2)**, *gated*: not started unless the entry conditions below are met. |

No candidate is **proven viable**. The primary is chosen because the cause is unproven and the evidence points at the platform timer path, not at governor logic. The fallback is chosen because it is the only change that my host simulation passed for both S1-hard and S2, and it has explicit kill criteria.

Everything quoted from the simulation is **HOST SIMULATION**, not target evidence. Unverified behaviours are labelled **(unverified)**.

Status unchanged: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Frozen criteria: S1 adaptive ≤10 permille (observed 884/902/904), S1 hard ≤10 (895/881/897), S2 p99 overshoot ≤2 ms (10.26/9.66/9.56). No threshold change, no early enforcement to manufacture a pass.

## 1. What the evidence says (and does not)

| Observation | Kind |
|---|---|
| S2 overshoot is about 9.6 to 10.3 ms at p99, which is about one 10 ms period | measured (frozen) |
| In S1 logs, 30 to 34% of windows contain a PULSE; those windows are long (mean 17 to 18 ms); no-pulse windows are about 11.0 ms with the hog consuming about 9.9 ms | host analysis of frozen logs (`evidence/s1_window_*`) |
| Arm to PULSE delay is tight: p50 about 9.2 to 9.3 ms, p10 to p90 about 8.5 to 10.1 ms | host analysis |
| CPU-time lateness at pulse p50 about 6.3 ms | host analysis |
| PULSE to window roll p50 about 10.0 to 10.2 ms | host analysis |
| P(pulse | previous window had a pulse) is 0.13 to 0.22 versus 0.36 to 0.41 after none | host analysis |
| The delay looks arm-relative (about 9 to 10 ms after arming) rather than aligned to a fixed grid | inference from the above; **cause unproven** |
| The governor re-arms its absolute deadline timer after every governor entry | verified by reading `rearm_deadline()` |
| Whether re-arming a pending timer postpones its delivery by about one period | **(unverified)**; XP-2 is the test |
| Whether a plain monotonic timer shows the same ~10 ms delay on this guest | **(unverified)**; AR-3 R1/R2 is the test |

Reading: the product logic is not shown to be wrong; a timer-delivery floor of roughly one tick-scale period on a busy single vCPU is a candidate that fits, and it is exactly what AR-3 and XP-2 can confirm or kill.

## 2. Options compared

| # | Option | Would it address the evidence? | Verdict |
|---|---|---|---|
| 1 | Existing architecture, unchanged | Only if the platform is the cause | **Primary** (validated on native) |
| 2 | Native hardware | Removes the virtual timer path; the only route to an acceptance claim | **Part of primary** (platform decision) |
| 3 | Phase-locked hard-mode arming (D2) | Passed S1-hard and S2 in the host model **only if** the timer grid is stable; stability on the target is **(unverified)** | **Fallback**, gated |
| 4 | Alternative timer delivery (high-resolution timer, option B/D3) | Might shorten the floor, **(unverified)** on QNX 8.0.0 under this hypervisor; needs AR-5 (`mono-hrt`) | Not selected; keep as an AR-5 probe |
| 5 | CPU-time accounting changes (poll, option C; window start change A') | Window start is handling time; changing it moves windows but not the enforcement delay; model showed no pass | Rejected |
| 6 | Hybrid accounting plus event enforcement | Adds polling cost on one vCPU competing with the hog; model showed no pass; larger blast radius | Rejected |
| 7 | Scheduling-aware changes (priorities/demotion) | Hog 30 and victim 20 are the test design; changing priorities changes the experiment, and adaptive demotes to 1 already | Rejected |

Other rejected items, with reason:

- **Guard band / early enforcement:** forbidden as a manufactured pass; also rejected by the model.
- **"Skip redundant deadline re-arm":** would likely shorten protected periods and worsen S1 (victim 20 is below hog 30). Not a remedy. Its *semantics* are an XP-2 cell, not a fix.
- **Redefining criteria or dropping adaptive S1:** not permitted.

## 3. Primary: unchanged architecture, validated natively

- **Change set:** none to enforcement logic. Optional F1a observability, only after the audit's required changes (C1 to C8).
- **Why:** the cause is unproven (`ROOT_CAUSE_DISCRIMINATION_PLAN.md`); every logic change so far was either rejected by the model or likely to worsen S1. Changing design before knowing whether a plain timer shows the same delay risks patching a platform artefact into the product.
- **What would confirm it:** a native run in which a plain timer does not show the ~10 ms delay and S1/S2 pass with the frozen build.
- **What would refute it:** a native run that reproduces the failures with the frozen build. Then the architecture itself is implicated and the fallback (or a redesign) is considered.
- **Cost / risk:** depends on obtaining hardware (external, unconfirmed). Deadline impact: see `PLATFORM_ACCEPTANCE_DECISION.md` section 6.

## 4. Fallback: phase-locked hard-mode arming (D2), gated

D2 arms the hard-mode enforcement timer in phase with the observed delivery cadence so the overshoot tracks the grid rather than a full period.

**Entry conditions (all required before any code is written):**

1. AR-3 R1/R2 shows a plain timer exhibits the same ~10 ms delivery behaviour under load (so the floor is a property of the timer path, not our logic).
2. XP-2 establishes the re-arm semantics of a pending timer on this guest.
3. A target phase-stability measurement shows the delivery grid is stable enough to lock to (jitter small compared to the 2 ms S2 budget). **(unverified; this is the main risk)**
4. You approve a new design review (this document selects the strategy, not an implementation).

**Kill criteria (stop and drop D2):** phase jitter at the target exceeds the S2 budget; or a host re-simulation with the measured jitter fails S2 or S1-hard; or D2 requires enforcing before the budget is consumed (forbidden early enforcement).

**What D2 does not do:** it does not fix adaptive S1. The model's adaptive S1 floor was about 107 permille (M6), still far above 10. If adaptive S1 cannot reach ≤10 permille by any candidate, that is a design-level finding to bring to the owner, not something to hide.

## 5. Honest limits

- **Adaptive S1 has no viable candidate in my model.** The primary only helps if the platform is the cause.
- Simulation (including the window-drift check, which showed drift is not a cause) is not target evidence.
- The fallback depends on a measurement not yet taken.

## 6. Owner decisions

| # | Decision | Recommendation |
|---|---|---|
| E1 | Adopt "unchanged architecture + native validation" as primary? | Yes |
| E2 | Adopt "D2 gated" as fallback, with the entry and kill criteria above? | Yes |
| E3 | Permit F1a to proceed to implementation after C1 to C8, as observability only? | Yes, after the F1 re-review |
