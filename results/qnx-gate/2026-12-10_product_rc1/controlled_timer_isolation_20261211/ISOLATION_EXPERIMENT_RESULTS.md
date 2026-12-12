# Controlled platform and S1/S2 timer isolation

## Executive result

The authorized, TimeFence-free diagnostic completed **320/320 samples** on the existing QNX VM. The results directly demonstrate a timer-rearm hazard relevant to S1: in **107 of 240 rearm trials**, the target process CPU clock was already beyond the original timer deadline, but `timer_getexpstatus()` still reported “not expired” immediately before the control-path rearm. Rearming at that point replaces the one-shot timer and moves its deadline forward. In the **3/3** trials where the status already reported expiry, the old expiration still produced a pulse after rearm while the newly armed timer was unexpired; the probe cannot establish whether that pulse was already enqueued at the instant of rearm.

The experiment also reproduces substantial S2-scale CPU-time overshoot without `timefenced`. In the two no-rearm controls, nearest-rank p99/max was **19.589 ms** in idle-load mode and **21.939 ms** with an additional spinner, against the unchanged 2 ms S2 limit. The current VirtualBox backend is NEM/WHP, but no native-HM or alternate-backend comparison was run. Therefore NEM/WHP is implicated, **not causally proven**.

**Acceptance remains unchanged and failing.** This probe is diagnostic, not an S1/S2 acceptance run; it does not measure S1 permille. No production source, frozen binary, frozen log, VM setting, or acceptance threshold was changed.

## Host and guest platform evidence

Read-only host inspection:

| Item | Observed |
|---|---|
| VM | `timefence-qnx`, running; VirtualBox 7.2.22; 1 vCPU; 1024 MB |
| Network | NAT forwarding `127.0.0.1:2222` to guest port 22 |
| VM timer/APIC | HPET off; APIC on; IOAPIC on; x2APIC off; VirtualBox APIC emulation; `fSupportsTscDeadline=false` |
| VirtualBox backend | `HM: ... Attempting fall back to NEM: VT-x is not available`; `WHvCapabilityCodeHypervisorPresent is TRUE`; `NEMR3Init: Snail execution mode is active!` |
| GIP | `u32UpdateHz=93`, `u32UpdateIntervalNS=10741500` (10.7415 ms); periodic preemption timers enabled |
| Host capability/status | `VBoxManage list hostinfo`: hardware virtualization supported; unrestricted guest unsupported. `systeminfo`: a hypervisor is detected. |
| Windows query limits | The optional-feature query required elevation; the attempted `bcdedit /enum {current}` query returned an invalid-entry error. No Windows boot/feature setting was changed. |

The effective engine is **NEM/WHP, not native VirtualBox HM/VT-x**. Native hardware virtualization is supported by the CPU/VirtualBox host report but is currently unavailable to VirtualBox while the Windows hypervisor is active. There is no `VBoxManage` setting that forces HM while VT-x is unavailable. No backend switch was attempted. A matched HM/alternate-backend run requires a separately approved host configuration change and reboot, then verification from a fresh `VBox.log`; it is not justified to claim that such a run would pass.

The read-only/verification commands are:

```powershell
& 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe' list hostinfo
& 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe' showvminfo 'timefence-qnx' --machinereadable
```

After a separately approved host-level change restores direct VT-x availability and the VM is powered off, the usual launch is `VBoxManage startvm 'timefence-qnx' --type headless`; that command starts the VM but does not itself switch NEM to HM. Verify the resulting backend from the new `VBox.log`. No host boot option, VM change, or restart was performed for this experiment.

The guest was QNX 8.0.0 x86_64, one CPU. Read-only `pidin syspage=qtime` after the experiment reported `nsec_inc=000f4240`, or **1,000,000 ns (1 ms)**. Pre- and post-run `pidin ar` confirmed `timefenced` was absent; the diagnostic never launches it.

Evidence source: `VBoxManage showvminfo timefence-qnx --machinereadable`, `VBoxManage list hostinfo`, `C:\tf-qnx\vbox\local\vbox_files\timefence-qnx\Logs\VBox.log`, `systeminfo`, and guest `uname -a`, `pidin syspage=qtime`, and `pidin ar`.

## Probe and controlled execution

The separate QNX candidate [source](./timer_rearm_probe.c) was compiled with:

```text
qcc -Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g
```

Compilation completed with **zero warnings/errors**. The resulting probe SHA256 is `68F9B1245A1713509A95D6E062C5FB6AF1F7795E25E57F2466FA8FD13F78C1E4`. The guest copy was checked with `openssl dgst -sha256` before execution and matched exactly.

The matrix used one 10 ms process CPU-time one-shot timer (`clock_getcpuclockid(target_pid)` and `SIGEV_PULSE`) plus one `CLOCK_MONOTONIC` control timer. “Idle” means one spinning target and no competing spinner; “busy” adds a second spinning process on the one-vCPU guest. Each of six control points (5, 10, and 15 ms in each load condition) ran 40 trials with a rearm at the control pulse. Two 40-trial no-rearm controls at 10 ms supplied the timer-delivery baseline: **320 trials total**, 40 per cell. All 320 received a CPU pulse; there were no timeouts or reported timer API failures.

Each event records monotonic and target CPU-clock time. The rearm status is sampled immediately before the `timer_settime()` call; event output is written after that call to avoid logging in the critical interval. The `rearm yes` deadline overshoot is also reported relative to the estimated new CPU-clock deadline, using the CPU-clock sample just before the rearm. It is an estimate, not a kernel expiry timestamp.

### S2 timer-receipt baseline — no rearm

Values are CPU-clock overshoot from the first requested deadline. Percentiles use nearest rank; with 40 samples per cell, p99 equals max.

| Load | n | p50 | p95 | p99 | max |
|---|---:|---:|---:|---:|---:|
| Idle | 40 | 8.043 ms | 17.283 ms | 19.589 ms | 19.589 ms |
| Busy | 40 | 7.387 ms | 8.407 ms | 21.939 ms | 21.939 ms |
| Combined | 80 | 7.757 ms | 8.997 ms | 21.939 ms | 21.939 ms |

These are not comparable acceptance reruns and are not represented as a native-QNX result. They establish that the current NEM/WHP guest’s standalone timer path remains far above 2 ms without TimeFence.

### Rearm trials

The first overshoot column is from the initial 10 ms deadline; the second is from the estimated post-control rearm deadline. The control timer’s requested offset is nominal: the observed control event can arrive late.

| Load | Control offset | n | Initial deadline overshoot p50 / p95 / p99 / max | New-arm overshoot p50 / p95 / p99 / max |
|---|---:|---:|---:|---:|
| Idle | 5 ms | 40 | 18.396 / 19.339 / 27.764 / 27.764 ms | 9.554 / 9.953 / 19.016 / 19.016 ms |
| Idle | 10 ms | 40 | 17.792 / 28.891 / 37.275 / 37.275 ms | 8.625 / 10.014 / 19.293 / 19.293 ms |
| Idle | 15 ms | 40 | 28.316 / 28.978 / 48.058 / 48.058 ms | 9.650 / 10.189 / 29.350 / 29.350 ms |
| Busy | 5 ms | 40 | 18.110 / 27.743 / 27.919 / 27.919 ms | 9.422 / 18.633 / 19.527 / 19.527 ms |
| Busy | 10 ms | 40 | 17.955 / 28.113 / 37.913 / 37.913 ms | 8.549 / 9.833 / 18.962 / 18.962 ms |
| Busy | 15 ms | 40 | 27.862 / 29.280 / 37.644 / 37.644 ms | 9.317 / 9.981 / 20.095 / 20.095 ms |

The high initial-deadline overshoot in rearm cells is expected to include the intentionally reset 10 ms timer. It must not be read as a direct estimate of the original timer’s expiry-to-dispatch delay.

## S1 rearm semantics

QNX 8 documents `timer_getexpstatus(timerid)` as returning **0 when the timer has expired**, and **-1 with `errno=EINVAL` when it has not expired**. It does not return 1 for expiry and is not a query for whether a pulse is already queued. `timer_settime()` with nonzero `it_value` arms or rearms the timer; for a relative timer, the new deadline is relative to the source clock at the call.

Among the 240 trials that rearmed:

| Before rearm | Count | Observation |
|---|---:|---|
| `timer_getexpstatus() == -1`, `errno == EINVAL` | 237 | Timer was not yet reported expired. In 107 of these, the target CPU clock was already beyond the original requested deadline when status was sampled; CPU-clock excess p50/p95/p99/max was 8.538 / 9.192 / 18.164 / 18.238 ms. Rearming replaced the still-unexpired one-shot with a new 10 ms relative deadline. |
| `timer_getexpstatus() == 0` | 3 | Rearming succeeded. In all 3, a CPU pulse was then received 20.1–28.2 microseconds after the status sample while the rearmed timer was still unexpired (`timer_getexpstatus() == -1`, `EINVAL`) and 10 ms of new CPU budget remained. The old expiration still produced a pulse after rearm in these cases; the probe cannot tell whether it was already enqueued when rearm occurred. |

**Interpretation:** the experiment does not show suppression of the old expiration's pulse in the three expired-status cases, but cannot establish whether the pulse was queued at the instant of rearm. It directly demonstrates a different, more plausible starvation path: when the window/control event rearms an unexpired timer, it moves the one-shot deadline later; this occurred even after the target CPU clock had crossed the prior requested deadline in 107 trials. The production source does this on window roll: `roll_part()` calls `evaluate()`, and `evaluate()` calls `arm_cpu()` for every unenforced member. `p_arm_cpu()` uses relative `timer_settime()` on the existing timer. See [`roll_part()` / `evaluate()`](../../../../src/core/governor.c) and [`p_arm_cpu()`](../../../../src/qnx/platform_qnx.c).

This is strong mechanistic evidence for a cause of missing S1 budget pulses, but it is **not yet proof** that this mechanism alone explains the frozen 66–70% of missing-pulse windows. The probe did not run the governor or reproduce its full window/accounting state machine.

### Pulse count and generation limitations

The QNX 8 public `struct _pulse` has fields `type`, `subtype`, `code`, `value`, and `scoid`; it has **no `_pulse.count` member**. The timer’s `sigevent` payload is fixed when `timer_create()` is called, so a single persistent timer’s received pulse cannot carry a changing per-rearm generation value. This probe records the static timer tag, the receiver’s current generation, and each received pulse record; the originating generation cannot be read from the pulse itself.

QNX documents compression of identical pulses in the kernel queue for `MsgSendPulse*()`, but its public received pulse structure does not expose that internal count. This experiment cannot quantify a hidden compression count or attribute a pulse to an arm solely from a count field. It observed one CPU pulse record per trial and did not attempt to hold the receiver back across multiple expirations to characterize queue compression.

## S2 latency budget

The CPU-clock budget crossing is the known CPU-clock threshold (`cpu_at_arm + 10 ms`). The probe does not timestamp the kernel expiry decision. At each control pulse it samples CPU and monotonic clocks, then queries expiry status; it timestamps CPU-pulse receipt and samples the target CPU clock again.

Across the 240 rearm trials, 107 cases had already crossed the initial CPU deadline by the pre-rearm status sample while `timer_getexpstatus()` still returned “not expired.” This records an observed minimum CPU-clock excess before expiry status became visible; the exact crossing-to-expiry wall latency is not measurable from user space here. In the 80 no-rearm controls, pulse-receipt CPU overshoot p50 was 7.387–8.043 ms and p99/max was 19.589–21.939 ms. The nominal monotonic control timer itself had p50 lateness 4.326 ms and p99 lateness 27.157 ms across all 320 cells.

The instrumented stages are:

| Stage | What this experiment measured |
|---|---|
| CPU budget threshold | Exact threshold in target CPU-clock coordinates |
| Expiry status at control | `timer_getexpstatus()` plus target CPU and monotonic timestamps; observed not-expired status after threshold in 107 trials |
| Pulse receipt | Monotonic time, target CPU-clock time, static pulse tag, and receipt status |
| Kernel expiry instant, notification enqueue, virtual interrupt, receiver-ready time | **Not separately timestamped** |

The 1 ms guest clock period does not explain the measured multi-millisecond tails by itself. The VirtualBox NEM/WHP path and its 10.7415 ms GIP update interval are credible suspects, but this experiment does not separate QNX timer service, host/hypervisor delivery, or guest scheduling.

## Actionable candidate and backend gate

### Narrow rearm candidate — not applied

The next source candidate should prevent generic `evaluate()` calls at a window roll from moving an outstanding CPU-timer deadline later:

1. Track each member’s active absolute deadline in its process CPU-clock domain and whether the corresponding pulse has been consumed.
2. Express a desired deadline as an absolute process CPU-clock time. For an existing, unexpired timer, retain the earlier of its current expiry and the newly computed deadline; never postpone an outstanding deadline due only to a window roll or repeated evaluation.
3. If expiry status is already 0 before pulse dispatch, do not rearm over it. Let its pulse drive evaluation; after handling that pulse, mark the arm consumed and schedule the current window’s next deadline.
4. Ensure that pulse handling only triggers measurement/evaluation; enforcement still depends on the current window’s actual accounting. Do not enforce early to make S2 appear to pass.
5. Add a regression for repeated roll/rearm while status is `EINVAL` after CPU-clock threshold, and a pending-expiry/rearm case. Validate no later deadline, no early enforcement, correct member exit/rejoin behavior, and both adaptive/hard modes.

This is a candidate direction supported by the probe, not an applied patch or a demonstrated S1 pass. It requires a separate candidate implementation, focused host regression/mutation tests, strict build, and a separately approved unchanged-threshold target acceptance run.

### Platform comparison — not run

Current configuration is NEM/WHP and fails the standalone <=2 ms timer diagnostic. CPU virtualization support is present, but VirtualBox cannot use HM while the Windows hypervisor is active. There is no VM-only `VBoxManage` switch that changes NEM to HM. No host boot option, Windows feature, VM setting, or alternate backend was changed.

The minimum causal platform comparison is the same probe and workload on a separately approved native-HM run (or qualified alternate backend), with the same QNX image, CPU count, timer period, sample matrix, and analysis. A backend requirement for S2 can be asserted only if that matched backend measures p99 <=2 ms; native acceptance additionally requires full unchanged S1/S2 runs. No such result exists yet, so **no native-QNX or HM pass is claimed**.

## Artifacts, cleanup, and validation

Final raw data: [timer_rearm_probe_raw_v3.log](./timer_rearm_probe_raw_v3.log), SHA256 `E988D4A8683FA8458A4A713F1AEF79AC50C80110F89E01A6402C5D59B4F33E49`.

| Artifact | SHA256 | Use |
|---|---|---|
| [Probe source](./timer_rearm_probe.c) | `378FCE05CD27D17A617DD939DC6D782522E7A1DF69ED8EAFC1A2F69D9869CCB3` | Final strict-build source |
| `timer_rearm_probe` | `68F9B1245A1713509A95D6E062C5FB6AF1F7795E25E57F2466FA8FD13F78C1E4` | Final deployed binary; guest SHA256 matched before run |
| [Final raw v3 log](./timer_rearm_probe_raw_v3.log) | `E988D4A8683FA8458A4A713F1AEF79AC50C80110F89E01A6402C5D59B4F33E49` | Primary dataset; guest and host SHA256 matched |
| [Pilot raw log](./timer_rearm_probe_pilot_pre_fix.log) | `156EC5B87E4A9DB4203BE73BED5205A2BC8EA3ACFA24DDB4747D50B9014D3ACA` | Exploratory; excluded from reported metrics |
| [Pilot v2 raw log](./timer_rearm_probe_raw_v2.log) | `44F565C5C8AAF5B5D387CDE69095AD66099C4A40D46F1EE9C00CB4DA16379980` | Exploratory; excluded from reported metrics |

The first two runs are retained only for traceability; v1 wrote output before the rearm path, and v2 still logged the control event before rearming. The final v3 moved all event output until after the critical status/rearm sequence and is the sole source for the tables above. The duplicate-named `timer_rearm_probe_raw.log` is the same v1 pilot (`156EC5...`).

All three guest raw logs were pulled to the host and checksum-verified. The exact experiment-owned `/tmp/timer_rearm_probe_20261211` directory and its binary/log files were removed after transfer. Post-cleanup `pidin ar` confirmed the probe had exited and `timefenced` remained absent.

## Final status

- **S1:** Frozen acceptance still fails. A timer-rearm/window-roll postponement mechanism is now directly supported by the isolated experiment and source path, but its contribution to the frozen missing-pulse rate is not fully proven. Expired/pending notifications were not suppressed in the three observed expiry-before-rearm cases.
- **S2:** Frozen acceptance still fails. The current NEM/WHP guest reproduces CPU-timer receipt tails far above 2 ms without TimeFence. NEM/WHP is implicated, but the causal platform layer is not isolated.
- **Fix:** No production patch applied. The no-postponement, absolute CPU-deadline candidate above is ready for a separate, test-backed implementation review; it is not an acceptance claim.
- **Backend:** Native HM/alternate backend comparison remains unrun and requires a separately approved host change.
