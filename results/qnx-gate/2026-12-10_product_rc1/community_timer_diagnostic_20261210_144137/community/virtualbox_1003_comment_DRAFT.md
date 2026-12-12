# Draft comment for VirtualBox issue #1003 (NOT POSTED: GitHub session not available; see virtualbox_1003_relevance_assessment.md)

No source code, raw logs, usernames, VM identifiers, licence information or private paths are included.

---

Data point from a QNX guest, in case it helps. I am not claiming this is the same root cause.

**Setup:** Windows 11 host with Hyper-V/VBS active, VirtualBox 7.2.22, `HM: HMR3Init: Attempting fall back to NEM: VT-x is not available`, `NEM: Created partition ... APIC emulation mode: VirtualBox`, guest QNX 8.0.0 x86_64 (a microkernel RTOS, not Linux or Windows), **1 vCPU**, kvm paravirt, HPET off.

**Observation (1 vCPU):** a small user-space probe (no other software involved), three interleaved repetitions per condition, 1920 samples in the idle condition and 1920 in the busy condition (plus 600 samples of a process CPU-time timer, busy only).
- Idle guest: timer lateness (receipt minus scheduled expiry of CLOCK_MONOTONIC timers, and nanosleep overshoot) was mostly between 0 and about 2 ms; 5 of 1920 samples were 5 ms or more late (maximum 30 ms, unexplained).
- Same guest with one extra CPU-bound thread at a lower priority: lateness was up to about 20 ms, depended on the timer interval, and the receipt times of every series (1 ms to 50 ms intervals) repeated with a period between 10.34 and 10.48 ms in all three repetitions. `nanosleep(1 ms)` had a median of 10.35 ms.

So on this guest the coarse delivery appears only while the single vCPU runs guest code continuously, and it is on the order of 10 ms, which is what one would expect if timers were only serviced when something outside the guest interrupts the run. With one vCPU the timer vCPU is the only vCPU, which may be why we see a bounded delay of about 10 ms and not an unbounded freeze.

**Separately, with 2 vCPUs** the same guest does not wake a thread that sleeps for 100 ms until a spinning thread on the other vCPU finishes (about 3 s); it also happened with HPET on and with nested virtualization off. Unlike the Linux data in this issue, our notes say pinning the spinner to either CPU did not help; we did not test that systematically.

**What we have not done:** we have not tried a kicker workaround or a patched VirtualBox build, so we cannot say whether this is the mechanism described here. We have not measured on native hardware. If a test build with the proposed `TMR3.cpp` change becomes available, we can run the same idle-versus-busy comparison on it and report the numbers.
