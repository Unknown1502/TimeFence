# NATIVE_HARDWARE_READINESS.md

P1: can the late-timer finding be tested on native hardware, and what would that take? **No disk, USB stick, BIOS setting, boot entry or partition was touched.** Host facts come from `host_validation/host_inspection_run1.txt` (read-only queries). Nothing here is a validation result.

## 1. What the host is

| Item | Value | Consequence |
|---|---|---|
| Machine | ASUS VivoBook X513EA/K513EA laptop, 11th Gen Intel Core i5-1135G7 (Tiger Lake), 19.7 GiB RAM, BIOS X513EA.318 (2024-03-28) | The daily-use development machine, with the project, the SDK and all evidence on it |
| Storage | internal #1 238.5 GB (Windows boot + system, `C:` 237.3 GB with **24.4 GB free**); internal #0 931.5 GB (`D:` 834.6 GB free); both report bus type RAID (Intel RST) | Dual-booting or reinstalling touches the only machine holding the evidence; RST/RAID mode complicates any other OS |
| Network | **Wi-Fi only** (Intel AX201); no wired adapter | The generic x86_64 BSP gives no assurance for this Wi-Fi chip; a native QNX boot would have no `ssh` path without a supported USB or PCIe Ethernet adapter |
| USB | one Intel xHCI controller listed | Boot media can be written (documented route), driver support for peripherals is unvalidated |
| Secure Boot | not determinable without elevation (query refused) | not changed |
| Firmware virtualisation flags | reported False while Hyper-V owns VT-x | irrelevant to a native boot |

## 2. What QNX validates (primary sources, `RESEARCH_SOURCES.md` section E)

* The **Generic x86_64 BSP, build 836** (Nov 12 2026, "tested and released with QNX SDP 8.0.6") lists as validated **Intel Raptor Lake MANO566**. Earlier builds list further industrial or workstation boards (Axiomtek MANO566, NexCOBOT SCB100, Advantech AIMB-218J-S0A1E and MIO-5375C5, Kontron 3.5" SBC TGL, Dell Precision 3660 Tower, SECO SOM-SMARC-ASL, Intel Elkhart Lake CRB).
* Its maturity is "Experimental Software": no formal support or certification.
* **A Tiger Lake consumer laptop is not on the list.** "Boots" would not mean "validated".
* The documented bring-up is: build the image, write the IFS to a bootable USB, set USB first in BIOS, reboot.
* Cloud "virtual targets" are **virtualised** (QNX Hypervisor, VirtIO). They cannot show native timer behaviour. No bare-metal cloud rental was found.

## 3. Options

| Option | Verdict | Reason |
|---|---|---|
| A. Boot QNX on this laptop from USB | **Not recommended; not prepared as a step** | unvalidated board; no network path; BIOS boot-order change risk (possible BitLocker/device-encryption recovery prompt, not checked); one machine holds all evidence; C: is nearly full; the mission rules forbid touching boot/BCD settings |
| B. A second, separate x86_64 PC or a validated board | **Best option; needs the user to provide it** | validated list in section 2; Ethernet; a disposable disk or boot from USB; this is the experiment that can actually discriminate "hypervisor" from "guest kernel" |
| C. A different hypervisor on this host (QEMU/WHPX, VMware, Hyper-V VM) | possible later; approval needed for any install | tests a different virtual timer path, not native; WHPX users share Windows Hypervisor Platform, so it may reproduce the same behaviour |
| D. Cloud virtual target | not informative for native timers | virtualised |
| E. Ask the QNX community (TeamForge post is published, no reply yet; #1003 comment drafted, not posted) | in progress, outside our control | timing unknowable |

## 4. Readiness checklist for option B (what is ready, what is missing)

| Needed | State |
|---|---|
| TimeFence-free timer probes (`timer_probe2`, probes 1 and 2a), built with qcc, reproducible (identical SHA-256 in three builds), host-tested | **READY** (`build_trial_6/`, `prepared/`) |
| C4 SchedSet matrix (`c4_matrix`), same | **READY** |
| Guest wrapper with watchdog and host driver (ssh alias parameterised by `TF_GUEST`) | **READY** (dry-run exercised) |
| The governor product binary and the frozen harness | READY (not to be run before approval) |
| A native target machine | **MISSING (user)** |
| A QNX image for that machine: BSP package `com.qnx.qnx800.bsp.hw.x86_64` build 836 + an SDP it is validated with (8.0.6 baseline), a buildfile with `sshd`, a driver for the target's NIC, a login and a host key | **MISSING** (needs `QNX_806_BASELINE_PLAN.md` first, then user-approved package downloads) |
| Writing the image to a USB stick | **user action only** (the assistant will never write to a disk or USB) |
| Network path and an ssh key | MISSING (depends on the NIC and driver) |
| A watchdog that works without the VM (a power cycle) | user-side |

## 5. Test order on native hardware (prepared plan, none of it executed)

1. Boot, confirm CPU count and `ClockPeriod`/`clock_getres` (`pidin info`), record `uname -a`.
2. Run probe 2a idle, then busy (CLOCK_MONOTONIC), then probe 1 (CPU-time, as the governor arms it). **No governor yet.** This is the single most informative experiment: if the busy lateness stays near the idle ~1 ms, the 5-16 ms overshoot is a VirtualBox/NEM effect; if it stays ~10 ms, it is the QNX kernel or the board.
3. Only then, with separate approval, the pre-registered S1/S2 (plan versions) and S9.

## 6. Claims this document does **not** support

No native-hardware result exists. No claim of native performance, hard reservation, isolation, or multicore operation can be made. The evidence is a single-vCPU VirtualBox NEM/WHP guest.

## 7. Decision requested from the user

Does a separate x86_64 PC or a QNX-validated board exist or can one be obtained before 2026-12-15 14:00 ET? If not, the native-hardware blocker is **BLOCKED — EXTERNAL DEPENDENCY** and the submission must say so.
