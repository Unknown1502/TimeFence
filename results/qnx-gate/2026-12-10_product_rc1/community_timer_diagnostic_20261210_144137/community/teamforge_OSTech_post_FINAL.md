# TeamForge post, final text (PUBLISHED 2026-12-10, see teamforge_publication_record.md)

Target: community.qnx.com, project "QNX Operating System" (projects.core_os), forum **OSTech** (discussion.newcode:
"SMP / processes and memory management / Libraries / Interrupt / scheduling / partitioning ... code, bug reports, system architecture").

Subject:

    QNX 8.0 timer delivery under load in VirtualBox (NEM/WHP): looking for guidance

Body (plain text; no logs and no source code attached):

---

I am developing TimeFence, an independent user-space prototype for event-driven CPU-overrun control on QNX 8.0. On a QNX 8.0.0 x86_64 guest under VirtualBox 7.2.22 (Windows host, NEM/Windows Hypervisor Platform backend, 1 vCPU), timer events arrive late and on a coarse grid while the vCPU is busy, and arrive about as expected when the guest is idle. I am not claiming a QNX kernel defect and I have no result from native hardware.

ENVIRONMENT
- QNX SDP 8.0 guest, x86_64, procnto-smp-instr, ClockPeriod() reports 1000000 ns, clock_getres(CLOCK_MONOTONIC) = 1 ms
- VirtualBox 7.2.22, VBox.log: "HM: HMR3Init: Attempting fall back to NEM: VT-x is not available", "NEM: Created partition ... APIC emulation mode: VirtualBox", paravirtprovider kvm, HPET off, 1 vCPU
- Windows 11 host with Hyper-V/VBS active (so VirtualBox uses NEM); host timer resolution 0.98 ms

IDLE VERSUS BUSY MEASUREMENT (no TimeFence code involved)
A small probe, 3 interleaved repetitions per condition (idle1, busy1, idle2, busy2, idle3, busy3). Main thread SCHED_RR 20, pulses at priority 20. Busy condition: one extra SCHED_RR priority-5 thread spinning (so the guest stays reachable); idle condition: no spinner. Times in ms, pooled over the 3 repetitions (the repetitions agree closely).

  nanosleep(), elapsed on CLOCK_MONOTONIC          idle: p50 / p99 / max        busy: p50 / p99 / max
    nanosleep(1 ms),  n=900                        1.97 /  2.81 /  3.33         10.35 / 20.76 / 37.47
    nanosleep(10 ms), n=300                       10.96 / 21.95 / 40.00         20.71 / 22.89 / 31.41

  timer_create(CLOCK_MONOTONIC) + SIGEV_PULSE, armed with an absolute expiry; lateness = time when MsgReceivePulse() returned minus the scheduled expiry, n=120 per row
    interval  1 ms                                 0.97 /  1.67 /  1.88          9.42 / 19.85 / 20.07
    interval  2.5 ms                               0.49 /  1.53 /  2.03          7.90 / 18.24 / 18.36
    interval  5 ms                                 0.94 /  1.79 /  2.12          5.40 / 16.22 / 16.28
    interval 10 ms                                 0.96 /  1.49 /  1.64         10.64 / 11.27 / 11.48
    interval 25 ms                                 0.97 /  1.92 /  2.34          6.24 / 17.07 / 17.68
    interval 50 ms                                 0.93 /  9.29 /  9.59          2.13 / 12.63 / 12.94

  Process CPU-clock timer (timer_create on the CPU clock of the process, SIGEV_PULSE), overshoot in CPU time, busy only, n=120 per row
  (a sleeping process accumulates no CPU time, so this timer cannot be tested on an idle guest)
    budget 2.5 / 5 / 10 / 25 / 50 ms:  p50 = 7.78 / 5.26 / 0.35 / 5.83 / 1.42,  p99 = 18.43 / 16.01 / 10.82 / 16.43 / 11.85

What I see:
- Idle: lateness mostly between 0 and about 2 ms (compatible with a 1 ms tick alignment). 5 of 1920 idle samples were 5 ms or more late (maximum 30 ms); I have no explanation for those.
- Busy: lateness depends on the interval and is as large as about 20 ms. Receipt times of every series, for every interval, repeat with a period of 10.34 to 10.48 ms (Rayleigh test, p below 1e-10, in all three busy repetitions). The idle series show no such period across intervals (the only strong idle peak is the 50 ms series, whose spacing of about 51 ms is simply 5 x 10.2 ms, an artifact of arming each timer right after the previous one). The 10.4 ms period matches what I saw earlier in a different test (below).
- This shows load dependence on this guest. It does not by itself tell me whether the cause is the hypervisor or the guest.

WHY I CARE
My governor reacts about 47 microseconds (adaptive mode) or 7 to 8 microseconds (hard mode) after it receives a CPU-budget pulse, but the pulse itself is late. The pre-registered acceptance criteria S1 (at most 10 permille over-budget CPU in a 10 ms window) and S2 (p99 budget overshoot of at most 2 ms) failed in all three runs on this guest (S1: 881 to 904 permille; S2: p99 9.56 to 10.26 ms). I did not change thresholds, budgets or windows. A host-side model that uses the real governor code meets both criteria with exact timers and fails both with a 10.4 ms timer grid; that shows the grid is sufficient to explain the failures, not that it is the cause.

POSSIBLY RELATED (UNCONFIRMED)
- VirtualBox issue #1003 (github.com/VirtualBox/virtualbox/issues/1003, reported against 7.2.22, open) describes, from a code reading with Linux and Windows guests, the NEM backend not interrupting a vCPU that is running guest code without VM exits until a 10 ms host timer callback pokes it. That would be compatible with busy-versus-idle behaviour like the above. I have NOT shown that it applies to my QNX guest, and I am not claiming it does.
- QNX staff replies in the "QNX 8 : ClockPeriod() can no longer be used to set clock period" thread say default timers are still tick-aligned (1 ms default). That should account for at most about 1 ms of lateness, not 10 ms.
- In the OSTech thread "QNX 8.0.4 x86_64 platform 'Haswell' system timer delay", QNX staff say QNX 8 needs a per-processor timer and on x86 that is the LAPIC timer, with no other choice. So I assume the guest uses the (emulated) LAPIC timer whatever the HPET setting; please correct me if that is wrong.
- With 2 vCPUs, a thread sleeping for 100 ms was not woken for about 3 s, until the other vCPU stopped spinning (also with HPET on and with nested virtualization off). I have not found the cause and I do not claim it is the same mechanism.

QUESTIONS
1. Are there known QNX 8.0 timer-delivery limitations under VirtualBox NEM/WHP, in particular for a busy guest CPU?
2. Which clocks and timer APIs do you recommend for low-jitter CPU-budget enforcement on QNX 8.0? Is a CPU-time timer (timer_create() on the process CPU clock with SIGEV_PULSE) the right tool, or is something else preferable?
3. Does the 1 ms tick alignment of default timers apply to CPU-time SIGEV_PULSE timers? The documentation of TimerSettime() says TIMER_TOLERANCE fails with EINVAL for CPU-time timers, so can high-resolution timers be used for them at all?
4. What diagnostic would you suggest to separate hypervisor-induced timer delay from guest-kernel timer behaviour (for example, a busy guest that also causes regular VM exits)?
5. Is there a recommended diagnostic for multi-vCPU timer stalls in this environment?
6. Can you recommend a native-hardware setup suitable for this kind of validation?

I can share the probe source and the logs on request. Thank you.
