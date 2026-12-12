# Community timer diagnostic, run 20261210_144137 (idle versus busy, TimeFence-free)

Authorised scope: one bounded diagnostic on the disposable 1-vCPU QNX 8.0 guest. **Not** TimeFence, not the governor, not S1/S2/S9/S11, not two vCPUs. `timefenced` was never started; no process was enrolled; `/dev/timefence` never existed during the runs (checked before and after every run).

## Result in one paragraph

On this guest (VirtualBox 7.2.22, NEM/WHP, 1 vCPU) the coarse ~10.4 ms timer delivery is **load dependent**: with an idle guest, monotonic timers and `nanosleep` were late by about 0 to 2 ms (5 of 1920 samples 5 ms or more, max 30 ms, unexplained); with one extra priority-5 CPU-bound thread, the same timers were late by up to about 20 ms, depending on the interval, and the receipt times of every series repeat with a period of 10.34 to 10.48 ms in all three repetitions. This is **observed evidence**. It does **not** show whether the cause is in the hypervisor or in the guest, it does not prove a root cause, and it says nothing about native hardware.

## Environment (verified before the runs; see `preflight/`)

- Guest `timefence-qnx`: QNX 8.0.0 x86_64 (`uname`: `QNX timefence-qnx 8.0.0 2026/10/30-09:10:05EDT x86pc x86_64`), exactly one `Processor` line, `cpus=1`, ClockPeriod 1 ms, procnto-smp-instr, 25 processes, no TimeFence process.
- VirtualBox 7.2.22r175245, backend NEM/WHP (`HMR3Init: Attempting fall back to NEM: VT-x is not available`, `NEM: Created partition ... APIC emulation mode: VirtualBox`), paravirt kvm, HPET off.
- Host: Windows 11 (10.0.26300), 8 logical CPUs, hypervisor present, timer resolution 0.976 ms, host CPU 6 to 10 % before the runs. Windows security and virtualization settings unchanged.
- Known-good baseline VM `timefence-qnx-baseline-1vcpu`: powered off, flat-disk SHA-256 `8D4A2477...C3C2A` equals the recorded value, re-hashed before the runs and again after the recovery clone (`preflight/baseline_hash_and_recovery_clone.txt`). A cold clone `timefence-qnx-diag-recovery-20261210` was created from it as a recovery copy and never started. `SIFT-Workstation`, the 2-vCPU diagnostic VM and the QSC GUI shell were not touched.
- Guest wall clock is a constant about +72 s ahead of the host (`analysis/epsilon_and_clock_offsets.txt`); all timestamps in raw logs are guest time.

## Procedure

1. `src/timer_diag.c` (built by `src/build_diag.ps1`: qcc 12.2.0 gcc_ntox86_64, `-Wall -Wextra -Werror -O2 -g`, 0 warnings, ELF64; SHA-256 in `build/build_console.txt` and the deploy check) derives from the earlier probe `../tickprobe.c`: main thread SCHED_RR 20, pulses at priority 20, optional spinner thread SCHED_RR 5 with explicit scheduling (the earlier ad-hoc hang came from an inherited spinner priority), same `nanosleep(1 ms)` x300, `nanosleep(10 ms)` x100 and process-CPU-clock timer with SIGEV_PULSE at 2.5/5/10/25/50 ms x40 tests. Added: monotonic SIGEV_PULSE timers with an absolute expiry at 1/2.5/5/10/25/50 ms x40, per-sample raw lines, clock-read overhead.
2. Clock domains stay separate in the raw lines: scheduled expiry and receipt on CLOCK_MONOTONIC; CPU-clock timers report CPU-time elapsed separately from CLOCK_MONOTONIC elapsed.
3. The process CPU-clock timer test is **not applicable to the idle condition by construction** (a sleeping process accumulates no CPU time). The idle condition therefore compares only nanosleep and monotonic timers.
4. Safety: `src/diag_remote.sh` refuses to start if a `timer_diag`, any TimeFence process or `/dev/timefence` exists; the probe has `alarm()`, a monotonic deadline in the loops and in the spinner; a priority-55 watchdog (stop-file, 5 s poll) kills only the recorded PID after limit+10 s; `src/run_diag.sh` adds an independent host timeout (limit+60 s), never retries, and flags any anomaly. Cleanup was verified after every run (`*.status`, `*.procs_after.txt`, `preflight/guest_state_after_runs.txt`).
5. Canary first (`canary/`: idle then busy, 20/5/4 samples), inspected, then the full campaign: idle1, busy1, idle2, busy2, idle3, busy3 interleaved (`runs/`), 120 s limit each. All 6 runs: exit 0, 0 missed samples, watchdog not fired, no cleanup failure, no TimeFence process.
6. Offline analysis `src/analyze_timer_diag.py` (statistics, cross-check against the guest's own summary lines: **0 mismatches**, grid check) and `src/epsilon_and_offsets.py` (per-sample arming overhead median 30 to 70 us, so printing between samples does not by itself shift the phase materially).

## Results (details: `analysis/statistics.txt`, `analysis/grid_check.txt`, `analysis/results.json`)

Pooled over 3 repetitions, ms, p50 / p99 / max (idle | busy):
- nanosleep(1 ms) elapsed, n=900: 1.97 / 2.81 / 3.33 | 10.35 / 20.76 / 37.47
- nanosleep(10 ms) elapsed, n=300: 10.96 / 21.95 / 40.00 | 20.71 / 22.89 / 31.41
- monotonic pulse lateness, n=120 each, interval 1 / 2.5 / 5 / 10 / 25 / 50 ms: idle p50 0.97 / 0.49 / 0.94 / 0.96 / 0.97 / 0.93 (max 1.88 / 2.03 / 2.12 / 1.64 / 2.34 / 9.59); busy p50 9.42 / 7.90 / 5.40 / 10.64 / 6.24 / 2.13 (max 20.07 / 18.36 / 16.28 / 11.48 / 17.68 / 12.94)
- process CPU-clock timer overshoot, busy only, n=120 each, budget 2.5 / 5 / 10 / 25 / 50 ms: p50 7.78 / 5.26 / 0.35 / 5.83 / 1.42; p99 18.43 / 16.01 / 10.82 / 16.43 / 11.85
- repetition-to-repetition spread is small (table in `analysis/statistics.txt`).
- Grid check: busy, every series (all intervals, all three repetitions) best period 10.34 to 10.48 ms, R 0.65 to 0.99, corrected p below 1e-10. Idle: no significant peak for the 1, 2.5, 5 and 25 ms pulse series and for nanosleep(1 ms) (R 0.01 to 0.06, corrected p about 1); the 10 ms series (R 0.10 to 0.32, corrected p 0.05 to 1, best period at the scan edge 10.8 ms) are not significant; the 50 ms pulse series have a high R in two repetitions (0.998 and 0.995, best period at the scan edge 10.2 ms) and 0.83 in the third. That is the expected chain artifact: each sample is armed right after the previous receipt, so an exact timer gives a periodic receipt train with period interval+latency (about 51 ms = 5 x 10.2 ms), not a grid independent of the interval. A grid fingerprint needs the same period across different intervals, which only the busy condition shows.
- Comparison with the earlier `tickprobe.log` (CPU-clock timer, busy): similar for the 2.5/5/25 ms budgets (p50 7.5/5.1/5.1 earlier, 7.8/5.3/5.8 now), different for 10 and 50 ms (9.5/9.3 earlier, 0.35/1.4 now). A grid makes the result depend on the phase at which each timer is armed, so this difference is expected in kind but was not predicted in detail.

## Limits and what this does not show

- The idle versus busy contrast could come from the hypervisor (a vCPU that runs without VM exits is not interrupted for timers, candidate A1a-i, VirtualBox issue #1003) **or** from guest behaviour that differs between a halted and a running CPU. Nothing here separates them. A busy loop that also causes VM exits, or a host-side kick, would (`community/high_res_timer_and_followup_PROPOSAL.md`, not run).
- One guest, one host, one day, one probe design; the spinner differs from the earlier probe only by a self-deadline check every ~4 M iterations.
- 5 idle excursions of 9 to 30 ms are unexplained (host scheduling, guest services and the 5 s watchdog poll are all possible; not investigated).
- Native hardware and multi-vCPU behaviour: not tested. Product S1/S2 results are unchanged.

## Community actions

- TeamForge post: **PUBLISHED** in the OSTech forum on 2026-12-10 (thread https://community.qnx.com/sf/discussion/do/listPosts/projects.core_os/discussion.newcode.topc28489 ; verified visible; `community/teamforge_publication_record.md`). No attachments, no logs, no source uploaded.
- VirtualBox issue #1003: relevance assessed, comment drafted, **not posted** (not signed in to GitHub; `community/github_1003_publication_record.md`).

## Files

`src/` source, scripts; `build/` binary and build log; `preflight/` identity, VM configuration, backend evidence, baseline hash, host state, post-run guest state; `canary/`, `runs/` raw logs per run (raw, identity, status, process lists before and after, driver result); `analysis/` statistics, grid check, JSON, epsilon and clock offsets; `community/` post, assessment, drafts, records, proposals; `SHA256SUMS.txt`.
