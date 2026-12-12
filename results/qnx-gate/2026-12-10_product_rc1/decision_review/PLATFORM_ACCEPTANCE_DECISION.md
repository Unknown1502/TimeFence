# PLATFORM_ACCEPTANCE_DECISION: where TimeFence S1/S2 may count as acceptance

Written for: the TimeFence owner / engineering lead.

## 0. Decision (recommended; the owner decides)

1. **Acceptance platform: native QNX 8.0 hardware, preferably a board on QNX's validated BSP list.** Only a native run can support the claim "TimeFence meets S1/S2 on QNX 8.0".
2. **VirtualBox 7.2.22 (NEM/WHP, 1 vCPU) is a development and diagnostic platform only.** Every claim made from it is restricted (section 4). Its S1/S2 FAIL results stay on record unchanged.
3. **An alternative hypervisor is a diagnostic control, not an acceptance platform.** None of the options available on this machine is independent of the Windows hypervisor layer.
4. **The three criteria are preserved as frozen:** S1 adaptive ≤10 permille; S1 hard ≤10; S2 p99 overshoot ≤2 ms. Adaptive S1 is not dropped. No threshold moves, on any platform.
5. **Native hardware is not assumed to be available.** It is an external dependency with no confirmed source. Section 6 says what that means for the 2026-12-15 deadline.

Status is unchanged: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

## 1. Facts the decision rests on

| Fact | Source / status |
|---|---|
| Guest `timefence-qnx`: QNX 8.0.0, 1 vCPU, VirtualBox 7.2.22 on Windows 11 using NEM/WHP; paravirt `kvm`, `ioapic on`, `hpet off`, `piix3` | recorded VM config; XP-1b would re-read it |
| S1 adaptive observed 884/902/904 permille (limit ≤10); S1 hard 895/881/897 (limit ≤10); S2 p99 overshoot 10.26/9.66/9.56 ms (limit ≤2 ms) | frozen evidence, three runs each |
| Host: ASUS VivoBook, i5-1135G7, Wi-Fi only | host record |
| That laptop is **not** on QNX's BSP-validated board list | `NATIVE_HARDWARE_READINESS.md` |
| The generic x86_64 BSP (build 836) is documented against **SDP 8.0.6**; the guest is **8.0.0** | `NATIVE_HARDWARE_READINESS.md`; the version difference is a confound |
| WSL2 KVM/QEMU runs **nested** under the Windows hypervisor | `QEMU_VIRTUALBOX_NATIVE_COMPARISON.md` (corrected here: earlier text treated XP-6 as an independent control; it is not) |
| Cause of the S1/S2 failure is **unproven** | `ROOT_CAUSE_DISCRIMINATION_PLAN.md` |
| Deadline 2026-12-15 14:00 ET | project state |

## 2. Options

| | A. Native QNX hardware | B. VirtualBox (current) | C. Alternative hypervisor |
|---|---|---|---|
| Officially supported by QNX for QNX 8.0 | Yes if the board is on the validated list or the generic x86_64 BSP boots on it; **the laptop is not validated** | QNX documents guest use under some hypervisors; VirtualBox status for 8.0 **not verified** here | VMware Workstation is documented via `mkqnximage`; QEMU/KVM likewise; **neither verified here** |
| Hardware/software available now | **Not confirmed** (no board identified) | Yes (in use) | Partly: QEMU in WSL2 exists but is **nested**; VMware Workstation not installed (install needs your approval) |
| Configuration needed | Board, boot media, BSP/SDP version choice, network, ssh | None | Image build, network, possible install, approvals |
| Timer behaviour it can establish | Real interrupt and scheduler behaviour with no hypervisor | Behaviour under NEM/WHP only | Behaviour under another virtualised timer path |
| Can support "TimeFence passes S1/S2" | **Yes** | **No** | **No** (dev evidence only) |
| Can support "the failure is caused by VirtualBox NEM/WHP" | Only indirectly: a native PASS with the identical binary and an identical OS version is strong evidence; a native FAIL falsifies it | No (it is the system under suspicion) | Weakly: a different virtualised result narrows the candidates but is not independent while Windows' hypervisor sits beneath |
| Main confound | OS version (8.0.6 BSP vs 8.0.0), hardware differences, different board | Everything virtual | Windows hypervisor still underneath |

## 3. Why each tier is placed where it is

- **Native is the only tier that can answer the acceptance question** because the criteria are about real timing (a 2 ms overshoot bound on enforcement) and the suspected failure mechanism is a roughly 10 ms delay that may come from the virtual timer path. A virtual platform cannot demonstrate absence of a virtual-timer artefact for a product claim.
- **VirtualBox stays as the development platform** because it is available, reproducible and already instrumented, and the same binaries and scripts run there.
- **An alternative hypervisor is diagnostic only** because both reachable options sit on the same Windows hypervisor layer; an apparent PASS there would not be independent evidence of anything but a different virtual timer path.
- **Not recommended:** relaxing S2 to fit VirtualBox, redefining the criteria per platform, dropping adaptive S1, or declaring the VirtualBox result "environmental" and releasing. Each would change what the product claims without new evidence.

## 4. Allowed claims per platform

| Platform | Allowed | Not allowed |
|---|---|---|
| Native, same binary, criteria unchanged | "S1/S2 results on <board, OS version, build id>: <numbers>" with pass/fail against the frozen criteria | claims about other hardware |
| VirtualBox NEM/WHP 1 vCPU | "Design and tests run; **S1/S2 FAIL on VirtualBox NEM/WHP 1 vCPU; native acceptance not yet run**" | "TimeFence is release-ready", "S1/S2 pass", "the failure is a VirtualBox artefact" (unproven) |
| Alternative hypervisor | "Diagnostic result under <hypervisor> (nested under Windows hypervisor): <numbers>" | acceptance, or independence from the Windows hypervisor |

## 5. Acceptance conditions for a native run (proposed; none approved)

- Same frozen criteria, same scenario definitions, same analysis scripts.
- Build id and hashes recorded; the binary is the frozen acceptance build (not an F1-instrumented one).
- OS version recorded. If it differs from 8.0.0 (for example SDP 8.0.6), the result is reported with that stated, and an 8.0.0 versus 8.0.x comparison is an additional question, not assumed away.
- A matched probe pair (`timer_probe2`, plain `mono` timer idle/spin) runs on the same board first, to show whether a plain timer shows the ~10 ms delay natively.
- Three runs per scenario, as for the VirtualBox record.
- Starting `timefenced` follows approval of `docs/STARTUP_REPORT.md` (standing rule).

## 6. Deadline implication (stated plainly)

- Today is 2026-12-11; the deadline is 2026-12-15 14:00 ET. Native hardware has no confirmed source. **If none can be obtained and set up in time, a release-ready claim by the deadline is not supportable.** The honest deliverable at the deadline is then the restricted VirtualBox claim in section 4 plus the approval-gated plan.
- This document does not set a new date and does not lower any criterion.

## 7. Concrete owner decisions

| # | Decision | Recommendation |
|---|---|---|
| P1 | Is native hardware available, and which board, by when? | State the board or "none". If none, treat acceptance as deferred. |
| P2 | Accept the tier model (native = acceptance; VirtualBox = dev/diagnostic; alternative hypervisor = diagnostic control)? | Yes |
| P3 | If a native board is on the validated list but only supports SDP 8.0.6, permit a run on 8.0.6 and report the version difference? | Yes, with the confound recorded |
| P4 | Authorise installing a second hypervisor (VMware Workstation) as a diagnostic control? | No for now; it is not independent of WHP and costs setup time. Revisit after XP-1 and AR-3. |
