# EXECUTION_SUMMARY.md (codelab investigation)

2026-12-10. Status string, unchanged: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Deadline 2026-12-15 14:00 ET.

**No release blocker was resolved by this investigation.** S1 and S2 still fail (frozen: 881-904 permille; p99 9.56-10.26 ms), the root cause is unproven, native hardware is unavailable, and all target experiments (blocker-resolution AR-1 .. AR-12 and the CI-* requests here) are prepared or designed but **not executed and not approved**.

## 1. What was and was not done

| Action | Done? |
|---|---|
| Read the official codelab catalogue and the QSTI/QEMU, Developer Desktop, cross-compile and Claude Code codelabs; QNX 8.0 pages on tracelogger, TraceEvent, kernel tracing, Application Profiler and command-line profiling | Yes |
| Inspect the repository (README, DESIGN, RESULTS, LIMITS, GATE_RESULT, TEST_PLAN, STARTUP_REPORT, the S1/S2 root-cause analysis, the frozen S10 data, the earlier blocker-resolution deliverables) | Yes (read-only; paths discovered, not assumed) |
| Inspect the guest image build recipe and SDK tool directories | Yes (read-only) |
| Read-only WSL check at the user's request (status, `/dev/kvm`, CPU flags, QEMU version, `.wslconfig`) | Yes; it started the stopped WSL VM; nothing in it was changed |
| `timefenced` started; any target test; any CPU stress; any guest access | **No** |
| Production source, thresholds, QNX timer configuration, frozen evidence changed | **No** |
| SDP, packages or licences installed; Windows/Hyper-V/WSL/VirtualBox/BCD configuration changed | **No** |
| Repository docs edited for this investigation | **No** (only the earlier, separately requested pointers in `docs/RESULTS.md` and `docs/DEVELOPMENT_LOG.md` exist) |
| Commit or push | **No** |

New files: only the seven documents in `results/qnx-gate/2026-12-10_product_rc1/codelab_investigation/`.

## 2. Findings

1. **There is no official codelab about profiling, tracing or timing.** Of 20 codelabs, only the QSTI-on-QEMU pair, the Developer Desktop and the cross-compile one touch TimeFence's concerns, and only marginally. The useful material is in the QNX 8 documentation they link to.
2. **Kernel event tracing is the one new diagnostic with real value**: `tracelogger` + `traceprinter` (both in the installed SDK; QNX says it ships only instrumented kernels, and the guest image's build recipe boots `procnto-smp-instr`). It can show, in guest time, when the timer interrupt is taken, when the pulse is delivered and when the receiver runs. It splits "late before the guest saw an interrupt" from "late in guest dispatch". It **cannot** see the hypervisor or host, so it **cannot prove a root cause**.
3. **Overheads are unquantified.** The documentation gives no tracing overhead figure and says buffers can be lost. Every traced result needs same-session untraced controls and must stay separate from the frozen results.
4. **The Application Profiler's position sampling does not work on SDP 8.0** (documented). Function timing needs an instrumented non-frozen build and would perturb a handler of about 7 microseconds; the lateness is before that handler. DEFER.
5. **QSTI on QEMU is weak evidence here.** QNX documents only KVM; this machine can offer KVM only nested inside WSL2 (verified: `/dev/kvm`, `vmx`, QEMU 8.2.2), under the same Windows hypervisor that VirtualBox NEM uses, with a different guest image. It is not native validation and not comparable with the frozen evidence.
6. **Governor overhead is already measured** (S10: 0.20-0.80 % of one CPU), from the daemon's own CPU clock; a trace could cross-check it.
7. **Nothing found improves test coverage**, and nothing supports changing a timer setting or arming strategy.
8. **A gap that I could not close**: I have not seen a real `.kev`/`traceprinter` output from this SDK, so no analysis script was written (writing a parser for an unseen format would be guesswork).

## 3. Classification of the 12 recommendations

| Class | Items |
|---|---|
| IMPLEMENT NOW | R3 (measurement-boundary note, documentation in this directory only; repo docs untouched, wording proposed) |
| PREPARE | R1 kernel-traced timer probe; R2 read-only instrumentation query; R4 user trace markers; R5 trace-based S2 accounting; R6 QSTI/QEMU control (lowest priority); R8 `-fdebug-prefix-map` scratch trial; R11 host-side snapshot |
| DEFER | R7 Developer Desktop; R9 function-runtime profiling |
| REJECT | R9 position sampling; R10 AI agents on the target; R12 unrelated codelabs |

Details, URLs, benefits, limitations and approval needs: `TIMEFENCE_ENGINEERING_RECOMMENDATIONS.md`.

## 4. Honest limits of this deliverable

* The "IMPLEMENT NOW" set is small on purpose: the investigation produced experiment designs, not product changes. No safe host-side tool could be built and tested without sample trace output.
* `APPROVAL_REQUESTS.md` packets CI-1, CI-2, CI-4 are design-level (no wrapper, no dry-run output yet). They are **not ready to approve for execution**; only the preparation step CI-0 is ready to approve.
* Confidence in "the kernel trace will discriminate guest dispatch from pre-interrupt delay" is **probable** from the documentation, **not demonstrated** on this guest.

## 5. Evidence and where things are

| Item | Path |
|---|---|
| Research with sources and confidence | `codelab_investigation/CODELAB_RESEARCH.md` |
| Profiling strategy | `codelab_investigation/QNX_PROFILING_STRATEGY.md` |
| Timer experiment plan | `codelab_investigation/S1_S2_TIMER_DIAGNOSTIC_PLAN.md` |
| QEMU/VirtualBox/native comparison | `codelab_investigation/QEMU_VIRTUALBOX_NATIVE_COMPARISON.md` |
| Recommendations | `codelab_investigation/TIMEFENCE_ENGINEERING_RECOMMENDATIONS.md` |
| Approval packets | `codelab_investigation/APPROVAL_REQUESTS.md` |
| Earlier mission (probes, blocker register) | `blocker_resolution/MASTER_BLOCKER_REGISTER.md`, `blocker_resolution/APPROVAL_REQUESTS.md` |

## 6. Single highest-value next step

Approve **CI-0** (write and host-test the trace wrapper and the one-call query probe, no guest access). That turns the kernel-trace experiment into something you can read as a dry run before deciding on the guest-side steps. In parallel, the earlier highest-value experiment is still **blocker-resolution AR-1 + AR-3** (plain-timer probes on the 1-vCPU guest), which the trace experiment builds on.
