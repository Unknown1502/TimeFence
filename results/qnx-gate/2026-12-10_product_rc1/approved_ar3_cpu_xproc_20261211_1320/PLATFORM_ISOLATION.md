# Platform isolation: AR-3 timer overshoot

**Status:** Read-only inspection completed. No guest files, VM settings, governor code, or timer parameters were changed. This is platform diagnosis only; it makes no S1/S2 pass claim.

## Findings

### VirtualBox and Windows host

`VBoxManage showvminfo timefence-qnx --machinereadable` reports a running VirtualBox 7.2.22 VM with one vCPU, 100% execution cap, HPET off, APIC and IOAPIC on, x2APIC off, nested hardware virtualization on, and KVM paravirtualization provider selected.

The current VM's `VBox.log` identifies its effective execution engine:

| Log evidence | Meaning |
|---|---|
| `HM: ... Attempting fall back to NEM: VT-x is not available` | Native VirtualBox HM/VT-x was not used. |
| `NEM: WHvCapabilityCodeHypervisorPresent is TRUE` | Windows Hypervisor Platform is present and the NEM path was selected. |
| `NEMR3Init: Snail execution mode is active!` | VirtualBox records its reduced-performance NEM execution mode. |
| `APIC emulation mode: VirtualBox`; `fSupportsTscDeadline=false` | VirtualBox emulates the APIC; the guest does not have TSC-deadline timer support in this configuration. |
| `u32UpdateHz=93 u32UpdateIntervalNS=10741500` | VirtualBox's GIP update interval is about 10.7415 ms. `fUsePeriodicPreemptionTimers=true` is also logged. |

The 10.7415 ms GIP interval is numerically close to the AR-3 tail, so it is a relevant platform lead. It is **not** a measurement of QNX timer-interrupt delivery, nor proof that NEM caused the probe overshoot.

A read-only Windows `NtQueryTimerResolution` sample returned:

| API field | 100 ns units | Milliseconds |
|---|---:|---:|
| `MinimumResolution` (coarsest supported) | 156250 | 15.625 |
| `MaximumResolution` (finest supported) | 5000 | 0.500 |
| `CurrentResolution` (at query time) | 9765 | 0.9765 |

Windows' current reported timer resolution was therefore about 1 ms at query time, not 10 ms. This API reports the host's current timer-resolution setting; it does not bound actual NEM/WHP scheduling or event-delivery latency.

### QNX guest clock and startup

The SSH read-only inspection returned QNX 8.0.0 x86_64, one CPU, and guest boot time `Dec 11 07:44:39 UTC 2026`. `pidin syspage=qtime` reported:

```text
period/scale:1/-9
nsec_inc:000f4240
```

`0x000f4240` is 1,000,000 ns (1 ms). This agrees with the AR-3 probe's `ClockPeriod_nsec=1000000` and `clock_getres(CLOCK_MONOTONIC)=1000000 ns`. The effective guest clock period is **1 ms**, not 10 ms; 1000 Hz is only its reciprocal/equivalent rate and must not be read as proof of a periodic 1000-interrupt/s tick on QNX's tickless timer architecture.

`pidin ar` showed PID 1 as `procnto-smp-instr -mr -d 0777 -u 0777`, with no visible `-C` override. The readable `/proc/boot/startup.sh` does not set a `procnto` clock period; `/proc/boot/startup-script` is a binary startup-script image, not plain text. The live syspage value is the effective-clock evidence. No boot-time configuration was changed.

## Isolation matrix

| Candidate layer | Evidence from this inspection | What it supports | What it does not establish |
|---|---|---|---|
| QNX guest `ClockPeriod` | Live qtime `nsec_inc=1,000,000 ns`; AR-3 `ClockPeriod_nsec` and monotonic `clock_getres` are also 1,000,000 ns. | Rules out a configured 10 ms / 100 Hz guest period as the explanation for the observed tail. | Does not rule out QNX timer-service or scheduling latency above the nominal resolution. |
| VirtualBox NEM / WHP | Native HM/VT-x fallback; WHP/NEM active; NEM “Snail” mode; GIP interval 10.7415 ms; APIC emulation and periodic preemption timers. | Makes the active NEM/WHP execution path a strong suspect; the GIP interval is close to the overshoot tail. | Correlation is not causal proof. GIP update interval is not the measured QNX timer-delivery interval. |
| Windows host timer setting | Current timer resolution sampled as 0.9765 ms. | Host timer resolution was not set to a coarse 10 ms value at query time. | Does not reveal host scheduling stalls, NEM event latency, or timer-resolution history during AR-3. |
| Native QNX / alternative hypervisor | No matched AR-3 run on either is present in this evidence set. | Such a control is needed to separate QNX guest behavior from the current VM backend. | No claim about native hardware, KVM, or another hypervisor is possible yet. |

### AR-3 context

The TimeFence-free CPU-xproc run measured p99/max overshoots of 8.062003 ms (2.5 ms budget), 5.576460 ms (5 ms), 10.403053 ms (10 ms), and 5.987862 ms (25 ms), with 40 samples per series and no missed pulses. The 1 ms guest period alone does not account for those values. The separate 10.7415 ms VirtualBox GIP interval is suggestive but not a proven timer-delivery cause.

**Isolation conclusion:** the 10 ms guest-tick hypothesis is unsupported by the live configuration. The evidence favors investigating NEM/WHP or the QNX–hypervisor scheduling interaction, but it does not distinguish them. A backend comparison is the stronger causal follow-up; the existing environment notes say QNX SDP/QEMU were not installed at the last recorded check, so do not assume that comparison is ready or install anything without separate approval.

## Approval packet: XP-TICK-VERIFY (read-only recheck)

This packet is for a **future post-boot recheck** of the effective guest period, if a new boot or configuration event makes reconfirmation useful. The live clock-resolution check requested for this inspection has already completed successfully; this packet does not authorize or request a duplicate run now.

| Field | Request |
|---|---|
| Category | **R** — one read-only guest SSH session |
| Target | Existing `tf-qnx` SSH alias only; do not redirect to another VM or port |
| Purpose | Re-record QNX release, boot time, CPU count, effective qtime period, and visible PID 1 arguments |
| Exact command | `& "$env:WINDIR\System32\OpenSSH\ssh.exe" -F "C:\tf-qnx\keys\ssh_config" -o ConnectTimeout=10 -o BatchMode=yes tf-qnx 'uname -a && pidin info && pidin syspage=qtime && pidin ar | head -4'` |
| Expected evidence | QNX 8.0.0; one online CPU; `nsec_inc=000f4240` (1 ms); PID 1 arguments recorded exactly |
| Stop conditions | SSH nonzero exit, missing `qtime` section, unsupported/ambiguous output, or unexpected OS/target identity. Stop without retrying. |
| Effects / cleanup | No guest file creation, transfer, process launch beyond SSH shell/inspection commands, service start, or settings change. No cleanup. A host-side transcript may be saved only in a new evidence directory after approval. |
| Explicit exclusions | No timer probe, `timefenced`, governor change, `procnto -C` change, reboot, VM/hypervisor setting change, download, or package install. |
| Approval phrase | **“Approve XP-TICK-VERIFY read-only recheck”** — applies to one run only. It does not approve any AR-3 rerun or backend comparison. |

## Evidence references

- [AR-3 analysis](./AR3_ANALYSIS.md)
- [AR-3 platform snapshot](./AR3_PLATFORM_SNAPSHOT.txt)
- [VirtualBox NEM evidence](./AR3_VBOX_NEM_EVIDENCE.txt)
- [AR-3 raw samples and driver output](./p1_cpu_xproc_spin_20261211_1320/)
- VirtualBox configuration was read using `VBoxManage showvminfo timefence-qnx --machinereadable`; current log: `C:\tf-qnx\vbox\local\vbox_files\timefence-qnx\Logs\VBox.log`.
- QNX reads: `uname -a`, `pidin info`, `pidin syspage=qtime`, `pidin -p 1`, `/proc/boot/startup.sh`, and `pidin ar`.
