# TIMEFENCE_ENGINEERING_RECOMMENDATIONS.md

Recommendations derived from the official QNX codelabs and QNX 8 documentation (`CODELAB_RESEARCH.md`). Classification: **IMPLEMENT NOW** (documentation or a safe host-side improvement), **PREPARE** (test or experiment design that needs approval), **DEFER** (no immediate benefit), **REJECT** (irrelevant or technically unsuitable).

**No recommendation here resolves a release blocker.** S1 and S2 still fail, the root cause is unproven, native hardware is unavailable, and S9, S11, plan-conformant S2 and the blocker-resolution probes are still unrun and unapproved. Nothing was changed in production source, thresholds, QNX timer settings, frozen evidence or any VM; nothing was committed.

## Summary

| ID | Recommendation | Class | Approval for a new experiment? | Implementation change? |
|---|---|---|---|---|
| R1 | Kernel-trace a TimeFence-free timer probe (`tracelogger` + `traceprinter`) | **PREPARE** | yes (CI-2) | no production change; a new wrapper step |
| R2 | Read-only guest query: is the running kernel instrumented, is `tracelogger` present | **PREPARE** | yes (CI-1) | a tiny new probe or an existing utility |
| R3 | Record the measurement boundary: traced/instrumented runs are diagnostic, S10 overhead is the daemon's own CPU clock | **IMPLEMENT NOW** (documentation in this directory; repo docs untouched) | no | none |
| R4 | Insert user trace markers from the probe into the kernel trace | **PREPARE** | yes (with R1) | prepared probe changes (new hash); no production change |
| R5 | Use the kernel trace as an independent CPU-accounting source for the plan-conformant S2 | **PREPARE** | yes (it runs the governor) | an offline evaluator; no production change |
| R6 | QSTI on QEMU/KVM as a second-hypervisor timer control | **PREPARE** (lowest priority) | yes (several) | none |
| R7 | Self-hosted Developer Desktop for native builds/debug | **DEFER** | no | none |
| R8 | Build reproducibility: keep the current repo-root build; trial `-fdebug-prefix-map` in a scratch copy | **PREPARE** (host-side trial, no guest) | no (host compile only) | build-script change only if the trial succeeds and the user agrees |
| R9 | Application Profiler: function-runtime instrumentation | **DEFER**; position sampling **REJECT** | n/a | would need an instrumented non-frozen build |
| R10 | AI agents on the target (Claude Code, Gemini CLI, qnx-agent-skills) | **REJECT** | n/a | none |
| R11 | Host-side read-only snapshot during probe runs (power plan, host load, VM process) | **PREPARE** | no for the script; it is only useful during an approved run | a new read-only host script |
| R12 | Other codelabs (camera, ML, graphics, OTA, storage, porting) | **REJECT** | n/a | none |

## Details

### R1. Kernel-trace a TimeFence-free timer probe: PREPARE
* **Documentation**: <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.utilities/topic/t/tracelogger.html>, <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.ide.userguide/topic/kernel_tracing_process.html>.
* **Tool/API**: `tracelogger` (root; instrumented `procnto` which QNX says it ships exclusively), `traceprinter` (host `traceprinter.exe` exists in the SDK), `TraceEvent()`.
* **Expected benefit**: the only available way to see, on one CPU-stamped guest timeline, when the timer interrupt is taken, when the pulse is delivered and when the receiver runs. It splits "late before the guest saw an interrupt" from "late in the guest's dispatch".
* **Measurement limitations**: taken inside the guest, it cannot see the hypervisor or the host; documented data loss is possible; the overhead is **not quantified** by the documentation, so traced and untraced controls in the same session are mandatory; the `.kev` text format of this SDK was not examined and no parser exists.
* **Implementation changes**: none to production; a wrapper step and an offline script (not yet written).
* **Approval**: **required** (guest access, a new process on the guest, CI-2). Plan: `S1_S2_TIMER_DIAGNOSTIC_PLAN.md` E2/E3.

### R2. Read-only guest introspection: PREPARE
* **Documentation**: TraceEvent() <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/traceevent.html> (`_NTO_TRACE_QUERYSUPPORT`, no ability needed).
* **Benefit**: confirms that the running kernel is instrumented (the build recipe `C:\tf-qnx\vbox\output\build\ifs.build` says `procnto-smp-instr`, not queried live) and whether `tracelogger` is in the guest image (a `grep` of the build files did not find it).
* **Limitations**: proves only those two facts.
* **Implementation changes**: a one-call probe (a new prepared program) or an existing utility; none to production.
* **Approval**: **required** (any guest access, CI-1).

### R3. Record the measurement boundary: IMPLEMENT NOW (documentation, in this directory)
* **Content** (already in `QNX_PROFILING_STRATEGY.md` section 1): traced or instrumented results are diagnostics, reported separately with untraced controls and never merged with frozen results; the S10 governor overhead (0.20-0.80 % of one CPU, INFO) is measured from the daemon's own CPU clock and is not an independent figure (a trace could cross-check it).
* **Not done**: the repository documents (`docs/LIMITS.md`, `docs/RESULTS.md`) were **not edited** for this. Proposed wording, for your decision: "Overhead measurement: the S10 governor cost is taken from the daemon's own process CPU clock. Results taken under kernel tracing or code instrumentation are diagnostic observations and are not product behaviour."
* **Approval**: none for this text; editing repo docs is your call.

### R4. User trace markers: PREPARE
* **Documentation**: TraceEvent() user-event commands (`_NTO_TRACE_INSERTSUSEREVENT`, `_NTO_TRACE_INSERTUSRSTREVENT`) at the TraceEvent page above.
* **Benefit**: lets `timer_probe2` mark "armed" and "received" (with the sample index) in the kernel stream, so each sample can be joined to its interrupt and context-switch events without guessing from time alone.
* **Limitations**: whether insert-user-event needs `PROCMGR_AID_TRACE` was not determined from the page text I examined (the page puts commands in permission categories); the marker call itself adds a kernel call to the measured path.
* **Implementation changes**: a **new version of the prepared probe** (new source, new host tests, new binary hash; the validated hash `64c8eec2...` would no longer apply). No production change.
* **Approval**: before the new probe runs, yes.

### R5. Trace-based independent accounting for the plan-conformant S2: PREPARE
* **Benefit**: the plan's S2 asks that the governor's per-window consumption and an **independent** measurement agree within one tick per member. A kernel trace gives per-thread run intervals from the kernel itself, independent of the CPU-clock reads the governor uses. This could fill the "observer" that the blocker-resolution work found missing.
* **Limitations**: **possible, not shown**: whether trace-derived run time and the CPU clock are different measurements (QNX may derive both from the same kernel accounting; not established); tracing perturbs the very windows being measured (S2 is itself a timing-sensitive test); `traceprinter` format unseen.
* **Implementation changes**: an offline evaluator; none to production.
* **Approval**: required, and it starts the governor, so the full blocker-resolution AR-7 conditions apply (user decisions on sampler, mode, window; `docs/STARTUP_REPORT.md` approval).

### R6. QSTI on QEMU/KVM as a timer control: PREPARE, lowest priority
* **Documentation**: <https://qnx.github.io/codelabs/qsti-qemu-on-wsl/index.html>, <https://www.qnx.com/developers/docs/qnxeverywhere/com.qnx.doc.target_images/topic/qsti_qemu/getting_started.html>.
* **Benefit**: a second virtual-timer implementation under the same host. Weak evidence: nested KVM under the Windows hypervisor, different guest image (`QEMU_VIRTUALBOX_NATIVE_COMPARISON.md`).
* **Limitations**: not native; not comparable with frozen evidence; ambiguous either way.
* **Implementation changes**: none.
* **Approval**: required for each step (image download under the user's account, WSL VM and QEMU run, any QEMU upgrade).

### R7. Self-hosted Developer Desktop: DEFER
* **Documentation**: <https://www.qnx.com/developers/docs/qnxeverywhere/com.qnx.doc.qdd/topic/about.html>.
* **Assessment**: the Windows `qcc` workflow already builds `-Werror`-clean, reproducibly, and deploys by `scp` to the guest; `ntox86_64-gdb.exe`, `traceprinter.exe` and `gprof` are on the host. The Developer Desktop would only add a second toolchain and a second target image. A native compile of the product with the self-hosted clang could serve as an independent warning check, but it is not needed for any current blocker.
* **Revisit if**: a QSTI image is obtained for R6 anyway.

### R8. Build reproducibility: PREPARE (host-side trial only)
* **Context**: the frozen binaries rebuild **byte-identically only when built from the repository root**, because the compile directory is embedded in debug information (recorded earlier; the blocker-resolution `build_trial_*` showed the same for the prepared tools). The apk/sysroot codelab (<https://qnx.github.io/codelabs/apk-based-cross-compile/index.html>) addresses third-party dependencies; TimeFence has none beyond the QNX C library.
* **Candidate**: GCC's `-fdebug-prefix-map` to strip the build directory from debug info. Whether `qcc` passes it through was **not tested**.
* **Plan**: compile one prepared tool in a **scratch copy**, from two different working directories, with and without the flag, and compare hashes. Compile only; no guest; no repository file touched.
* **Limitations**: it would change the compile command, hence the hashes of any new build; it must never be applied to rebuild or replace frozen binaries.
* **Approval**: not required for a scratch compile; changing the repository's build files is your decision.

### R9. Application Profiler: DEFER (function timing), REJECT (position sampling)
* **Documentation**: <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.ide.userguide/topic/running_perftools_cmdline.html>.
* Position sampling "doesn't work with an SDP 8.0 target": nothing to implement. Function-runtime instrumentation (`QPROF_FILE`, or `QPROF_KERNEL_TRACE=1` with `tracelogger`) needs an instrumented, non-validated build, perturbs a roughly 7 microsecond handler, and looks at the wrong place (the lateness is before the handler). Revisit only if a later trace shows time lost **inside** the governor.

### R10. AI agents on the target: REJECT
* The Claude Code codelab runs the agent on the QNX target, needs an Internet connection and a paid account, and sends code and context to an external service from the target. That conflicts with the project's rule against external transmission without authorisation and has no bearing on timing. The Gemini CLI codelab is the same. The `qnx-agent-skills` repository is a porting workflow (assessed earlier). Nothing is lost by not using them.

### R11. Host-side read-only snapshot: PREPARE
* **Purpose**: H4 (host scheduling). While an approved probe runs, record the host's active power plan, CPU load and frequency, the VirtualBox VM process priority and thread count, and the VM log lines for that run. Read-only queries only; no setting changed. The earlier `host_inspection_run1.txt` is a template for the style.
* **Limitation**: correlation only.
* **Approval**: the script itself needs none; it is only meaningful alongside an approved run.

### R12. Other codelabs: REJECT
Camera, MediaPipe, TFLite, llama.cpp, Godot, Epiphany, Maelstrom, Mender, NVMe, Alpine porting and the contribution guides address other problems. None improves timing diagnostics, overrun measurement, overhead measurement, QNX-native debugging, build reproducibility or release confidence for TimeFence.

## What the research does not offer

* **Test coverage and release confidence**: no codelab or profiling document adds test coverage. The honest additions are the experiments above, which produce evidence, not coverage. The existing host tests, mutation checks and frozen target suites are unchanged.
* **A fix**: nothing found supports changing a timer configuration or arming strategy. The documentation says HRT does not apply to CPU-time timers (`blocker_resolution/RESEARCH_SOURCES.md` B).
