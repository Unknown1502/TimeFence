# APPROVAL_REQUESTS.md (codelab investigation)

**Nothing here has been executed and nothing is approved.** Each request needs its own explicit approval. Broad access, the blocker-resolution approvals (AR-1 .. AR-12, also not given), or silence do **not** count. A failed diagnostic is a result, not permission to retry.

**Readiness of these packets, stated honestly:** CI-1, CI-2 and CI-4 are **design-level packets**. Their exact commands cannot be listed yet because the wrapper steps (the one-call query probe, the `tracelogger` start/stop around the probe, the offline `traceprinter` analysis) are **not written or host-tested**; the `traceprinter` text format has never been seen. Unlike the blocker-resolution packets, there is no `--dry-run` output to quote. **They are not ready to approve for execution.** What I would ask you to approve now is only the *preparation* step (CI-0), which touches no guest.

Standing rules for every item: do not reboot or force-reset `timefence-qnx`; do not touch `SIFT-Workstation`, frozen evidence, or the QSC installation/profile; no Hyper-V/VBS/WSL/VirtualBox/BCD configuration change; no QNX timer-configuration change; no threshold change; no commit, push or upload; no credential, cookie, OTP or token is requested or stored.

## CI-0  Prepare the trace wrapper and tests (no guest access)

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | Make CI-1 and CI-2 approvable: write and host-test the wrapper (`tracelogger` around `timer_probe2`, bounded, with cleanup checks) and the one-call instrumentation-query probe; produce `--dry-run` output. No hypothesis. |
| 2 | Commands / files | New files under `results/qnx-gate/2026-12-10_product_rc1/codelab_investigation/prepared/`; host tests in WSL (`kinwise-ubuntu`) with ASan/UBSan and mutation checks as before; qcc compile-only build into a new scratch directory. |
| 3 | Runtime / resources | Host only: minutes of CPU. |
| 4 | Watchdog / recovery | n/a (no target). |
| 5 | Snapshot / backup | n/a; new files only. |
| 6 | Evidence output | `.../codelab_investigation/prepared/` and `.../host_validation/`; existing files never overwritten. |
| 7 | Stop conditions | any test failure is recorded, not hidden. |
| 8 | Risks / rollback | none beyond new files; delete the new directory. |

## CI-1  Read-only guest introspection on `timefence-qnx`

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | Establish two facts: is the running kernel instrumented (`TraceEvent(_NTO_TRACE_QUERYSUPPORT)`, documented to need no ability), and is `tracelogger` present on the guest. Prerequisite for CI-2. |
| 2 | Commands / files | after CI-0: the blocker-resolution deploy of one tiny probe (needs AR-1's mechanism) and one run; exact lines to be printed by `--dry-run` once written. |
| 3 | Runtime / resources | seconds; no load. |
| 4 | Watchdog / recovery | the standard wrapper (alarm, priority-55 watchdog, host timeout). |
| 5 | Snapshot / backup | none needed (no persistent change). |
| 6 | Evidence output | `results/qnx-gate/<ts>_trace_introspection/<label>/` (new). |
| 7 | Stop conditions | any non-zero exit, ssh/scp error, leftover process. |
| 8 | Risks / rollback | low; files only in `/tmp/tf-blocker`. |

## CI-2  Kernel-traced timer probe on `timefence-qnx` (1 vCPU)

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | Where does the lateness arise relative to the guest kernel (before the interrupt is taken, or in guest dispatch)? Supports or weakens H1/H4 versus guest-side causes. **Cannot prove a root cause** (a guest-side trace cannot see the hypervisor). |
| 2 | Commands / files | needs CI-0, CI-1 and AR-1; runs the TimeFence-free `timer_probe2` idle/busy untraced and traced in one session; `tracelogger` copied from the SDK into `/tmp`; `traceprinter.exe` offline. Exact lines: to be produced by CI-0. |
| 3 | Runtime / resources | each run bounded (about 2-3 minutes); one more process on a 1-vCPU guest; kernel trace buffers about 16 KB each (default 8 per CPU), output to shared memory with a size cap; busy phase keeps the single vCPU loaded at low priority. |
| 4 | Watchdog / recovery | tool alarm + monotonic deadline + priority-55 PID-only watchdog + host timeout; the logger is stopped by the wrapper; `pidin` cleanup check. A frozen guest cannot run its own watchdog; the host timeout then ends the session and **recovery is the user's decision** (the assistant does not reset the VM). |
| 5 | Snapshot / backup | none persistent; the baseline snapshot is untouched. |
| 6 | Evidence output | `results/qnx-gate/<ts>_kernel_trace_probe/<label>/` (new), with `.kev` files copied out, `SHA256SUMS`. |
| 7 | Stop conditions | non-zero exit, watchdog fired, cleanup failure, TimeFence process seen, trace data loss or sequence gaps, missing end marker, ssh/scp failure. First anomaly stops the batch; no retry. |
| 8 | Risks / rollback | moderate for perturbation (tracing changes timing; controls mandatory), low for safety. The kernel's timer configuration is not changed. Rollback: tracing off at exit, no persistent state. |

## CI-3  QSTI on QEMU/KVM (WSL) as a timer control: not recommended to start now

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | A second hypervisor data point (weak, nested under the Windows hypervisor). |
| 2 | Commands / files | the user downloads the QSTI image in QSC under their own account; WSL VM running; QEMU per the documentation with `-smp 1`, no graphics. Not written. |
| 3 | Runtime / resources | image download size not checked; RAM given to QEMU competes with other VMs; run exclusively. |
| 4-8 | | not prepared. Needs a full packet if you decide to pursue it (a possible QEMU upgrade is a package install and needs a separate yes). |

## CI-4  Host-side read-only snapshot during an approved probe run

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | H4: does lateness correlate with host state? |
| 2 | Commands / files | a read-only host script (not written): power plan, CPU load, VM process priority/threads, VM log lines. |
| 3-8 | | no guest access, no setting changed, only run beside an approved CI/AR probe; evidence in a new directory; stop if any query would need elevation (it is skipped, not escalated). |

## CI-5  Build-reproducibility trial (scratch, host only)

Compile one prepared tool from two different working directories with and without `-fdebug-prefix-map` in a scratch copy; compare hashes; no guest, no repository file touched. **No approval is required for this host compile**; I list it so that you can say no. Changing any repository build file would be a separate request.

## CI-6  Optional documentation edit (your decision)

Add the measurement-boundary sentence from `TIMEFENCE_ENGINEERING_RECOMMENDATIONS.md` R3 to `docs/LIMITS.md`. No repository document was edited for this investigation.

## How to answer

For example: "approve CI-0" (only the preparation; nothing else becomes approved). CI-1 and CI-2 should be approved only after CI-0 has produced dry-run output for you to read.
