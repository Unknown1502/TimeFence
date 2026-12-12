# QEMU_VIRTUALBOX_NATIVE_COMPARISON.md

Is the QNX Quick Start Target Image (QSTI) on QEMU a useful **independent** diagnostic environment for the S1/S2 timer finding, next to the existing VirtualBox guest and native x86_64 hardware? **Assessment only: no image was downloaded, no QEMU was started, no VM was changed.** QEMU is **not** treated as a substitute for native-hardware timing validation.

## 1. Side by side

| Aspect | Existing VirtualBox guest (`timefence-qnx`) | QSTI on QEMU (as QNX documents it) | Native x86_64 hardware |
|---|---|---|---|
| Hypervisor / acceleration | VirtualBox 7.2.22, **NEM on the Windows Hypervisor Platform** (WHP) | QEMU with **KVM** (`--enable-kvm`) on an Ubuntu host. QNX documents no WHPX or TCG configuration (proven, `CODELAB_RESEARCH.md` section 2) | none |
| What is available on **this** host | running, 1 vCPU, baseline snapshot, evidence | WSL2 distro `kinwise-ubuntu` has `/dev/kvm`, nested `vmx`, QEMU 8.2.2 (verified read-only). **KVM would run nested inside a WSL2 VM that is itself a Windows-hypervisor partition**, so it is **L2 virtualization under the same Windows hypervisor** that VirtualBox uses | none; the only machine is the daily-use laptop (`NATIVE_HARDWARE_READINESS.md`) |
| Guest image | `mkqnximage` VirtualBox image, `procnto-smp-instr`, minimal services, QNX 8.0.0 | QSTI: QNX 8.0 image with desktop (Wayland/XFCE), GPU options, package manager; its kernel configuration, startup scripts and services are different from the existing image (probable; not inspected) | generic x86_64 BSP image the user would build; "Experimental" maturity, validated only on listed boards |
| Timer/interrupt path under test | VirtualBox NEM's handling of guest timers and exit-free vCPUs (VirtualBox issue #1003 class) | QEMU/KVM timer injection, **plus** nested-virtualization costs | hardware timers (LAPIC/HPET/TSC) with no hypervisor |
| Source of the lateness it can implicate | hypervisor, host, or guest | a **different** hypervisor stack on the same host; nested layer added | the guest kernel and hardware only |
| Effort and risk | already done | download the image through the user's QSC account; WSL VM kept running; possibly install QEMU 10 (documented as "recommended", for graphics options); disk space; CPU contention with other VMs | needs a second PC or validated board; boot-order and disk risks; not prepared |
| Approvals needed | existing | image download (user's account), start of WSL VM and QEMU, any install | hardware and BIOS/boot decisions are the user's |
| Can it prove a root cause? | no | **no** (see section 2) | **yes**, in combination with the other platforms: the lateness disappearing natively would localise it to virtualization; persisting would localise it to the guest kernel or hardware |

## 2. What QEMU could and could not tell us

* If a TimeFence-free busy-versus-idle probe on QSTI/QEMU shows **no** coarse grid while the VirtualBox guest does, that is **suggestive** that the VirtualBox NEM path matters (H1/H4), with the caveats: the guest kernel build and configuration differ, and the nested layer may change timing in its own ways.
* If it **shows** the same grid, that does **not** prove the guest kernel is the cause: both runs sit on the same Windows hypervisor, and nesting can itself produce coarse timer behaviour. It would be inconclusive about the guest.
* In either case the absolute numbers are **not** native performance and must not be quoted as QNX timing. The QSTI docs do not claim timing fidelity for QEMU.
* Running it **at the same time** as other VMs on this laptop would add CPU contention and distort every measurement; it must be a separate, exclusive session.
* TCG (software emulation, no hardware virtualization) would avoid the Windows-hypervisor dependency but gives wall-clock timing that has nothing to do with real hardware; it is only useful for functional checks, not for timing questions. QNX does not document it for QSTI.

## 3. Recommendation

| Option | Verdict |
|---|---|
| QSTI on QEMU/KVM in WSL2 as a timer control | **PREPARE, lowest priority** (E4 in `S1_S2_TIMER_DIAGNOSTIC_PLAN.md`): modest, ambiguous value; worth doing only after the kernel-trace experiment (E2) and only if the user wants a second hypervisor data point. Needs several approvals. |
| QEMU as a replacement for native validation | **REJECT.** It is virtualised and, here, nested. |
| QSTI as the place to run TimeFence's product tests | **REJECT for now.** Different image and configuration from the frozen, validated one; results would not be comparable with the frozen evidence. |
| Native x86_64 | still the only experiment that can establish the root cause; **blocked, external** (needs hardware from the user) |

## 4. If the user chooses to proceed with E4 (what would be needed, none performed)

1. A QSC download of the QSTI-for-QEMU image under the user's own account (no credential is requested by the assistant).
2. The WSL VM running; the QEMU command from the documentation, with `-smp 1` and no graphics (`-nographic`, as in the documented base command) to keep the guest as close to the VirtualBox guest as the image allows. **Not** `-smp 4` as in the codelab, because the 2-vCPU behaviour is a separate question.
3. A way to get the TimeFence-free probe into the guest (the documented bridge network or a shared medium) and a bounded run with the same wrapper rules.
4. No change to the Windows, Hyper-V, WSL or VirtualBox configuration. If the nested setup needs a configuration change, the experiment stops there.
