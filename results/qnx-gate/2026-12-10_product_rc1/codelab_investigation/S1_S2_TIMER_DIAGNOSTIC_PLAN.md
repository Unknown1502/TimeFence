# S1_S2_TIMER_DIAGNOSTIC_PLAN.md

Additional timer experiments suggested by the QNX 8 tracing documentation and the QSTI/QEMU material. This **extends** `blocker_resolution/S1_S2_DIAGNOSTIC_DESIGN.md` (hypotheses H1-H4, probes 1-3, AR-3/AR-4/AR-5); it does not replace it. **Nothing in this file has been run. No timer setting, threshold, budget, window or acceptance criterion is changed by any experiment, and none is proposed to change.** Frozen results: S1 881-904 permille (limit <= 10), S2 p99 9.56-10.26 ms (limit <= 2 ms). The root cause remains **unproven**.

## 1. What is already known and what is not

| Known (frozen evidence, offline analysis) | Not known |
|---|---|
| 99.77-99.97 % of hard-mode overshoot accrues before the budget pulse is handled; handler about 7-8 microseconds | whether the late part is in the hypervisor/host, the guest interrupt path, or the guest scheduler |
| a grid of about 10.38 ms while the vCPU is busy; about 1 ms lateness when idle; both CPU-time and monotonic timers affected (TimeFence-free probe) | what the guest kernel sees: when the timer interrupt is actually taken |
| HRT cannot apply to CPU-time timers (documented EINVAL) | whether HRT changes a monotonic timer's lateness on this guest (probe 2b, prepared) |
| the 2-vCPU guest stalls on this VirtualBox | which vCPU placement triggers it (probe 3, prepared) |

## 2. Experiments

IDs follow on from the blocker-resolution design (probes 1, 2a, 2b, 3). All experiments are TimeFence-free (no `timefenced`, no `/dev/timefence`, no enrolment).

| ID | Experiment | Question | Needs | Status |
|---|---|---|---|---|
| **E0** | blocker-resolution AR-1 + AR-3 (`timer_probe2` on the 1-vCPU guest: monotonic idle/busy, `cpu-xproc` busy, busy with exits) | does a plain timer show the same lateness as the CPU-time timer; does it collapse with exits (H1)? | approval AR-1, AR-3 (already prepared) | **prepared**, unchanged; E1-E3 below build on it |
| **E1** | Read-only guest introspection: is the running kernel instrumented (`TraceEvent(_NTO_TRACE_QUERYSUPPORT)`, no ability needed), is `tracelogger` present, the tick/clock facts (`clock_getres`, `ClockPeriod` query) | prerequisite for E2; documented as a one-call query | a tiny new probe program or an existing utility; guest access = approval | not written; design only |
| **E2** | **Kernel-traced timer probe**: run the E0 workload with `tracelogger` capturing interrupt, thread and communication classes, and `traceprinter` offline; controls: the same probe untraced in the same session, and the idle baseline | in guest time, when is the timer interrupt taken, when is the pulse delivered, when does the receiver run? Is the lateness before the interrupt (hypervisor/host, or interrupts masked) or after it (guest scheduling)? | E1 passes; approval; `tracelogger` copied into `/tmp` (SDK file, not installed); guest access | design in `QNX_PROFILING_STRATEGY.md` section 4 |
| **E3** | Same as E2 with the exits variant | does regular kernel activity change the interrupt cadence that the guest sees (H1)? | as E2 | design only |
| **E4** | QSTI on QEMU (KVM, nested under the Windows hypervisor) running the same TimeFence-free probe, with one vCPU | a second virtual timer implementation under the same host: does the ~10 ms grid persist? | a downloaded QSTI image (user's QSC account), WSL VM running, QEMU 8.2.2 (installed) or 10 (an install, needs approval); a different guest kernel build and configuration than the existing guest | design only, **lowest priority**; see `QEMU_VIRTUALBOX_NATIVE_COMPARISON.md` for why it is weak evidence |
| **E5** | **Host-side snapshot during E0/E2** (read-only): active power plan, host CPU load and frequency, VM process priority class and thread count, VirtualBox log lines for the run | H4: does lateness correlate with host state? | no guest access; no setting changed; needs only to be run while E0/E2 runs | not written |
| **E6** | native hardware (`NATIVE_HARDWARE_READINESS.md`) | the only experiment that can turn a hypothesis into a root cause | hardware the user provides | blocked, external |

## 3. How each outcome would be read (interpretation, not acceptance criteria)

| E2 observation (traced busy run, with untraced control) | Reading | Next step |
|---|---|---|
| The timer interrupt is taken **on time** (close to the requested expiry) but the receiver runs late | the lateness is in the guest scheduling/dispatch path (H2-like or priority/accounting effect); the hypervisor is not the cause | inspect what ran in between (the trace shows it); possible guest-side fix |
| The interrupt is taken about **10 ms** after the requested expiry; no interrupts between; the vCPU shows no other kernel activity | the delay is before the guest sees an interrupt: hypervisor/host (H1/H4) **or** interrupts masked in the guest; trace alone cannot choose | E3 (exits), E5 (host), E4 and E6 (other platforms) |
| The cadence of interrupts is about 10 ms even when idle | the platform tick is coarse in general; inconsistent with the earlier idle data (about 1 ms): treat as a tool or trace effect and re-examine the control | compare with the untraced control |
| Traced and untraced distributions differ materially | tracing perturbs the phenomenon; **the traced run is not evidence of the untraced behaviour**; report both | reduce trace classes; do not interpret further |
| The logger reports dropped buffers or sequence gaps | the trace is invalid | rerun only with a new approval and smaller class set |
| E3 shifts lateness toward idle values | supports H1 (exit-free vCPU) | confirm with probe 3 (blocker resolution AR-4) |

No outcome proves a root cause by itself: a trace is taken inside the guest, so it cannot observe the hypervisor.

## 4. Safety, bounds, evidence

* **Workload**: `timer_probe2` only (bounded by `alarm`, monotonic deadline, `TimerTimeout`, priority-55 watchdog, host timeout; see the blocker-resolution wrapper). `tracelogger` runs for a bounded time (`-s`), with a shared-memory output size cap, and is stopped by the wrapper; one instance only.
* **Evidence**: new directories only, `results/qnx-gate/<YYYYMMDD_HHMMSS>_kernel_trace_probe/<label>/`, with `SHA256SUMS`; failed runs are kept. Existing evidence and existing directories are never written.
* **Stop conditions**: any non-zero exit, watchdog fired, cleanup failure, TimeFence process or `/dev/timefence` present, a missing end marker, trace data loss, ssh/scp failure. A failed run is a result; there is no automatic retry.
* **Rollback**: nothing persistent changes (files in `/tmp` and `/dev/shmem` only). The guest is not rebooted or reset by the plan; the running VM is not powered off, snapshotted or modified. Tracing is a runtime state of the instrumented kernel, switched off by `_NTO_TRACE_STOP`/logger exit; it is **not** a change of the kernel's timer configuration.
* **Resource use**: one more process (the logger) on a 1-vCPU guest, with kernel buffers of about 16 KB each per CPU (default 8 per CPU); RAM-only output.
* **Interaction with the governor**: none. S9, S11 and plan-conformant S2 are separate and remain unrun.

## 5. Approvals

Each of E1, E2/E3, E4 and E5 needs its own explicit approval (see `APPROVAL_REQUESTS.md`, CI-1 .. CI-5). The blocker-resolution approvals (AR-1 .. AR-5) are independent and still not given.

## 6. Why this is not a fix

Tracing observes; it does not change what the guest or hypervisor does. No experiment here tunes a timer, raises a priority, shortens a tick, or arms earlier. If a later result suggests a remedy it will be proposed separately with its own evidence and approval, and no acceptance criterion would be touched.
