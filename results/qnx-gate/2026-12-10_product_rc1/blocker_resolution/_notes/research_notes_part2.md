# Research notes, part 2 (scratch, fetched 2026-12-10, read-only public pages)

## Abilities reference (System Security Guide) https://www.qnx.com/developers/docs/8.0/com.qnx.doc.security.system/topic/manual/abilities_reference.html
- PROCMGR_AID_SCHEDULE: "Use SchedCtl() with SCHED_CONFIGURE, SchedGet(), sched_getparam(), sched_getscheduler(), SchedSet(), sched_setparam(), or sched_setscheduler() to get or set the scheduling policy and parameters for a process whose user ID is different from the calling process's real or effective user ID".
- PROCMGR_AID_PRIORITY: needed for priority above the maximum allowed to unprivileged processes; "The maximum unprivileged priority is usually 63, but is governed by the -P option to procnto." Subrange = allowable priorities.
- PROCMGR_AID_HIGH_RESOLUTION_TIMER: "Set the timer tolerance to a value between 0 and the clock period, by calling timer_settime(), timer_timeout(), TimerSettime(), or TimerTimeout()".
- PROCMGR_AID_XPROCESS_DEBUG: "Open for writing the /proc/pid/as or /proc/pid/ctl file of another process that the requesting process doesn't have POSIX permissions to write to, or one that's running as a different user ID". (Reading tids through /proc/<pid>/ctl therefore depends on POSIX permissions / this ability.)
- PROCMGR_AID_XPROCESS_ABLE: change another process's abilities. PROCMGR_AID_ABLE_PRIV: enable a denied privileged ability.
- PROCMGR_AID_CONNECTION: pulse to a channel of a different-uid process (timer SIGEV_PULSE too).
- RUNMASK: ThreadCtlExt() _NTO_TCTL_RUNMASK_GET_AND_SET_64 / _INHERIT on a thread of a different process is ability-gated (row truncated in my extraction; see page). Own-thread runmask needs no ability per ThreadCtl docs (not re-fetched).
- OBSERVATION vs DOCS (C4): the doc says the ability is needed only when the target's uid differs from the caller's real or effective uid. The recorded C4 isolation run saw ESRCH for SchedGet/SchedSet(pid, tid=1) from uid 1000 against a SAME-uid (1000) process. That contradicts a plain reading of the doc and is unexplained. It is why a full direct SchedSet matrix (same uid / different uid / with ability / denied ability / bad pid / bad tid) is needed.

## 8.0.6 release notes https://www.qnx.com/developers/docs/relnotes8.0/com.qnx.doc.release_notes/topic/8.0.6_prod_release_notes/8.0.6_rn.html (edition Nov 12, 2026)
- Needs "QNX Software Center 2.0.4 or later".
- "You install QNX SDP 8.0.6 as a new baseline product by installing QNX SDP 8.0.6 with the conservative installation policy selected. Currently, you cannot update an existing QNX SDP 8.0.x installation to QNX SDP 8.0.6 using a patch set." Steps: Add Installation -> New Installation Wizard -> QNX Software Development Platform 8.0 -> Update Policy "Conservative".
- Warning: "QNX users must deploy the complete QNX 8.0.6 patch set ... Partial adoption of the patch set may result in incompatibilities or unsupported configurations."
- Hosts: Windows 11, Ubuntu Desktop 24.04/22.04, RHEL 9. Not ARM hosts or macOS.
- Kernel items: SchedSet() can now set priority of SIGEV_PULSE events created with SIGEV_PULSE_PRIO_INHERIT (tid = -1); procmgr events for CPU on/offlining. Fixed: 3024611 race that raised IST latency; 3014189 CPU hardware-timer modification while offline delayed reclaim of delegated timers; 3001413 timers no longer affected by time-of-day changes. No entry names VirtualBox/NEM timer delivery or CPU-time timer accuracy.
- Fixed: mkqnximage could not create VirtualBox/VMware images on Windows 11 (numfmt missing) (3036093).

## Generic x86_64 BSP release notes (updated Dec 03, 2026) https://www.qnx.com/developers/docs/BSP8.0/com.qnx.doc.bsp.releasenotes/topic/rel_sdp80.bsp.x86_64.generic.html
- Build 836 (Nov 12, 2026), package com.qnx.qnx800.bsp.hw.x86_64 0.5.0.00836T202610301504L, "tested and released with QNX SDP 8.0.6", validated on "Intel Raptor Lake MANO566" only.
- Build 770 validated on AxiomTek Meteor Lake PICO570 and Intel Panther Lake EVK; Build 667/337 validated on: Axiomtek MANO 566 (Raptor Lake i9-13900TE; Alder Lake i7-12700TE), NexCOBOT SCB100, Advantech AIMB-218J-S0A1E, Advantech MIO-5375C5, Kontron 3.5"-SBC-TGL, Dell Precision 3660 Tower (Raptor Lake i9-13900), SECO SOM-SMARC-ASL, Intel Elkhart Lake CRB (minimal testing).
- "Experimental Software" maturity: no formal support or certification. Generic wording: "a wide variety of x86_64 chipsets and peripherals" but VALIDATED = the boards listed. An arbitrary desktop/laptop is NOT validated.
- Known open issue 2878349: NUC7CJYH invalid IRQ for RTL8167; 2909310 Elkhart Lake serial. Images: images/generic-uefi.

## BSP boot page https://www.qnx.com/developers/docs/BSP8.0/com.qnx.doc.bsp_x86_64.generic_8.0/topic/bsp_boot.html
- Write the IFS to a bootable USB, enter BIOS, set the USB as primary boot device, reboot. Then "edit the default buildfile ... rebuild your customized image". (There is also a "bootable USB (interactive method using VMware)" page.)

## Cloud virtual targets https://qnx.software/en/software/technologies/cloud-enablement/virtual-targets
- QNX Cabin for Cloud = "a virtual development environment"; "powered by the QNX Hypervisor ... VirtIO". These are VIRTUAL targets ("cloud-based targets offer binary parity with the final native target"), i.e. virtualized, not bare-metal timing targets. I found no page describing a "QNX Software in the Cloud" bare-metal rental. Treat any cloud target as virtualized unless the provider states bare metal.

## qnx/qnx-agent-skills https://github.com/qnx/qnx-agent-skills (2 commits, initial import Sep 9, 2026, no releases)
- Skills: qnx-porting, qnx-platform-facts, alpine-qnx-porting, qnx-apk-packaging, aports-patch-creation, qnx-port-reporting, skill-authoring. Purpose: porting Alpine aports packages on a QNX self-hosted target over SSH (abuild on target; sshpass password patterns in TARGET.md); `run.sh` is an optional QEMU launcher; setup.sh symlinks skills into ~/.claude/skills etc. Shell 100%.
- Relevance to TimeFence (an existing C project built with qcc): LOW. Only `qnx-platform-facts` (libc gaps, stack size, toolchain quirks) is potentially useful as reading material. Not installed, not executed; setup.sh/run.sh not run.

## QNX codelabs https://qnx.github.io/codelabs/ (20 codelabs, newest Nov 23, 2026)
- Relevant-ish: "Get a Free Non-Commercial QNX 8.0 License"; QSTI on QEMU (Ubuntu / WSL); "Use Claude Code on QNX Developer Desktop"; "Set up the QNX agent-skills repository". None targets scheduling, timers, resource managers or governor design. Hardware-specific ones target Raspberry Pi 5 (a different, ARM board, not x86_64 BSP).

## VirtualBox https://www.virtualbox.org/wiki/Changelog-7.2
- Newest 7.2 entry in the retrieved page: 7.2.22 (released October 20 2026): "maintenance release with security-related fixes." No entry through 7.2.22 mentions NEM, Hyper-V timers, or a timer-vCPU wake-up fix. Issue #1003 text (public search excerpt) states the code is unchanged in 7.2.22 and `main`. => no official fix identified; this is "not found in the pages read", not proof none exists.

## sched_param (SCHED_SPORADIC fields) https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/s/sched_param.html
- sched_ss_low_priority, sched_ss_max_repl, sched_ss_repl_period, sched_ss_init_budget. Constraints: "sched_priority must always be higher than sched_ss_low_priority"; "sched_ss_max_repl must be smaller than SS_REPL_MAX"; "sched_ss_init_budget must be smaller than sched_ss_repl_period".
- A thread whose budget is depleted drops to low priority and "can continue to run until the execution budget is replenished" (competes at low priority, as TimeFence's adaptive demotion does).
