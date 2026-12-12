# NATIVE_HARDWARE_READINESS (approval audit): what the repository proves about native QNX hardware

Written for: the TimeFence owner / engineering lead.

This file is separate from `blocker_resolution/NATIVE_HARDWARE_READINESS.md` (earlier, unchanged; its content was re-read and is consistent with the table below). The release deadline is **2026-12-15 14:00 ET**; today is 2026-12-11. Nothing was executed and no hardware was touched.

## 1. Bottom line

**The repository contains no verified evidence that any native QNX board exists, is accessible, or can be set up before the deadline.** Every item the owner must supply is UNKNOWN. Native acceptance has not been run. The ASUS VivoBook laptop is **not** a validated QNX board. Status stays **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

## 2. Required facts: confirmed versus unknown

| Required fact | State | Source / note |
|---|---|---|
| Exact native board model | **UNKNOWN** | none named. The only machine the repository describes is the development laptop (ASUS VivoBook X513EA/K513EA, i5-1135G7, Wi-Fi only), which is the host of the evidence, not a test target. |
| Is that laptop a validated QNX board? | **No** | `blocker_resolution/NATIVE_HARDWARE_READINESS.md` §2: the generic x86_64 BSP (build 836) lists validated boards; a Tiger Lake consumer laptop is not one of them; "boots" would not mean "validated". |
| BSP and OS version for a native run | **UNKNOWN, partly implied** | The recorded generic x86_64 BSP, build 836, is documented as tested with **SDP 8.0.6**. The existing guest runs **QNX 8.0.0** (`uname -a`: `QNX timefence-qnx 8.0.0 2026/10/30-09:10:05EDT`). A native run on 8.0.6 versus the 8.0.0 guest is an **OS-version confound**; it is not clean evidence of a hypervisor effect. |
| SDP availability on the host | **Partly confirmed** | project memory: Windows install of baseline 8.0.0 verified (234 units); SDP 8.0.6 patchset pin verification 233/233 but the patchset aggregate was **not registered** (user-only step). A native 8.0.6 image build is unplanned in the repository beyond `blocker_resolution/QNX_806_BASELINE_PLAN.md`. |
| Board access availability | **UNKNOWN** | no statement of a second PC or a validated board; the earlier document's own §7 asks the owner whether one exists. |
| Access window before the deadline | **UNKNOWN** | none recorded. |
| Toolchain and licensing for a native image | **Partly confirmed** | host `qcc` works for the guest binaries (11 binaries built and deployed); the BSP package for a board (`com.qnx.qnx800.bsp.hw.x86_64`) is **not installed** and downloads need the owner's approval; licence status of the free entitlement for 8.0.6 was not established. |
| Network path on a candidate board (ssh) | **UNKNOWN** | the laptop has only Wi-Fi; a native QNX boot would need a supported USB/PCIe Ethernet adapter; for any other board the NIC driver is unverified. |
| Ability to run all three frozen acceptance scenarios (S1 adaptive, S1 hard, S2) | **UNKNOWN on native**; confirmed only that the binaries and scenarios run on the 1-vCPU VirtualBox guest | S1/S2 FAIL x3 there; S9 never run; S11 not frozen |
| A watchdog without the VM (power cycle) | **UNKNOWN** (user-side) | |
| Cloud virtual targets | **Not native** | virtualised; cannot show native timer behaviour |

## 3. Facts the owner must provide (concrete, minimal)

| # | Question | Why |
|---|---|---|
| N1 | Is there a physical x86_64 machine or QNX-validated board you can use, and which exact model? | without it native acceptance cannot start |
| N2 | When is it available, and for how long, before 2026-12-15 14:00 ET? | the schedule in `PLATFORM_ACCEPTANCE_DECISION.md` §6 |
| N3 | Which OS version will it run: 8.0.0 (matching the guest) or 8.0.6 (matching the BSP)? | the confound above; both can be reported, neither can be assumed equal |
| N4 | Does it have an Ethernet port or a supported adapter, and a way to boot from USB or install? | ssh access and image deployment |
| N5 | Do you authorise package downloads (BSP, SDP patch) and building an image? | the project's rule: ask before downloads |
| N6 | Who writes the boot media and handles the board (the assistant never writes to disks or USB)? | repository rule |

## 4. What native hardware could and could not establish

| Could | Could not |
|---|---|
| whether a plain monotonic timer shows the roughly 10 ms delivery floor without a hypervisor (R1/R2 pair, later); whether the frozen governor build meets S1/S2 under the frozen criteria | anything by itself about cause if the OS version differs (confound); anything about other boards; release readiness if only one scenario is run |

## 5. Deadline statement

With no board, no access window and no image plan, **the repository supports no claim of native acceptance by 2026-12-15 14:00 ET.** Any submission would have to carry the restricted claim: "S1/S2 FAIL on VirtualBox NEM/WHP 1 vCPU; native acceptance not yet run". The 8.0.6-native versus 8.0.0-guest comparison must not be presented as clean evidence of a hypervisor effect.
