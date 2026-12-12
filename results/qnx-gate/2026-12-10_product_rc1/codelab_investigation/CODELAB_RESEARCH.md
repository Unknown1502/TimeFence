# CODELAB_RESEARCH.md

Read-only research, 2026-12-10. **Nothing was run on any QNX guest, `timefenced` was not started, nothing was installed or downloaded into the project, no production source, threshold, QNX timer setting, VM, Windows/Hyper-V/WSL/VirtualBox/BCD configuration or frozen evidence was changed, and nothing was committed.** The only host actions were web reads and read-only local inspection (listed in section 6).

Confidence words: **proven** (stated in the cited page or seen in a local file), **probable**, **possible**, **unknown**.

## 1. What the official codelab catalogue contains

Source: <https://qnx.github.io/codelabs/> (20 codelabs, read 2026-12-10).

**There is no official codelab about profiling, tracing, timers, timing diagnostics or scheduling.** The catalogue is about getting started (QSTI on QEMU, licence), self-hosted development (Developer Desktop), porting and open source, AI/ML, cameras, graphics, OTA, contribution. The useful engineering material for TimeFence is therefore in the QNX 8 **documentation** that the codelabs point to, not in the codelabs themselves.

| Codelab | Relevant to TimeFence? | Why | Classification (section 5 of `TIMEFENCE_ENGINEERING_RECOMMENDATIONS.md`) |
|---|---|---|---|
| Running QSTI on QEMU using Ubuntu | **Partly**: an independent hypervisor to test the timer finding | see section 2 | PREPARE (R6) |
| Running QSTI on QEMU using WSL | **Partly**: the only Windows route QNX documents | needs `--enable-kvm` inside WSL (nested) | PREPARE (R6), with the caveat in section 2 |
| Cross-compile for QNX Using Open Source Packages | Marginal | apk-managed sysroot for third-party libraries; TimeFence has none | DEFER (R8) |
| Use Claude Code on QNX Developer Desktop | No | runs an AI agent on the target, needs Internet and a paid account | REJECT (R10) |
| Set up the QNX agent-skills repository | Already assessed | porting (aports) workflow; see `blocker_resolution/RESEARCH_SOURCES.md` G | REJECT for this project (R10) |
| Get a Free Non-Commercial QNX 8.0 License | No (the SDP is already installed) | licence already in place; no change permitted | REJECT |
| Self-hosted Developer Desktop (via the QDD guide, not a codelab) | Partly | native compile and debug, see `QEMU_VIRTUALBOX_NATIVE_COMPARISON.md` | DEFER (R7) |
| Gemini CLI on QNX Developer Desktop | No | external AI service on the target | REJECT (R10) |
| Mender client on Raspberry Pi 5; NVMe SSD; two camera codelabs; MediaPipe x2; MobileNet/TFLite; llama.cpp/Vulkan; Maelstrom; Godot; Epiphany; Alpine package porting; OSS contribution (x2); creating a codelab | No | different problem domains (OTA, storage, camera, ML, graphics, porting, contribution) | REJECT |

## 2. QSTI on QEMU: what the official pages say

Sources: <https://qnx.github.io/codelabs/setup-qsti-qemu-on-ubuntu/index.html>, <https://qnx.github.io/codelabs/qsti-qemu-on-wsl/index.html>, <https://www.qnx.com/developers/docs/qnxeverywhere/com.qnx.doc.target_images/topic/qsti_qemu/getting_started.html>, `.../additional_specs.html` (all read 2026-12-10).

| Statement (as documented) | Relevance | Confidence |
|---|---|---|
| Ubuntu 22.04 or 24.04 host; a free non-commercial QNX SDP 8.0 licence; QNX Software Center to obtain the image | The image comes from QSC under the user's own account; I did not and will not request credentials | proven |
| The documented launch command uses `--enable-kvm`, `-smp N`, `-m`, `--cpu host,host-phys-bits-limit=39` (Intel) or `40` (AMD), a bridge network (`virbr0`) and Virtio devices; QEMU 10 is "recommended" for graphics/Vulkan options | Acceleration is **KVM**. No WHPX or TCG configuration is documented by QNX | proven |
| The WSL codelab: Windows 11 x86_64, `wsl --install`, `apt install qemu-system qemu-kvm libvirt-...`, the same `--enable-kvm` command with `-smp 4 -m 8G` | On Windows, QNX documents KVM **inside WSL2**, i.e. nested virtualization | proven |
| The Developer Desktop (self-hosted compile) is inside the QSTI image | See section 4 | proven |
| QSTI is a quick-start image with a desktop (Wayland/XFCE, GPU options) | Not a minimal timing-test image; its kernel configuration, timer settings and services are not the same as the existing `mkqnximage` guest | probable (inferred from the docs and the QDD guide) |

**Local fact check (read-only, this session):** the WSL distro `kinwise-ubuntu` is WSL2 (kernel 6.6.87.2-microsoft-standard-WSL2), `/dev/kvm` exists, `vmx` is exposed (so nested virtualization is available to the distro), `qemu-system-x86_64` 8.2.2 is already installed, 8 vCPUs and about 7.7 GiB visible to the distro, `.wslconfig` sets 8 GB memory and a swap file on `D:`. `wsl -l -v` showed both distros `Stopped` before the check. **Consequence: a QSTI/QEMU run on this machine would be KVM nested under the Windows hypervisor** (the same Windows Hypervisor Platform that VirtualBox NEM uses), which is a different, non-native, and non-comparable timing environment. See `QEMU_VIRTUALBOX_NATIVE_COMPARISON.md`.

## 3. QNX 8 profiling and tracing documentation

| ID | Source | Documented behaviour (quoted or closely paraphrased) | Relevance | Confidence |
|---|---|---|---|---|
| P1 | tracelogger <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.utilities/topic/t/tracelogger.html> | "You must be root." "your system must be running an instrumented version of procnto. **We ship only instrumented versions.**" Modes: continuous, daemon (`-d1`, leaves control to `TraceEvent()`), iterations (default `-n32`), ring (`-r`), time-based (`-s`). Output `/dev/shmem/tracebuffer.kev` by default; `-M -S size` to shared memory; `-F` filters classes (kernel calls, interrupt, process, thread, communication, system); `-k` buffers per CPU (default 8, ~16 KB each); `-w` wide events (default fast). "Run only one instance"; do not run it together with qconn tracing. "We require that the hardware underlying ClockCycles() be synchronized across all processors" (matters for multicore only). | The tool that can show **when** the guest took the timer interrupt and **when** the pulse thread ran, in one timestamp domain | proven |
| P2 | How kernel event tracing works <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.ide.userguide/topic/kernel_tracing_process.html> | The instrumented kernel (`procnto*-instr`) writes "time-stamped and CPU-stamped events" for kernel calls, interrupts, process and thread activity, context switches, message passing and signalling. Filtering "improves system performance during tracing". "There's nothing in qconn that prevents data loss if it can't keep up with the kernel's writing of data." `traceprinter` (part of the SDP) prints `.kev` files. | Confirms what is observable, and that data loss is possible (must be checked) | proven |
| P3 | TraceEvent() <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/traceevent.html> | Capturing needs the trace ability (`PROCMGR_AID_TRACE`) and registering as the single trace-logging process; events are captured **per CPU**; `_NTO_TRACE_QUERYSUPPORT` (no ability needed) "Returns _NTO_TRACE_SUPPINSTR if instrumentation is enabled"; user events `_NTO_TRACE_INSERTSUSEREVENT` / `INSERTUSRSTREVENT` insert markers into the stream; EPERM without the ability. | A TimeFence-free probe could mark its own arm/receive points inside the kernel trace | proven |
| P4 | Application Profiler <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.ide.userguide/topic/appprofiler_purpose.html> | "measure precise function runtimes or obtain runtime estimates based on execution position sampling"; the profiled binary is built with debug information; IDE-centred. | Function-level cost of the governor | proven |
| P5 | Command-line measurement <https://www.qnx.com/developers/docs/8.0/com.qnx.doc.ide.userguide/topic/running_perftools_cmdline.html> | "**Position sampling profiling doesn't work with an SDP 8.0 target.**" Function runtime measurement: set `QPROF_FILE` (`.ptrace`); no per-thread data and no shared-library data from the command line. `QPROF_KERNEL_TRACE=1` plus `tracelogger` captures function entry/exit **inside a kernel trace** (the binary must be built with function instrumentation; `QPROF_FILE` must not be set). Valgrind Cachegrind is also supported. | Sampling profiler is unavailable on 8.0; only instrumented function timing remains, which perturbs a 7 microsecond handler heavily | proven |
| P6 | Timers, tolerance, CPU-time clocks, ClockPeriod | already read and recorded in `blocker_resolution/RESEARCH_SOURCES.md` A and B (CPU-time timer accuracy; HRT/`TIMER_TOLERANCE` EINVAL on CPU-time clocks; `ClockPeriod` `new` unused; HRT needs `PROCMGR_AID_HIGH_RESOLUTION_TIMER`) | The timer facts are not re-derived here | proven |
| P7 | Self-Hosted Developer Desktop Guide <https://www.qnx.com/developers/docs/qnxeverywhere/com.qnx.doc.qdd/topic/about.html> | Build "without the need for cross-compilation", XFCE desktop, available in QSTI for Raspberry Pi, QSTI for QEMU and a Custom Target Image; the guide "was written using the QSTI for QEMU". | Native workflow exists only on those images | proven |
| P8 | Cross-compile with open-source packages <https://qnx.github.io/codelabs/apk-based-cross-compile/index.html> | apk-tools managed sysroot, `qcc` wired to it, packages from `repo.oss.qnx.com` with a trusted signing key; needs QSC's command-line tool to build the QSC-wrapped APKs. | A dependency-management workflow for third-party libraries | proven |

## 4. Facts found in local files (read-only)

| Fact | Where | Confidence |
|---|---|---|
| The existing guest image boots **`procnto-smp-instr`** (the instrumented kernel): `[...] procnto-smp-instr -mr -d 0777 -u 0777` | `C:\tf-qnx\vbox\output\build\ifs.build` line 22 | proven (build recipe; the running kernel was not queried) |
| The SDK ships `tracelogger`, `qconn`, `hogs`, `top` for the target and `traceprinter.exe`, `ntox86_64-gdb.exe`, `ntox86_64-gprof.exe` for the Windows host | `C:\Users\prajw\qnx800\target\qnx\x86_64\usr\{sbin,bin}` and `host\win64\x86_64\usr\bin` | proven |
| `tracelogger`/`traceprinter`/`qconn` are **not named in the guest image's `ifs.build`/`data.build`** (`grep`); the guest therefore may not contain `tracelogger`, and it would have to be copied to `/tmp` (not done) | `C:\tf-qnx\vbox\output\build\` | probable (grep only; the guest disk was not inspected) |
| The 3-run suite already measures governor CPU cost: `governor_cpu_pct` 0.20-0.80 % of one CPU for windows 200 ms down to 20 ms (S10, INFO) | `three_run_evidence_20261209_234906/COMBINED_RESULTS.md` | proven |
| The frozen S1/S2 decomposition: the pulse-to-enforce handler 7-8 microseconds (hard); the lateness is before the pulse; a grid of about 10.38 ms while the vCPU is busy | `s1_s2_root_cause_analysis.md`, `blocker_resolution/host_validation/overshoot_decomposition_run1.txt` | proven (observation); cause **unproven** |

## 5. Limits of this research

* I read official documentation pages; I did not run any QNX tool. Statements about how much overhead tracing adds are **not available**: the pages say filtering reduces it but give no numbers (unknown).
* Nothing here shows that kernel tracing can separate the hypervisor from the guest: a trace is taken **inside** the guest and cannot see what the hypervisor did before delivering an interrupt (see `QNX_PROFILING_STRATEGY.md`).
* The QSTI image's kernel configuration and timer setup were not inspected (no image was obtained).
* The exact `qcc` option behind the IDE's "function instrumentation" build setting was not verified.

## 6. Read-only actions performed

Web reads (codelab index, six codelab/doc pages, QNX 8.0 doc pages for tracelogger, TraceEvent, kernel tracing, Application Profiler, command-line profiling, QSTI QEMU pages, Developer Desktop guide); local reads of `ifs.build`, SDK directory listings, the frozen RCA and S10 results; `wsl.exe --status`, `wsl -l -v` and, inside `kinwise-ubuntu`, `uname`, `ls /dev/kvm`, `grep` of `/proc/cpuinfo`, `free`, `command -v qemu-system-x86_64`, `cat .wslconfig` (this started the WSL VM, which was `Stopped`; nothing was changed in it).
