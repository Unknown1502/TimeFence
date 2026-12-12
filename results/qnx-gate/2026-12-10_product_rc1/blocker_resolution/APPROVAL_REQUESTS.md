# APPROVAL_REQUESTS.md

**Nothing in this file has been executed, and no request below is approved.** Each item needs its own explicit user approval, given for that item. Broad access, an earlier approval for something else, or silence is **not** approval. A failed diagnostic is an honest result, not permission to retry blindly: every packet below has one run, no retry loop.

Standing rules in force for every item: do not reboot or force-reset the running VM `timefence-qnx`; do not touch `SIFT-Workstation`, frozen evidence, or the QSC installation and profile; no Hyper-V / VBS / WSL / BCD change; no commit, push or upload; no QNX kernel performance comparison is published; no credential, cookie, OTP or token is requested or stored.

## Common facts for AR-1 .. AR-5 (TimeFence-free tools)

* **Binaries** (canonical build `build_trial_6`, rebuilt identically three times; qcc `-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g`):

  | file | sha256 |
  |---|---|
  | `c4_matrix` | `d6df62427822a901c2a2b00f5aac74496278edccb064e45b9dac934e526c4f54` |
  | `timer_probe2` | `64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74` |
  | `s11_apply` | `0db7d89d370adb6bba298d9e341459a220a897b002d79dd24d05ffc5e336a7e3` (not deployed by any request below) |

  Host staging copy: `C:\tf-qnx\build\blocker_prepared`. cksum (POSIX) of the three files to deploy: `c4_matrix 3073910737 40728`, `timer_probe2 243745138 56456`, `probe_remote.sh 3560225619 9430` (corrected wrapper v2 with QNX shell parser fix).
* **None of these tools starts `timefenced`, opens `/dev/timefence`, or runs a TimeFence workload.** The guest wrapper refuses to start if any TimeFence process or `/dev/timefence` exists.
* **Host-side validation already done**: `host_validation/host_validation_run1.log` (tests 60 / 90 / 85 checks, mutants 29/29, 60+3 equivalent, 58+4 equivalent, S2 evaluator 34 x 2 awks, all rc=0).
* **Guest alias**: `tf-qnx` (the only `Host` in `C:\tf-qnx\keys\ssh_config`; key authentication only, `BatchMode=yes`). A clone needs its own alias (see AR-4).
* **Evidence destination** for every run: a **new** directory `results/qnx-gate/<YYYYMMDD_HHMMSS>_<tag>/<label>/`; `run_one.sh` refuses an existing label directory and writes `SHA256SUMS`.

Dry-run output (printed only, nothing contacted):

```
$ deploy_to_guest.sh --dry-run C:/tf-qnx/build/blocker_prepared
files to copy (host cksum):
  3073910737 40728 c4_matrix
  243745138 56456 timer_probe2
  3560225619 9430 probe_remote.sh
DRY RUN (nothing executed). Would run:
  ssh -F "C:/tf-qnx/keys/ssh_config" -o BatchMode=yes tf-qnx 'mkdir -p /tmp/tf-blocker/out'
  scp -F "C:/tf-qnx/keys/ssh_config" -o BatchMode=yes <the three files> tf-qnx:/tmp/tf-blocker/
  ssh ... 'chmod 755 /tmp/tf-blocker/c4_matrix /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; cksum /tmp/tf-blocker/*'

$ run_one.sh --dry-run timer_probe2 p1_cpu_xproc_spin 120 <dest> --probe cpu-xproc --load spin
timeout 180 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx "sh /tmp/tf-blocker/probe_remote.sh timer_probe2 p1_cpu_xproc_spin 120 /tmp/tf-blocker/out/p1_cpu_xproc_spin --probe cpu-xproc --load spin"
scp -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes "tf-qnx:/tmp/tf-blocker/out/p1_cpu_xproc_spin/*" "<dest>/p1_cpu_xproc_spin/"

$ run_one.sh --dry-run c4_matrix c4_run1 60 <dest>
timeout 120 ssh ... tf-qnx "sh /tmp/tf-blocker/probe_remote.sh c4_matrix c4_run1 60 /tmp/tf-blocker/out/c4_run1 "
```

One note found while preparing this: the header comment of `timer_probe2.c` mentions a driver `run_probe3_matrix.sh`. **That script does not exist**; probe 3 rows are run with `run_one.sh`, one invocation per row, as listed in AR-4. (The comment is not corrected, because changing the source would change the hash validated above; the comment has no effect on behaviour.)

---

## AR-1  Deploy the three prepared files to the guest `timefence-qnx`

| # | Item | |
|---|---|---|
| 1 | Purpose and hypothesis | Make the prepared tools available on the guest. No hypothesis; this is the prerequisite of AR-2 .. AR-5. |
| 2 | Commands and files | `bash prepared/target_scripts/deploy_to_guest.sh C:/tf-qnx/build/blocker_prepared` (the dry-run above shows the exact `ssh`/`scp`). Writes only under `/tmp/tf-blocker` on the guest; cksum-verified; runs nothing. |
| 3 | Runtime and resources | Seconds; about 100 kB copied. |
| 4 | Watchdog and recovery | Nothing runs; a failed copy leaves at most a partial `/tmp/tf-blocker`, removable with `rm -r /tmp/tf-blocker`. |
| 5 | Snapshot / backup | None needed: no persistent system change. The baseline snapshot `timefence-qnx-baseline-1vcpu` exists (not touched). |
| 6 | Evidence output | `results/qnx-gate/<ts>_deploy/deploy.txt` (the printed cksums), new directory. |
| 7 | Stop conditions | any ssh/scp error or cksum mismatch: stop, report, do not retry. |
| 8 | Risks and rollback | Low. Guest `/tmp` fill (100 kB). Rollback: remove `/tmp/tf-blocker`. The guest is **not** rebooted or reset in any case. |

## AR-2  C4 direct-SchedSet matrix (15 cases K01-K15), guest `timefence-qnx`

| # | Item | |
|---|---|---|
| 1 | Purpose and hypothesis | Decide, with a standalone program and no governor, what the documented SchedSet / ability rules do on this guest, and whether the recorded **same-uid ESRCH** reproduces (it contradicts the docs; unexplained). Hypotheses: (a) it was a target-process lifetime or tid artefact of the earlier harness; (b) it is a real behaviour of this guest. The matrix distinguishes `SchedGet` from `SchedSet` failures. |
| 2 | Commands and files | After AR-1: `TF_GUEST=tf-qnx bash prepared/target_scripts/run_one.sh c4_matrix c4_run1 60 results/qnx-gate/<ts>_c4_matrix` (tool arguments: none, defaults `--uid-a 1000 --uid-b 2000`). The program must run **as root**; the non-root cases are done by `setgid`/`setuid` to those two **numeric** uids in throw-away children, which need not exist in the password file. It creates no users and changes no account. |
| 3 | Runtime and resources | Under 60 s (the program's own default hard stop is 90 s, `--limit` 20..300; the wrapper passes `--limit 60`); it forks short-lived children it creates itself and signals only them (`make_target`, `kill(c, SIGKILL)`). |
| 4 | Watchdog and recovery | `alarm(60)`; priority-55 guest watchdog kills only the recorded pid after limit + 10 s; host timeout limit + 60 s; `pidin` cleanup check. |
| 5 | Snapshot / backup | As AR-1. |
| 6 | Evidence output | `results/qnx-gate/<ts>_c4_matrix/c4_run1/` (`c4_run1.raw.txt`, `.status`, `.identity.txt`, `.procs_before.txt`, `SHA256SUMS`, `host_driver.txt`). |
| 7 | Stop conditions | non-zero exit, `WATCHDOG_FIRED`, `CLEANUP_FAIL`, TimeFence process seen, missing end marker, ssh/scp failure. The run is kept and reported, **not repeated**. |
| 8 | Risks and rollback | Modifies scheduling of its own children only; no system setting. A bug would be contained to its own pids (pid < 2, own pid and processes with 64 or more threads are refused by the design; the host tests cover the expectations table). Rollback: none needed. |

## AR-3  1-vCPU timer probes on `timefence-qnx` (the existing, running, 1-vCPU VM)

Four separate invocations, in this order, one run each. Conditions follow `S1_S2_DIAGNOSTIC_DESIGN.md` section 4 (C0, C1, C1x):

| run label | arguments (after the label, limit and dest) | condition |
|---|---|---|
| `p2a_mono_idle` | `--probe mono --load idle` | C0 idle control (expected ~1 ms per the community data) |
| `p2a_mono_spin` | `--probe mono --load spin` | C1 busy, plain CLOCK_MONOTONIC timer |
| `p1_cpu_xproc_spin` | `--probe cpu-xproc --load spin` | C1 busy, CPU-time timer on another process's clock (the governor's arrangement) |
| `p2a_mono_spin_exits` | `--probe mono --load spin --exits` | C1x: busy plus kernel entries |

| # | Item | |
|---|---|---|
| 1 | Purpose and hypothesis | Test H1 (an exit-free busy vCPU delays the timer interrupt) against H2/H4 (guest-side cause) by checking whether a **plain** monotonic timer shows the same 0-10 ms lateness as the CPU-time timer, and whether adding kernel entries changes it. Reading table: `S1_S2_DIAGNOSTIC_DESIGN.md` ("How to read the outcomes"). The outcome is not an acceptance criterion and cannot by itself prove a root cause. |
| 2 | Commands and files | After AR-1, per row: `bash prepared/target_scripts/run_one.sh timer_probe2 <label> 120 results/qnx-gate/<ts>_timer_probe2 <arguments>` (exact lines printed by `--dry-run`, example above). |
| 3 | Runtime and resources | Each run needs about 10-20 s of its 120 s limit; one spinner child (SCHED_RR 5) and up to two helper threads. **It makes the single vCPU busy at a low priority**, so interactive latency of that guest may rise during the run (the spinner runs at SCHED_RR 5; whether the guest's sshd runs above that was **not checked**). |
| 4 | Watchdog and recovery | tool `alarm(120)` + monotonic deadline 112 s + `TimerTimeout` on every receive; priority-55 watchdog kills only the recorded pid at 130 s; host timeout 180 s; `pidin` cleanup check. |
| 5 | Snapshot / backup | None: no persistent change. If the guest stops responding, the only recovery is by the user (the standing rule forbids this assistant to reset it). The baseline snapshot remains for re-cloning. |
| 6 | Evidence output | `results/qnx-gate/<ts>_timer_probe2/<label>/` per run, each with `SHA256SUMS`. |
| 7 | Stop conditions | first anomaly stops the batch (see AR-2 list plus `missed_samples>0`). Order is idle, spin, cpu-xproc, exits: the first spin row is the first moment the guest is loaded. |
| 8 | Risks and rollback | Low to moderate: a runaway spinner on the only vCPU, bounded by three independent time limits (tool alarm, guest watchdog, host timeout). Rollback: none beyond the watchdog. |

## AR-4  2-vCPU probe 3 on a throw-away clone (rows D0-D4)

**Depends on:** AR-1 (the same files, to the clone) and **a decision by the user** on how the clone is started and reached. The clone `timefence-qnx-2vcpu-diag` was recorded as existing in the earlier work; it is **not** the running `timefence-qnx`. The `C:\tf-qnx\keys\ssh_config` has only the alias `tf-qnx`; a second alias for the clone does not exist and must be created (a new `Host` entry, with `HostName` set to the clone's address) before `TF_GUEST=<clone-alias>` can be used. **Port conflict to resolve first:** my notes record that the earlier recovery clone uses the same NAT ssh forward (127.0.0.1:2222) as the running `timefence-qnx`, so a clone must **not** be started while `timefence-qnx` is running unless its forwarded port is changed (a change to the clone's settings, not to `timefence-qnx`). Whether the clone named below still exists and which port it uses was **not checked** in this offline phase.

| run label | arguments | row |
|---|---|---|
| `p3_d0_mono_idle` | `--probe mono --load idle` | D0 |
| `p3_d1_cpu_xproc_s0_r0` and `p3_d1_mono_s0_r0` | `--probe cpu-xproc` (or `--probe mono`) `--load spin --spinner-cpu 0 --receiver-cpu 0` | D1 (decisive: #1003 predicts no stall, the earlier notes say stall) |
| `p3_d2_..._s0_r1` | `--spinner-cpu 0 --receiver-cpu 1` | D2 |
| `p3_d3_..._s1_r0` | `--spinner-cpu 1 --receiver-cpu 0` | D3 (#1003 predicts the freeze) |
| `p3_d4_..._s1_r1` | `--spinner-cpu 1 --receiver-cpu 1` | D4 |

Example, limit 150 (the dry-run shows `timeout 210`): `TF_GUEST=<clone-alias> bash run_one.sh timer_probe2 p3_d1_cpu_xproc_s0_r0 150 <dest> --probe cpu-xproc --load spin --spinner-cpu 0 --receiver-cpu 0`.

| # | Item | |
|---|---|---|
| 1 | Purpose and hypothesis | Decide whether lateness / stalls depend on which vCPU is busy and which holds the receiver (the timer vCPU is the last one in #1003's mechanism). Outcome table: `S1_S2_DIAGNOSTIC_DESIGN.md`. A freeze does **not** disprove or prove anything beyond "this configuration stalls on 7.2.22". |
| 2 | Commands and files | VM start of the clone (user decision), then `run_one.sh` per row, D0 first. Order in the packet: D0, D1, D2, D3, D4; each row `mono` before `cpu-xproc`. |
| 3 | Runtime and resources | Up to about 3 min per row x 9-10 rows; starts one VirtualBox VM with 2 vCPUs on the same host (RAM of the clone as configured; the host is otherwise idle). |
| 4 | Watchdog and recovery | As AR-3 **but the in-guest watchdog cannot act if the whole guest freezes** (that is the very failure under test). The host-side `timeout` (limit + 60 s) then ends the ssh and the run is recorded as `ANOMALY(ssh_rc=124)`. Recovery of a frozen *clone* is by powering that clone off (a forced power-off of a throw-away clone); **this is the only forced action in this document and is requested explicitly here: it applies to `timefence-qnx-2vcpu-diag` only, never to `timefence-qnx`.** |
| 5 | Snapshot / backup | The clone is disposable; re-clone from `timefence-qnx-baseline-1vcpu` (the rollback) if damaged. `timefence-qnx` is not started, stopped or changed. |
| 6 | Evidence output | `results/qnx-gate/<ts>_timer_probe2_2vcpu/<label>/`, same file set as AR-3; a frozen run keeps whatever was written. |
| 7 | Stop conditions | first anomaly stops the batch: **a freeze stops it at once** (that row's outcome is the result; the next row is not attempted without a new approval). |
| 8 | Risks and rollback | Moderate: guest freeze is expected for some rows (D3 is predicted to freeze). The effect of a frozen 2-vCPU guest on the host and on other VMs (including the running `timefence-qnx`) has **not been measured**; do not assume it is harmless. Rollback: power off and discard the clone, re-clone from the baseline. |

## AR-5  (optional, last) HRT variant on a monotonic clock

| # | Item | |
|---|---|---|
| 1 | Purpose and hypothesis | Does the documented HRT configuration (`TIMER_TOLERANCE` on a **monotonic** timer) change lateness on this platform? Not applicable to CPU-time timers (documented EINVAL). Needs `PROCMGR_AID_HIGH_RESOLUTION_TIMER`. |
| 2 | Commands and files | `run_one.sh timer_probe2 p2b_monohrt_spin 120 <dest> --probe mono-hrt --load spin --allow-hrt` on `timefence-qnx` (exact line printed by `--dry-run`). The flag `--allow-hrt` is the program-level mark of this approval. |
| 3-8 | as AR-3 | Extra risk: HRT may raise interrupt rate (documented). If `TIMER_TOLERANCE` fails the series is skipped and the errno recorded, which is itself the result. |

## AR-6  S9 (IPC / priority inheritance), **starts the governor**

| # | Item | |
|---|---|---|
| 1 | Purpose and hypothesis | Run the existing S9 scenario and its host-tested evaluator: (A) the server's CPU clock shows at least the requested work, (B) the partition's accounted CPU does not exceed the client process's CPU (server CPU not billed to the client partition). No hypothesis about performance. |
| 2 | Commands and files | On the guest as root: `sh product_suite_remote.sh <run-tag> s9` in `/tmp/timefence-rc1`, collected by `tests/target/s9_collect.sh`, evaluated by `tests/target/s9_eval.awk`. The scenario starts its own `timefenced --exit-after 90 --prio 40`. |
| 3 | Runtime | about 1-2 min; one daemon, one server (prio 30), one client (prio 20, `--spin-ms 12`). |
| 4 | Watchdog | the suite's own priority-55 watchdog and `--exit-after`; plus host timeout (to be set when the packet is approved). |
| 5 | Snapshot / backup | no persistent change; the suite expects the product files in `/tmp/timefence-rc1` (`cd $D || exit 2`); their presence and hashes on the guest must be verified **before** the run (not checked in this mission). |
| 6 | Evidence output | a **new** run tag, new directory under `results/qnx-gate/`. |
| 7 | Stop conditions | any `INCOMPLETE` or non-zero suite exit stops everything; no retry. |
| 8 | Risks and rollback | **Starts `timefenced`: not allowed without the separate approval and, per the standing rule in memory, without the user having approved `docs/STARTUP_REPORT.md` first.** The late budget pulse (S1/S2) may make a demoted sender rarer, which yields INCOMPLETE and not PASS. **Open user decision before the run:** confirm the (A)+(B) operationalisation of the S9 sentence (`S9_S11_C4_COVERAGE_AUDIT.md`). |

## AR-7  Plan-conformant S2, **starts the governor**

Not ready to run. It needs three user decisions and an implementation not yet written:

1. the **sampling point and interval** of the independent clock observer (and the `maxgap_ns` validity value);
2. **adaptive or hard** mode (the frozen S2 used hard) and **10 ms vs 100 ms** window (the plan says 10 ms);
3. approval to add the observer process (a workload addition, not production code).

The evaluator `prepared/s2_plan/s2_plan_eval.awk` is host-tested; the observer is not implemented. No S2 threshold, duration or criterion is changed by any of this. Same governor-start rules as AR-6.

## Further requests (each separate, none prepared to run)

| ID | Request | State / what the user must do |
|---|---|---|
| AR-8 | S11 (SCHED_SPORADIC baseline) | **User decides the criteria first** (my tooling adds none): normal and low priority, max replenishments, period and budget defaults (250 permille / 10 ms, 30, 1, 4 are placeholders of the host-tested parameter module). `s11_apply` is dry-run by default; `--apply` is a separate act; **not deployed by AR-1**. |
| AR-9 | 8.0.6 baseline as a separate installation | `QNX_806_BASELINE_PLAN.md`: user-only, QSC GUI, Conservative policy, new directory such as `D:\qnx806`; needs the user's own sign-in. |
| AR-10 | Host-side "kicker" experiment (a separate host process nudging the guest's timer vCPU) | Idea only; not designed or built. Needs design approval first. |
| AR-11 | Native-hardware validation | `NATIVE_HARDWARE_READINESS.md`: blocked on suitable hardware; no disk or USB write is planned or permitted. |
| AR-12 | GitHub #1003 comment | The text is drafted and **not posted**; the browser is signed out of GitHub. The user must sign in themselves; no credential is requested. Posting is an external, public action and needs a "post" confirmation after the user reads the final text. |

## How to approve

Reply per item, for example: "approve AR-1, AR-2" (nothing else becomes approved), or "approve AR-3 with limit 90". An approval is consumed by one run of that packet; a later re-run needs a new one.
