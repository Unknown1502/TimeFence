# QNX_PROFILING_STRATEGY.md

Which QNX 8 facilities can measure what TimeFence needs, what each costs in measurement perturbation, and what may be done now. **Strategy only: no tool was run, no guest was touched, no production source changed.** Sources and confidence are in `CODELAB_RESEARCH.md` (P1-P8).

## 1. Principle: measurement overhead is not production behaviour

TimeFence's own numbers (S1, S2, S10) were taken **without** any tracer or profiler. They stay the product's behaviour numbers. Anything measured under a tracer or an instrumented build is a **diagnostic observation of the system while it is being observed**; it must be:

1. reported separately, never merged with or substituted for the frozen results;
2. compared with an **untraced control run of the same workload in the same session** (traced versus untraced distributions), because the documentation gives **no overhead figure** for kernel tracing (unknown) and a 10 ms-scale lateness can be changed by a perturbation of a few percent of CPU;
3. never used to change a threshold, a budget, a window or a pass/fail verdict.

Specific perturbations to expect (all **possible**, none quantified by the docs):

| Source | Effect |
|---|---|
| Kernel tracing (`procnto-smp-instr` + `tracelogger`) | extra work in every kernel call, interrupt and context switch while enabled; the logger process itself consumes CPU and priority-dependent time; buffers can overflow (data loss is documented as possible) |
| Writing the `.kev` file | disk I/O contends with the workload; `-M -S size` (shared-memory output) avoids disk |
| Function instrumentation (Application Profiler) | per-call cost; for a handler that runs for about 7 microseconds the instrumentation can be a large fraction of its runtime |
| An extra high-priority observer thread/process | changes the scheduling picture it is measuring (the existing `timer_probe2` receiver runs at SCHED_RR 20 and the spinner at 5, by design) |

## 2. Capability matrix

Rows: what TimeFence needs to measure. Columns: the facility. Cell: **Y** usable as is, **P** possible with preparation, **N** not suitable, **n/a** not applicable. Every "Y/P" is a capability from the documentation, not something demonstrated on this guest.

| Need | In-process clocks (`ClockCycles`, CLOCK_MONOTONIC, `clock_getcpuclockid`) | Kernel event trace (`tracelogger` + `traceprinter`) | Application Profiler, instrumented functions (`QPROF_FILE`) | Application Profiler, position sampling | `pidin`, `hogs`, `top` |
|---|---|---|---|---|---|
| **Governor CPU overhead** | **Y**: already done (S10: 0.20-0.80 % of one CPU, via the daemon's own CPU clock, INFO) | P: per-thread run time from context-switch events, independent of the daemon's own accounting | P: per-function share, but perturbs a very short handler | **N**: "doesn't work with an SDP 8.0 target" | P: coarse (not examined for resolution) |
| **Pulse-delivery latency** (timer expiry to receiver running) | **Y**: `timer_probe2` (prepared): requested-vs-receipt time on the same monotonic clock | **P, the best fit**: interrupt event, the kernel timer/pulse path and the thread's switch-in, on one CPU-stamped timeline | N | N | N |
| **Event-handling latency** (pulse received to enforcement done) | **Y**: already measured from governor events (PULSE to ENFORCE 7-8 microseconds hard) | P: confirms with an independent clock (user markers via `TraceEvent` insert-user-event) | P (perturbs) | N | N |
| **Process execution time** (is the CPU-time clock consistent with what ran) | **Y**: `clock_getcpuclockid` (used by product and probes) | P: sums of run intervals per thread from the trace = an **independent** accounting, useful for the plan-conformant S2 "agree within one tick" half (see `TIMEFENCE_ENGINEERING_RECOMMENDATIONS.md` R5) | N | N | P |
| **Scheduling delays** (ready-to-running) | P: only by inference | **P, the best fit**: thread state and context-switch events with priorities | N | N | N |

## 3. What a kernel trace can and cannot show about the S1/S2 lateness

* **Can show**: when, in guest time, a timer interrupt was **taken** by the kernel; whether the pulse was delivered at that instant; how long until the receiver thread ran; whether another thread (the spinner, a driver, the logger) held the CPU; whether interrupts arrive on a roughly 10 ms cadence while the vCPU is busy and at about 1 ms when idle.
* **Cannot show**: why the interrupt reached the guest late. If the trace shows the first timer interrupt after the requested expiry arriving at about 10 ms, the delay happened **before the guest kernel saw an interrupt**. That points at the virtual interrupt source (hypervisor or host) or at the guest keeping interrupts disabled, and a trace taken inside the guest cannot tell these apart (it cannot see the hypervisor; guest interrupt masking would need another check). If instead the interrupt arrives on time and the thread runs late, the cause is in the guest's scheduling path.
* **Cannot show** the host side at all (VirtualBox, WHP, Windows power state). Host-side evidence needs host-side tools (see `S1_S2_TIMER_DIAGNOSTIC_PLAN.md`, experiment E5).
* The trace timestamps are in the guest's `ClockCycles` domain: if the hypervisor presents a stalling or jumping virtual TSC, the timeline itself is affected (possible; not examined).

So a kernel trace **narrows** where the lateness arises relative to the guest kernel. It does not prove a root cause.

## 4. Proposed measurement design (prepared on paper, nothing executed)

1. **Workload**: the TimeFence-free `timer_probe2` (monotonic and `cpu-xproc`), never the governor. Its existing output (requested, target, receipt, elapsed) is the primary data; the trace is supporting.
2. **Kernel trace configuration** (documented options): root; one instance of `tracelogger`; capture to shared memory with a size cap (`-M -S size`) to keep disk I/O out of the measurement; fast (not wide) events; classes enabled **only** if needed, using `-F` to disable the kernel-calls class first and re-adding it only if the interrupt/thread/communication classes are not enough; ring mode (`-r`) to bound the data volume, with `-k` buffers per CPU raised if buffer loss is reported; trace for a bounded time (`-s`) that is shorter than the probe's own limit. Start `tracelogger` before the probe, stop it after.
3. **Controls in the same session** (essential): (a) the same probe untraced; (b) the same probe traced; (c) the trace with the probe idle (no spinner) to see the baseline interrupt cadence.
4. **Offline analysis on the Windows host** with the SDK's `traceprinter.exe` into text, then a small awk script (host-testable) that, per probe sample, finds the interrupt and switch-in events and computes: expiry to interrupt, interrupt to pulse, pulse to receiver running. The `.kev` text format of this SDK was **not examined** (no sample exists), so the parser is not written yet; writing it blind would be guesswork.
5. **Data-loss check**: every trace is rejected as evidence if the logger reports dropped buffers or if per-CPU sequence numbers show gaps.
6. **Cleanup**: tracing stopped (`_NTO_TRACE_STOP`/process exit), no leftover `tracelogger`, no `.kev` left in `/dev/shmem` (RAM), pidin check, as in the existing wrapper.

Prerequisite checks that need guest access (read-only, still require approval): whether the **running** kernel is instrumented (`TraceEvent(_NTO_TRACE_QUERYSUPPORT)` needs no ability; the build recipe says `procnto-smp-instr`, the running kernel was not queried), whether `tracelogger` exists on the guest (probably not; the SDK copy would have to be placed in `/tmp`), and whether the guest's CPU count and `ClockCycles` behave (one vCPU, so the multicore synchronisation caveat does not apply).

## 5. What can be done now without approval

* Write this strategy and the plan (done).
* Prepare the **analysis script design**; do not write a parser for an unseen format.
* Nothing that touches the guest, the VM, WSL configuration or the SDK.

## 6. Application Profiler and function instrumentation: recommendation

Not recommended now (DEFER). Position sampling is documented as not working on SDP 8.0. Instrumented function timing needs a **separate non-frozen build** of the product with instrumentation, would perturb a handler that costs microseconds, would produce binaries that are not the validated ones, and the question that matters (why the pulse is late) is **before** the handler, where function profiling does not look. The handler cost is already measured from governor event timestamps.
