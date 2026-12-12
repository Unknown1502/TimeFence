# FINAL_DECISION: TimeFence engineering decision, 2026-12-11

Written for: the TimeFence owner / engineering lead.

## 0. Status

**NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

Frozen criteria, unchanged: S1 adaptive ≤10 permille (observed 884/902/904); S1 hard ≤10 (895/881/897); S2 p99 overshoot ≤2 ms (10.26/9.66/9.56). Adaptive S1 is not dropped. No threshold changed. No early enforcement to manufacture a pass.

Nothing was executed on the target in this task. The only approval in effect was the AR-1-min **dry-run**, and it was run. The cause of S1/S2 is **unproven**.

## 1. Decisions made in this task

| Topic | Decision | Document |
|---|---|---|
| F1 (timer-arm instrumentation) | **REQUIRES CHANGES** (C1 to C8). Not approved for working-copy implementation as drafted. | `F1_AQG_DEEP_AUDIT.md` |
| Acceptance platform | Native QNX 8.0 hardware is the only acceptance platform; VirtualBox is dev/diagnostic with restricted claims; an alternative hypervisor is a diagnostic control only | `PLATFORM_ACCEPTANCE_DECISION.md` |
| Fix strategy | Primary: existing architecture unchanged, validated natively. Fallback: phase-locked hard-mode arming (D2), gated with kill criteria | `ENGINEERING_FIX_DECISION.md` |
| Root-cause path | XP-1, then AR-1-min, then AR-3 R1/R2; then XP-2 (to be written) | `ROOT_CAUSE_DISCRIMINATION_PLAN.md` |
| Packet order | See matrix; CI-2 blocked | `CI_APPROVAL_MATRIX.md` |

## 2. Target approvals requested (each separate; none granted)

Run in this order. Each has its own phrase; one approval never covers the next.

| Order | Approval phrase | What it permits | Packet |
|---|---|---|---|
| 1 | **approve XP-1 execute** | One read-only ssh session (14 commands) to the guest | `XP1_APPROVAL_PACKET.md` |
| 2 | **approve AR-1-min execute** | Copy two files into `/tmp/tf-blocker` on the guest and verify hashes; nothing is run | `AR1_MIN_APPROVAL_PACKET.md` |
| 3 | **approve AR-3 R1** | Run `timer_probe2` plain-timer idle probe, up to 120 s watchdog | `AR3_APPROVAL_PACKETS.md` |

Prepared, **not requested now:** AR-3 R2 to R4 (after R1), CI-1 (after XP-1 if the kernel looks instrumented), XP-2 (program not written). **CI-2 is blocked.** Nothing starts `timefenced`; anything that does needs `docs/STARTUP_REPORT.md` approved first.

Two defects found in the old material and handled without editing frozen evidence: the CI-0 idle rows used an argument combination the probe rejects (matched `mono` rows defined in `CI_APPROVAL_MATRIX.md`); and the ssh client on the host PATH may be the MSYS one, which has never been used against the guest (use the Windows OpenSSH PATH prefix recorded in each packet).

## 3. Remaining technical blockers

1. **S1/S2 fail on VirtualBox and the cause is unproven.** Candidates: platform timer floor (H-B) or the governor's own deadline re-arm (H-A). No target data yet separates them.
2. **No acceptance platform.** Native hardware has no confirmed source, and the available laptop is not on QNX's validated list. The generic BSP is documented for SDP 8.0.6; the guest is 8.0.0.
3. **Adaptive S1 has no viable candidate** in my host model (floor about 107 permille). If it holds natively, that is a design finding for you, not a platform issue.
4. **Unverified target facts:** timer re-arm semantics; whether `/tmp` persists; guest tool set; whether the kernel is instrumented; `pidin syspage` section names.
5. **Validation gaps** not touched here: S9/other scenarios, startup approval, tracing prerequisites.
6. **Deadline:** 2026-12-15 14:00 ET. Without native hardware a release-ready claim is not supportable by then (`PLATFORM_ACCEPTANCE_DECISION.md` section 6).

## 4. Corrections to earlier reports

- PULSE events already carry CPU-time lateness (`consumed_ns`, `budget_ns`). The earlier FIX_PLAN rationale for F1 overstated the observability gap.
- WSL2 KVM/QEMU is nested under the Windows hypervisor, so earlier descriptions of XP-6 as an independent control were wrong.
- The comparison between native BSP results and the VirtualBox guest is confounded by OS version (8.0.6 versus 8.0.0).
- An earlier "within 10 us" claim in HOST_VALIDATION was corrected to 70 us in a previous session.

## 5. Owner decisions needed (concrete only)

| # | Decision |
|---|---|
| D1 | Approve, or not, each of the three target approvals above, individually. |
| D2 | Is native QNX hardware available, which board, by when? (P1) |
| D3 | Confirm the tier model for platforms (P2). |
| D4 | Adopt the primary and fallback fix strategies with the stated gates (E1, E2). |
| D5 | Do you authorise an independent cross-vendor audit of F1 after the required changes? (None is sent without it.) |
| D6 | Approve `docs/STARTUP_REPORT.md`, separately, if and when any run needs `timefenced` started. |

## 6. What I recommend you do first

Approve XP-1. It is read-only, runs no TimeFence code, and its output decides whether AR-1-min, AR-3 and CI-1 are sensible on this guest. Then AR-1-min, then AR-3 R1.
