# AR3_APPROVAL_PACKETS: timer probe rows, each separately approvable

Written for: the TimeFence owner / engineering lead.

**Status: NOT APPROVED. Nothing here was executed.** "AR-3" is not one approval: **each row below is its own packet** with its own approval, its own evidence directory and its own stop. Approving idle does not approve spin; approving any row does not approve another, AR-1-min, XP-1, CI-1 or CI-2. The rows are the unchanged rows of `blocker_resolution/APPROVAL_REQUESTS.md` AR-3, split and expanded; the probe (`timer_probe2`, sha256 `64c8eec2…8b74`) and the wrappers are unchanged.

Prerequisites for **every** row: AR-1-min executed and ended with `DEPLOY OK`; the guest idle of other probes (the wrapper refuses to start if a `timer_probe2`/`c4_matrix` process, any TimeFence process or `/dev/timefence` exists); `timefenced` is never started by any row. XP-1 first is recommended (it shows whether `sshd` outranks the spinner).

Shorthand (commands run in Git Bash in the `timefence` directory): `BR=results/qnx-gate/2026-12-10_product_rc1/blocker_resolution`. Every command below is prefixed with `PATH="/c/WINDOWS/System32/OpenSSH:$PATH"` so that the Windows `ssh`/`scp` (the binaries that are proven against this guest) are used instead of the MSYS ones; see `AR1_MIN_APPROVAL_PACKET.md` finding A1.

## Common facts (all rows)

| Item | Fact | Source |
|---|---|---|
| Probe design | one process; per series `N_PER_SERIES = 40` timer samples; a receiver thread (priority 20) gets the pulse; a waker thread (priority 6); in spin rows a spinner **child process at SCHED_RR 5**; the monotonic rows use absolute one-shot timers; raw output `S` (per sample) and `D` (per-series summary) lines in the identical field layout of the earlier timer diagnostics | `timer_probe2.c` header and constants (`N_PER_SERIES 40`, `PULSE_PRIO 20`, `SPIN_PRIO 5`, `WAKER_PRIO 6`) |
| Identity | the ssh login, **root** by configuration; the program only sets scheduling of its own children; creates no user, changes no account | `ssh_config` `User root`; `probe_remote.sh` |
| Watchdogs, in depth | (1) the tool's `alarm(120)` and a 112 s monotonic deadline in every loop, plus `TimerTimeout` on every receive; (2) a priority-55 guest watchdog that kills **only the recorded PID** at 130 s (it polls a stop file every 5 s, so it leaves no orphan sleeper); (3) host `timeout 180` on the ssh; (4) `pidin ar` leftover check after the run | `probe_remote.sh`, `run_one.sh` |
| Typical duration | the packet states about 10–20 s of the 120 s limit per row (**not measured**; no run exists) | AR-3 packet |
| Stop conditions (all rows) | tool exit non-zero; `WATCHDOG_FIRED`; `CLEANUP_FAIL_probe_process_alive`; a TimeFence process seen; missing `# EXIT_STATUS=0` end marker; `missed_samples > 0`; no summary lines; any ssh/scp error; host-key mismatch. **First anomaly stops; nothing is retried; evidence is kept.** | `run_one.sh` |
| Cleanup | built in (process leftovers are checked and reported). Optional removal of one row's guest files: `ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'rm -r /tmp/tf-blocker/out/<label>'`. The guest is not rebooted or reset by any row. | |
| Evidence | `results/qnx-gate/<TS>_timer_probe2/<label>/` containing `<label>.identity.txt`, `.procs_before.txt`, `.procs_after.txt`, `.pids.txt`, `.raw.txt`, `.stderr.txt`, `.status`, `host_driver.txt`, `SHA256SUMS` | `run_one.sh` |
| Known first-run unknowns | loadability of `libc.so.6` and `libgcc_s.so.1` for the ELF; presence of `on`, `pidin`, `sleep`; the `pidin ar` layout the wrapper parses. A loader error ends a row harmlessly with a non-zero status. | AR-3 packet risk 9 |
| Approval gate | `run_one.sh` has **no** built-in approval gate (CI-0 finding R4). The separation is procedural: I will run a row only after the explicit approval phrase for that row. | |

## Row R1: `p2a_mono_idle` (initial; the least intrusive row)

| Item | Content |
|---|---|
| Purpose | control: lateness of a plain monotonic timer when the vCPU is idle |
| Hypothesis | H-idle: with nothing else runnable, a one-shot `CLOCK_MONOTONIC` timer is delivered within about 1–2 ms (the community diagnostic found idle lateness mostly 0–2 ms). If idle is also about 10 ms, the delay does not depend on load and the "busy vCPU" hypothesis is weakened. |
| Matched pair | R2 differs from R1 **only** in `--load` |
| Exact command | `cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"; TS=$(date -u +%Y%m%d_%H%M%S); PATH="/c/WINDOWS/System32/OpenSSH:$PATH" TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 p2a_mono_idle 120 results/qnx-gate/${TS}_timer_probe2 --probe mono --load idle` |
| Dry-run (host only, run today) | `… run_one.sh --dry-run timer_probe2 p2a_mono_idle 120 results/qnx-gate/TS_timer_probe2 --probe mono --load idle` (output in `evidence/ar3_run_one_dry_run_output.txt`) |
| Expected duration | about 10–20 s (limit 120 s; host timeout 180 s) |
| CPU impact | negligible: no spinner; the vCPU stays idle except the probe's brief wake-ups |
| Permissions | root via the existing key login; no change to any account |
| Expected outcome | lateness p50 about 1 ms, p99 about 2 ms (prediction only) |
| Approval phrase | "approve AR-3 R1" |

## Row R2: `p2a_mono_spin` (initial; separate approval)

| Item | Content |
|---|---|
| Purpose | the busy-vCPU condition with the **same plain monotonic timer** as R1 |
| Hypothesis | H-busy-generic: when a SCHED_RR 5 spinner keeps the single vCPU busy, even a plain monotonic timer is delivered late on a coarse grid (about 10.4 ms), as the community diagnostic found for nanosleep. Alternative H-cpu-specific: it stays near the R1 value and the S1/S2 delay is specific to CPU-time timers (R3 then decides). |
| Matched pair | R1 (load differs), R3 (clock differs), R4 (exits differ) |
| Exact command | `cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"; TS=$(date -u +%Y%m%d_%H%M%S); PATH="/c/WINDOWS/System32/OpenSSH:$PATH" TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 p2a_mono_spin 120 results/qnx-gate/${TS}_timer_probe2 --probe mono --load spin` |
| Dry-run | `… run_one.sh --dry-run timer_probe2 p2a_mono_spin 120 results/qnx-gate/TS_timer_probe2 --probe mono --load spin` (run today) |
| Expected duration | about 10–20 s |
| CPU impact | **the single vCPU is 100 % busy** for the run at SCHED_RR 5. Anything above priority 5 (the receiver 20, the watchdog 55, and presumably `sshd` and the kernel services) keeps running; anything at or below 5 is starved for the run. Whether `sshd` is above 5 is **unverified** (XP-1 shows it): if not, the ssh session can stall until the spinner ends, and the host timeout (180 s) ends it. |
| Permissions | as R1 |
| Expected outcome | prediction under H-busy-generic: lateness up to about 10.4 ms with a grid |
| Prerequisite beyond common | R1 done (so that a failure in R1's first-use unknowns does not first appear on a loaded guest); XP-1 recommended |
| Approval phrase | "approve AR-3 R2" |

## Row R3: `p1_cpu_xproc_spin` (separate; later)

| Item | Content |
|---|---|
| Purpose | the governor's own arrangement: a CPU-time timer (`timer_create(clock_getcpuclockid(spinner), SIGEV_PULSE)`, relative, one-shot) on another process's clock |
| Hypothesis | H-cpu-same: lateness equals R2's (generic delivery). H-cpu-worse: lateness is larger or has a different shape (CPU-time timers are checked on a coarser mechanism). The frozen S1 logs show a pulse typically **9.2–9.3 ms after the arm** (p10–p90 8.5–10.1 ms), for a 2.5 ms CPU request, which R3 can test directly. |
| Matched pair | R2 (same load, different clock). **There is no idle counterpart for this probe by construction** (`p2_core.h`: `cpu-xproc needs --load spin`); the idle control for the clock comparison is R1. |
| Exact command | `… run_one.sh timer_probe2 p1_cpu_xproc_spin 120 results/qnx-gate/${TS}_timer_probe2 --probe cpu-xproc --load spin` (prefix as in R1) |
| Duration / CPU / permissions | as R2 |
| Approval phrase | "approve AR-3 R3" |

## Row R4: `p2a_mono_spin_exits` (separate; later)

| Item | Content |
|---|---|
| Purpose | busy vCPU that **also executes kernel entries** (`--exits`): tests whether forcing guest/host transitions removes the delay |
| Hypothesis | H-exit (the VirtualBox issue 1003 mechanism: an exit-free vCPU is not interrupted): lateness drops toward the R1 value. If it does not drop, the exit-free explanation is weakened (note: "kernel entries" are not guaranteed to be VM exits; the probe's `--exits` is an approximation) |
| Matched pair | R2 (`--exits` is the only difference) |
| Exact command | `… run_one.sh timer_probe2 p2a_mono_spin_exits 120 results/qnx-gate/${TS}_timer_probe2 --probe mono --load spin --exits` |
| Duration / CPU / permissions | as R2 |
| Approval phrase | "approve AR-3 R4" |

## Rows identified but **not** requested here

| Row | Why it exists | Why it is not requested |
|---|---|---|
| R5 `--probe mono-hrt --allow-hrt` (AR-5) | tests `TIMER_TOLERANCE`/high-resolution configuration on the monotonic timer (candidates B and D3). The tool refuses it without `--allow-hrt`, which stands for a **separate approval**. | needs R2 first (no point if plain monotonic is already on time); an HRT setting may raise the interrupt rate (documented), so it is a distinct risk |
| R6 `--spinner-cpu`/`--receiver-cpu` rows (AR-4) | two-vCPU behaviour | needs a VM-configuration change and a throw-away clone: a different approval category; the running VM is 1-vCPU |
| R7 re-arm semantics probe (XP-2) | decides whether re-arming an expired/pending timer cancels or postpones its pulse (see `ROOT_CAUSE_DISCRIMINATION_PLAN.md`) | the program does not exist yet; it needs a host build, hash and its own deployment approval |

## How the four rows discriminate (read together, after all four, not before)

| Comparison | If equal | If different |
|---|---|---|
| R1 vs R2 (load) | the busy vCPU does not matter for plain timers | busy-load delays plain timers: the delay is not CPU-time-timer-specific |
| R2 vs R3 (clock) | CPU-time timers behave like plain timers | CPU-time timers have an extra delay (accounting/interrupt mechanism) |
| R2 vs R4 (exits) | kernel entries do not help | exits shorten the delay: supports the exit-free vCPU hypothesis |
| any row vs the frozen S1/S2 delay (about 5 ms median, 10 ms tail) | the delay is explained by the platform alone | the governor interaction adds delay (see re-arm findings in the discrimination plan) |

None of these outcomes can prove a root cause by itself (a guest-side measurement cannot separate hypervisor from host), and none is an acceptance result.
