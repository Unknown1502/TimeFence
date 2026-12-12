# AR3_R1_PACKET_AUDIT: audit of AR-3 row R1 (`p2a_mono_idle`, plain-timer idle probe)

Written for: the TimeFence owner / engineering lead.

**Verdict: REQUIRES CHANGES.** Two concrete defects stop R1 as specified: (F-1) the guest wrapper's stale-process test matches the wrapper's own process, so every run would end at the first check with `STALE_PROBE_PROCESS` (fail-closed, no probe starts, no data); (F-2) the packet's "exact command" uses `$BR`, which is not defined in the command. Neither is dangerous; both make R1 unable to deliver what is being approved.

Nothing was executed. No ssh, scp, probe or wrapper ran. This audit grants no approval. Status: **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

## 1. Authoritative version

| Item | Value |
|---|---|
| Packet | `decision_review/AR3_APPROVAL_PACKETS.md` sha256 `8b41d5967e0f3f6ee007d59b2d4429cde076f774bd45ea0295098c4e57fef348`, row "R1: `p2a_mono_idle`". It states that the rows are the unchanged rows of `blocker_resolution/APPROVAL_REQUESTS.md` AR-3, split. |
| Referenced scripts (all read in full) | `blocker_resolution/prepared/target_scripts/run_one.sh` sha256 `cbbd652a5fed3174768c63ac7353b2eaa2da5c4eda362ea76c611589a84eebb3`; `probe_remote.sh` `c8b7f6cf1f428f192af686087ca61c7ca918d99249ba633cfc136feabe7435e9`; probe source `prepared/timer_probe2/timer_probe2.c` (`80b979e1…1000`) and `p2_core.h` (`90e8369e…4551`); binary `64c8eec2…8b74` |
| Not referenced by R1 | `deploy_to_guest.sh`, `c4_matrix`, `s11_apply` |

## 2. What R1 actually runs

Host command in the packet (reproduced verbatim from the file; **not approved**):
```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"; TS=$(date -u +%Y%m%d_%H%M%S); PATH="/c/WINDOWS/System32/OpenSSH:$PATH" TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 p2a_mono_idle 120 results/qnx-gate/${TS}_timer_probe2 --probe mono --load idle
```
`run_one.sh` then runs, from the host (line 25, 36):
```
timeout 180 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx "sh /tmp/tf-blocker/probe_remote.sh timer_probe2 p2a_mono_idle 120 /tmp/tf-blocker/out/p2a_mono_idle --probe mono --load idle"
```
and afterwards `scp … "tf-qnx:/tmp/tf-blocker/out/p2a_mono_idle/*" .` (timeout 90) into `results/qnx-gate/${TS}_timer_probe2/p2a_mono_idle/`.

On the guest `probe_remote.sh` runs `/tmp/tf-blocker/timer_probe2 --label p2a_mono_idle --limit 120 --probe mono --load idle`. Argument parsing (`p2_parse`) accepts this (each option once; `--probe` and `--label` present; idle needs no spinner options).

## 3. Findings

| ID | Severity | Finding | Evidence | Required correction |
|---|---|---|---|---|
| **F-1** | **blocking** | **Self-matching stale check.** `probe_remote.sh:25` is `pidin ar \| grep -Eq '[c]4_matrix\|[t]imer_probe2'` and `:48` repeats it after the run. The wrapper's own command line is `sh /tmp/tf-blocker/probe_remote.sh timer_probe2 p2a_mono_idle 120 …`, which contains the text `timer_probe2` as its second argument. `pidin ar` prints every process's argv, including the wrapper's own; the `[t]` bracket trick only excludes the `grep` process, not the wrapper. The check is therefore true on every run: status file `STALE_PROBE_PROCESS`, wrapper exit 4, no probe started; `run_one.sh` reports `ANOMALY(ssh_rc=4)`. | **Real guest output** of an earlier approved run (2026-12-10 ~09:16Z) shows exactly this layout, including the wrapper itself: `48476184 sh /tmp/timefence-diag/diag_remote.sh busy full busy_rep1 120 /tmp/timefence-diag/out/busy_rep1` (`community_timer_diagnostic_20261210_144137/runs/busy_rep1/busy_rep1.procs_before.txt`). That wrapper (`diag_remote.sh:14`) did not self-match only because its tool name `timer_diag` does not occur in its own arguments. `probe_remote.sh` is derived from it but passes the tool name as an argument. Both packets list the `pidin ar` layout as "unverified"; it is in fact evidenced. No host test of `probe_remote.sh` exists (no test or mutation script references it; searched `blocker_resolution/`). | Anchor the pattern to the executable's own path, for example only lines whose first field after the pid is `/tmp/tf-blocker/timer_probe2` or `/tmp/tf-blocker/c4_matrix`; add a host test that feeds the real `procs_before.txt` plus a line containing the wrapper's argv and expects "not stale" (and a line with the probe running and expects "stale"); rehash; update AR-1-min pins (`AR1_MIN_PACKET_AUDIT.md` AR1-1). |
| **F-2** | blocking for "exact and copyable" | The packet's command uses `$BR`, defined only in the prose "Shorthand" line of the packet, not in the command block. Pasted as written, `$BR` is empty and the path becomes `bash /prepared/target_scripts/run_one.sh` (no such file; harmless failure, no contact). | `AR3_APPROVAL_PACKETS.md`, R1 "Exact command" | Put `BR=results/qnx-gate/2026-12-10_product_rc1/blocker_resolution` inside the command block (or spell the path out as the AR-1-min packet does). The same defect affects R2-R4. |
| F-3 | high | **The guest-side watchdog is silently optional.** `probe_remote.sh:37` starts `on -p 55 sh -c "…" > /dev/null 2>&1 &`. If `on` is missing or the priority change is refused, the failure is discarded and the script goes on (`WD=$!`, `wait $WD 2>/dev/null` returns at once); nothing verifies the watchdog is alive. The probe's own `alarm(120)` and the host `timeout 180` would still bound the run, but the packet describes the watchdog as an independent third layer. `on -p 55 sh -c …` ran in the earlier approved runs (`diag_remote.sh:22`, same text; status `exit_code=0`, no leftover `sleep`), which shows it starts; it was never observed firing. | `probe_remote.sh:37`; `community_timer_diagnostic_*/preflight/guest_state_after_runs.txt` (`n_watchdog_sleep=0`) | Add a liveness check after starting it (for example `kill -0 $WD`, record it in the status file) or state in the packet that the watchdog is best-effort and `alarm(120)` is the bound. XP-1 row 13 (`on`) is evidence, not control. |
| F-4 | low | Watchdog timing is misstated. The loop runs `(LIMIT+10)/5+1 = 27` iterations of `sleep 5`, so it fires at about **135 s**, not "130 s" as the packet's Common facts say. The probe's own `alarm(120)` (SIGALRM, default action terminate) fires first. | `probe_remote.sh:37`; `timer_probe2.c:266` | Correct the packet text. |
| F-5 | low | **Duration is overstated.** The packet says "about 10–20 s (not measured)". By the source the R1 series are `40 x (1 + 2.5 + 5 + 10 ms) = 0.74 s` plus a 0.2 s start-up sleep and a short drain per series: well under 2 s of probe time (host ssh/scp overhead excluded). Not measured; stated as a code reading. | `timer_probe2.c:366-370`, `N_PER_SERIES 40` | Correct the packet text; harmless. |
| F-6 | medium | **Guest output directory is reused, not refused.** `mkdir -p "$OUT"` and `> "$P.raw.txt"` overwrite a same-label earlier run on the guest; only the host destination is refused if it exists. A repeat with the same label would silently replace guest files (bounded to that label). Also `scp "…/p2a_mono_idle/*"` collects every file in that directory. Irrelevant for a first run (no such directory expected; XP-1 does not list it). | `probe_remote.sh:21-23,31`; `run_one.sh:40` | New label per attempt, or refuse an existing `out/<label>`. |
| F-7 | medium | **R1 is the first execution of the ELF on this guest.** Loadability of `libc.so.6` / `libgcc_s.so.1`, the SCHED_RR 20 setting by the probe's main thread (`set_self_prio`, refuses to run if it fails), and `ThreadCtl`/`pin_self` behaviour (`receiver_cpu` unset, so no pinning) are unverified. A loader failure ends the row harmlessly with a non-zero status. | `timer_probe2.c:270-273` | Accept as a stated first-run unknown. |
| F-8 | medium | Same unknowns as AR-1-min about ssh binary, `timeout` and argument conversion for the PATH-prefixed Windows binaries; additionally `scp "tf-qnx:/tmp/tf-blocker/out/p2a_mono_idle/*"` needs remote glob support in SFTP mode. The earlier community run used the same glob form through Git Bash and succeeded (`scp_rc=0`), binary not recorded. | `run_diag.sh`, `host_driver.txt` | See `AR1_MIN_PACKET_AUDIT.md` AR1-4/AR1-5. |

## 4. The audit questions

| Question | Answer |
|---|---|
| Probe mode / load mode | `mono` (absolute one-shot `CLOCK_MONOTONIC` pulse timers) / `idle` (no spinner thread, no child, no waker; `--exits` not given) |
| Target executable and arguments | `/tmp/tf-blocker/timer_probe2 --label p2a_mono_idle --limit 120 --probe mono --load idle` (wrapper adds `--label`, `--limit`) |
| Depends on AR-1-min? | Yes: `/tmp/tf-blocker/probe_remote.sh` and an executable `/tmp/tf-blocker/timer_probe2` (mode 755) must exist; otherwise `sh: cannot open` or `missing binary`, exit 2, harmless |
| Assumes a kernel instrumentation state? | No. The probe uses plain timers and pulses; no trace, no `tracelogger`. (The running kernel is `procnto-smp-instr` by name; irrelevant to R1.) |
| Invokes `timefenced` or a daemon? | No. The wrapper refuses to start if a TimeFence process or `/dev/timefence` exists (`probe_remote.sh:26-27`); the probe contains no TimeFence code (`timer_probe2.c` header). |
| Changes scheduler policy / priorities? | Only its **own** main thread: `pthread_setschedparam(SCHED_RR, 20)` (`set_self_prio`); exits with status 2 if refused. The wrapper starts its watchdog with `on -p 55`. No other process is touched. |
| Creates / overwrites / deletes files? | Creates guest `/tmp/tf-blocker/out/p2a_mono_idle/` with `*.identity.txt, .procs_before.txt, .raw.txt, .stderr.txt, .pids.txt, .status, .procs_after.txt` (and a transient `.wdstop`); overwrites same-name files of an earlier same-label run; deletes only its own `.wdstop` and `.watchdog_fired`. Host: `results/qnx-gate/${TS}_timer_probe2/p2a_mono_idle/` (refused if present). |
| Needs root? | The login is root by configuration; `on -p 55` and the SCHED_RR 20 setting rely on it (privilege requirements for non-root **UNKNOWN**). |
| SSH responsive during R1? | Yes in the idle row: one thread at priority 20 that sleeps in `MsgReceivePulse`; no spinner. |
| Is the 120 s watchdog independent and reliable? | Three layers: (1) the probe: `alarm(120)`, loop deadline 112 s, `TimerTimeout` per receive; (2) guest watchdog at about 135 s, but best-effort (F-3); (3) host `timeout 180` on ssh (does not stop a guest process). Layer 1 is independent of the wrapper and was never observed firing. The watchdog firing path was never exercised. |
| If the watchdog expires | `kill -9 <probe pid>`, then `exit_code=137` plus `WATCHDOG_FIRED` in the status file; `run_one.sh` reports an ANOMALY. For R1 there are no children. (For the spin rows `--load spin` is a thread in the same process, so `kill -9` ends it; for `cpu-xproc` rows the child spinner survives until its own `alarm`, at most 120 s.) |
| Reused PID? | Practically no: the wrapper is the parent and holds the PID (a zombie until `wait` returns); the watchdog only kills when the stop file is absent, i.e. while the parent has not yet returned from `wait`. QNX PIDs observed on this guest are large and increasing (e.g. 48586777). A formal proof does not exist (UNKNOWN). |
| Interruption leaves processes/files/device state? | If the host ssh dies, the guest wrapper is not guaranteed to be signalled (no pty); it ends by itself (R1 runs for seconds) or by its own bounds. Files remain under `/tmp/tf-blocker/out/p2a_mono_idle/`. No device or kernel state is changed. |
| Cleanup bounded to this run? | Yes. The wrapper kills only its recorded PID and removes only its own flag files; the optional manual cleanup is `rm -r /tmp/tf-blocker/out/p2a_mono_idle`. No cleanup is automatic for the output directory. |
| Output attributable to R1? | Yes: label in every file name; `raw.txt` header lines `# label=p2a_mono_idle … pid=<pid>`; `identity.txt` carries guest UTC start, `uname`, `pidin info` boot time and `id`; `host_driver.txt` carries host start/end UTC; `SHA256SUMS`. A same-label repeat on the guest would mix generations (F-6), so a unique label per attempt is needed. |

## 5. Is R1 scientifically useful for the two hypotheses?

| Hypothesis | Can R1 alone discriminate? | Reason |
|---|---|---|
| **H-B: platform timer delivery floor** (timers on a busy single vCPU are delivered about 9–11 ms after arming) | **No.** R1 is the *idle* control. It can show that plain timers are accurate at idle (expected, and already seen by the earlier diagnostic: idle lateness mostly 0–2 ms). Only a busy row (R2) tests the floor. R1 vs R2 together can support or weaken H-B for plain timers. | the probe has no load in R1 |
| **H-A: governor deadline re-arm postpones delivery** | **No.** R1 contains no governor logic and never re-arms a *pending* timer (each sample arms a timer that has already fired and been consumed). Testing H-A needs XP-2, which does not exist yet. | `timer_probe2.c` `series_mono` |
| Toolchain smoke test | **Yes** — and this is R1's real value: first end-to-end proof of deployment, wrapper, evidence collection and first execution, at the lowest load. | |

Limits of the design that apply even to R1+R2: 40 samples per interval (the nearest-rank p99 of 40 samples equals the maximum); the probe measures lateness against an absolute target on the monotonic clock, not the arm-relative delay seen in the frozen S1 logs; and a guest-side measurement cannot separate hypervisor from host from guest kernel (`ROOT_CAUSE_DISCRIMINATION_PLAN.md` §4). R1 alone cannot prove either cause.

## 6. Exact preconditions for R1 (all unmet today)

1. `probe_remote.sh` corrected and re-hashed (F-1); the corrected file deployed by a revised AR-1-min.
2. `BR` defined in the command (F-2).
3. XP-1 completed with `on`, `grep`, `sleep`, `pidin`, `/tmp` space acceptable and no TimeFence/probe process present.
4. AR-1-min ended with `DEPLOY OK` for the corrected files.
5. Separate explicit owner approval for R1 only.

## 7. What approval of R1 would not authorise

R2, R3, R4, R5 (`--allow-hrt`), XP-2, CI-1, CI-2, any `timefenced` or `tracelogger` start, any retry after an anomaly, deployment of any file.
