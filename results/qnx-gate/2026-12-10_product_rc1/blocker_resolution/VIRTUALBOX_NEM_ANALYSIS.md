# VIRTUALBOX_NEM_ANALYSIS.md

Question: is the late timer delivery in the QNX 8.0.0 guest explained by the VirtualBox NEM/WHP backend, and can anything be done about it from this project? Sources and confidence levels are in `RESEARCH_SOURCES.md` section C. Nothing was executed on a guest for this document.

## 1. The platform

| Item | Value | Source |
|---|---|---|
| Host | Windows 11, Intel i5-1135G7 (4 cores / 8 threads), Hyper-V/VBS hypervisor present | `host_validation/host_inspection_run1.txt` |
| VirtualBox | 7.2.22r175245 on the **NEM/WHP** backend (`HM: HMR3Init: Attempting fall back to NEM: VT-x is not available`, `NEM: Created partition ... APIC emulation mode: VirtualBox`) | VBox.log lines in `community_timer_diagnostic_*/preflight/vbox_log_backend_lines.txt` |
| Guest | QNX 8.0.0 x86_64 (`procnto-smp-instr`), **1 vCPU**, kvm paravirt clock, HPET off, ClockPeriod 1 ms | frozen evidence, `timefence-qnx` |
| VMs | `timefence-qnx` (running, the validated baseline; never rebooted or reset), `timefence-qnx-baseline-1vcpu`, `timefence-qnx-2vcpu-diag` (throw-away 2-vCPU clone), `timefence-qnx-diag-recovery-20261210` (all powered off), `SIFT-Workstation` (not ours, untouched) | `VBoxManage list vms` |
| Hyper-V / VBS / Memory Integrity / BCD | **unchanged and must stay unchanged** (mission rule) | - |

## 2. What the upstream report says (issue #1003, all claims are the reporters' and none were reproduced here)

<https://github.com/VirtualBox/virtualbox/issues/1003>, "NEM (Windows): guest freezes when the timer vCPU runs guest code without exits". Open, labelled bug, no assignee, no maintainer reply when read, reported against 7.2.22 and unchanged on `main`.

1. `WHvRunVirtualProcessor` has no timeout.
2. The timer vCPU is the **last** vCPU (`idTimerCpu = cCpus - 1`).
3. A vCPU that runs guest code without VM exits is not cancelled when a timer becomes due.
4. The 10 ms `tmR3TimerCallback` skips its poke when `VMCPU_FF_TIMER` is already set.
5. Reporters' workaround: a host-side kicker that forces an exit every few milliseconds.

No VirtualBox release note through 7.2.22 mentions a fix. No official build with a fix was found.

## 3. Does it fit our data?

| Observation (own evidence) | #1003 mechanism predicts | Fit |
|---|---|---|
| 1 vCPU, guest idle: timers ~1 ms late (community diagnostic: CLOCK_MONOTONIC lateness p50 about 0.5-1.0 ms and p99 1.5-1.9 ms for the 1-25 ms series; the 50 ms mono series and the 10 ms nanosleep series show 9-12 ms p99 tails) | vCPU halts, exits often, timers served normally | consistent |
| 1 vCPU, spinner running: CLOCK_MONOTONIC **and** CPU-time timers on a ~10.4 ms grid (Rayleigh, independent intervals, p_corr 1e-11 to 1e-17) | the only vCPU is the timer vCPU; it runs exit-free; only the 10 ms callback wakes it; delay bounded by about 10 ms | consistent |
| TimeFence S2 pre-pulse overshoot roughly uniform 0-10 ms (p50 5.3-5.6, p95 9.3-9.5 ms) | the same | consistent (shape observation, `S1_S2_DIAGNOSTIC_DESIGN.md` section 2) |
| 2 vCPU: `sleep 1` hangs while a hog spins on the other CPU (about 3 s); also with HPET on and nested virtualisation off | the timer vCPU (last) is exit-free, the other vCPU has pending work | consistent |
| 2 vCPU: pinning the hog to either CPU (`on -C`) did not help (earlier notes; not tested systematically) | no stall when the hog is on CPU 0 and CPU 1 (the timer vCPU) is idle | **contradicts** the single-mechanism reading, or the earlier pinning did not hold |

So the mechanism is **consistent** with four of five observations and **in tension** with the fifth. That is why probe 3 conditions D1-D4 are the decisive part of the experiment plan (`S1_S2_DIAGNOSTIC_DESIGN.md` section 4). Until they run, the status is: *plausible, unverified; the QNX guest is a non-Linux, non-Windows data point that the issue does not have.*

## 4. What can and cannot be done from here

| Option | Possible? | Why |
|---|---|---|
| Install a newer VirtualBox | **no fix exists** through 7.2.22; installing is also an approval item | changelog |
| Build VirtualBox with the proposed `TMR3.cpp` change | not available (needs a test-signed driver and a build environment) | issue text |
| Host-side kicker during a busy run (`VBoxManage debugvm ... getregisters --cpu=0 rip` every 2 ms) | possible, **a discriminating experiment only**, never a product fix; needs separate approval | `community/virtualbox_1003_relevance_assessment.md` |
| Disable Hyper-V/VBS to get native VT-x | **forbidden** by the mission rules (and a security trade-off) | rules |
| Other hypervisor on the same host (QEMU/WHPX, VMware Workstation, Hyper-V VM) | not tried; installs are approval items; QEMU/WHPX uses the same Windows Hypervisor Platform and may share the behaviour | `S1_S2` |
| Native hardware | no separate suitable machine; the laptop must not be repurposed | `NATIVE_HARDWARE_READINESS.md` |
| Post a short caveated comment on #1003 | **drafted, not posted**: the browser session is signed out of GitHub; no credentials are requested or stored | `community/virtualbox_1003_comment_DRAFT.md` |

## 5. Conclusions

* **Proven:** the lateness exists without TimeFence (community diagnostic), on both CLOCK_MONOTONIC and CPU-time timers, and in the governor it accrues almost entirely before the pulse is handled.
* **Possible (consistent, untested):** the NEM exit-free-vCPU mechanism of #1003.
* **Weakened:** a CPU-time-timer-specific kernel cause (H2): CLOCK_MONOTONIC timers behave the same when busy.
* **Unknown:** whether the QNX kernel or the host scheduler contributes; whether 8.0.6 changes anything.
* **Blocked, external:** a VirtualBox fix (none exists); multicore operation on this stack. The project makes **no multicore claim** and no native-performance claim.
