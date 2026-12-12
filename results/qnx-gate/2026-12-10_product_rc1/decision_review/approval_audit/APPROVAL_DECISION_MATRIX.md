# APPROVAL_DECISION_MATRIX

Written for: the TimeFence owner / engineering lead.

Anything that cannot be verified from the repository is labelled **UNKNOWN**. Nothing was executed; **this matrix grants no approval.** Status: **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Frozen criteria unchanged: S1 adaptive ≤10 permille, S1 hard ≤10 permille, S2 p99 overshoot ≤2 ms.

## 1. Summary matrix

| Operation | Scope | Preconditions | Key risks | Required corrections | Verdict |
|---|---|---|---|---|---|
| XP-1 | 14 read-only commands in one ssh session to `tf-qnx` (`127.0.0.1:2222`, root, key auth) | VM running and reachable (UNKNOWN); only `timefence-qnx` on port 2222 (UNKNOWN); host `ssh`/`timeout` provenance recorded | nil to low on the guest; host `timeout` may not stop a native `ssh.exe` (UNKNOWN); `pidin ar` discloses process command lines | C-X1 (row 9 must show `/tmp/tf-blocker` contents), C-X2 (extend utility list), C-X3 (completeness marker and host timestamps), C-X4 (record ssh/timeout provenance, VM identity), C-X5 (internal output) | **APPROVAL-READY WITH CONDITIONS** |
| AR-1-min | Copy `timer_probe2` and `probe_remote.sh` to `/tmp/tf-blocker`, `chmod 755`, compare `cksum` | XP-1 done; **corrected `probe_remote.sh`** with new pins; environment cleared of `AR1_SHA_*`, `AR1_PROBE_REMOTE_DIR`, `TF_GUEST` | deploys a script with a verified self-match defect (R1 would stop at its first check); test-only variables can disable the hash gate; first use of Windows ssh/scp + `timeout` + MSYS argument conversion; weak integrity check (32-bit CRC although guest sha256 via `openssl` is evidenced) | AR1-1 (blocking), AR1-2, AR1-4, AR1-5, AR1-7 (see `AR1_MIN_PACKET_AUDIT.md`) | **REQUIRES CHANGES** |
| AR-3 R1 | Plain-timer idle probe, `--probe mono --load idle`, 120 s limit (runtime by code reading under 2 s) | AR-1-min `DEPLOY OK` for the corrected files; XP-1 shows `on`, `grep`, no leftover processes; `$BR` defined | wrapper stale check matches itself → every run stops at `STALE_PROBE_PROCESS` (no data); watchdog best-effort; first execution of the ELF | F-1 (blocking), F-2 (blocking), F-3, F-4, F-5, F-6 (see `AR3_R1_PACKET_AUDIT.md`) | **REQUIRES CHANGES** |

## 2. XP-1 detail

| Item | Content |
|---|---|
| Exact target-side commands | the 14 listed in `XP1_PACKET_AUDIT.md` §3 (uname, id, date, pidin info, pidin, pidin ar, pidin syspage=qtime, pidin syspage=cpuinfo, ls -ld, ls -la /tmp, df -h, ls -l /proc/boot, the `command -v` loop, ls tracelogger paths) |
| Exact host-side command | the block in `XP1_APPROVAL_PACKET.md` §3 (`timeout 90 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx '<script>'` with output redirected to `results/qnx-gate/${TS}_xp1_env/`), after the corrections above |
| Expected files and outputs | host: `xp1_readonly.txt`, `xp1_stderr.txt`, `xp1_rc.txt` (`ssh_rc=0`), `SHA256SUMS`; the stdout ends with `## end` |
| Expected target-side side effects | none beyond the ssh login: an `sshd-session` and a `sh -c` process for the session's duration; login-record writes UNKNOWN |
| Failure / abort | `ssh_rc` ≠ 0 or missing `## end`: stop, keep evidence, no retry; host-key mismatch is a reportable result |
| Cleanup | none on the guest; the host evidence directory stays |
| Evidence of successful completion | `ssh_rc=0`, `## end` as last line, `SHA256SUMS` verifies, guest `date` within the run window, guest boot time recorded |
| Does **not** authorise | AR-1-min, any AR-3 row, CI-1, CI-2, XP-1b, XP-2, `timefenced`, `tracelogger`, retries |

## 3. AR-1-min detail

| Item | Content |
|---|---|
| Exact target-side commands | step 1 `if [ -e /tmp/tf-blocker/timer_probe2 ] \|\| [ -e /tmp/tf-blocker/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK`; two `scp` uploads to `tf-qnx:/tmp/tf-blocker/`; step 3 `chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && ls -l /tmp/tf-blocker` |
| Exact host-side command | `PATH="/c/WINDOWS/System32/OpenSSH:$PATH" AR1_APPROVED=AR-1 bash results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/ar1_minimal/deploy_ar1_min.sh --execute --build-dir C:/tf-qnx/build/blocker_prepared --evidence-dir results/qnx-gate/${TS}_ar1_deploy` (from `AR1_MIN_APPROVAL_PACKET.md` §4), to be revised per AR1-1/AR1-2/AR1-4 |
| Expected files and outputs | guest: `/tmp/tf-blocker/timer_probe2` (56,456 bytes), `/tmp/tf-blocker/probe_remote.sh` (3,172 bytes in the **current** version; the corrected version will differ), mode 755; host: `<evidence>/deploy.txt`, `SHA256SUMS`; last line `DEPLOY OK` |
| Expected target-side side effects | one directory, two files, one `chmod`; nothing executed |
| Failure / abort | first anomaly stops, nothing retried, evidence kept, guest left as is; the next run is refused by step 1 |
| Cleanup | optional and **manual**, needs its own approval: `ssh … tf-qnx 'rm /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; rmdir /tmp/tf-blocker'` |
| Evidence of successful completion | `DEPLOY OK`; guest `cksum` lines equal to the host values; `ls -l` shows both files with 755; the guest sha256 too after AR1-7; `SHA256SUMS` verifies |
| Does **not** authorise | executing either file, any AR-3 row, XP-1, CI-1/CI-2, `timefenced`, a retry, a cleanup |

## 4. AR-3 R1 detail

| Item | Content |
|---|---|
| Exact target-side commands | `sh /tmp/tf-blocker/probe_remote.sh timer_probe2 p2a_mono_idle 120 /tmp/tf-blocker/out/p2a_mono_idle --probe mono --load idle`, which runs `/tmp/tf-blocker/timer_probe2 --label p2a_mono_idle --limit 120 --probe mono --load idle` under a priority-55 watchdog started with `on -p 55`; then host `scp` of `/tmp/tf-blocker/out/p2a_mono_idle/*` |
| Exact host-side command | `PATH="/c/WINDOWS/System32/OpenSSH:$PATH" TF_GUEST=tf-qnx bash <BR>/prepared/target_scripts/run_one.sh timer_probe2 p2a_mono_idle 120 results/qnx-gate/${TS}_timer_probe2 --probe mono --load idle`, **with `BR=results/qnx-gate/2026-12-10_product_rc1/blocker_resolution` defined in the command** (F-2) |
| Expected files and outputs | guest `/tmp/tf-blocker/out/p2a_mono_idle/p2a_mono_idle.{identity,procs_before,raw,stderr,pids,status,procs_after}.txt` style files; host copies plus `ssh_stdout.txt`, `scp_stdout.txt`, `host_driver.txt` (`verdict=OK`), `SHA256SUMS`; raw output: 4 series x 40 `S` lines (160) and 4 `D` lines, ending `# EXIT_STATUS=0` |
| Expected target-side side effects | one short-lived process (the probe, with 3 threads at most: main at SCHED_RR 20) and the watchdog `sh`; files as above; no kernel, device or configuration change |
| Failure / abort | any non-zero tool exit, `WATCHDOG_FIRED`, leftover process, TimeFence process, missing end marker, `missed_samples>0`, missing summaries, any ssh/scp error: verdict ANOMALY, nothing retried |
| Cleanup | process leftovers are checked and reported; the output directory is kept; optional `rm -r /tmp/tf-blocker/out/p2a_mono_idle` (manual) |
| Evidence of successful completion | `verdict=OK`; `status` file `exit_code=0` and no `WATCHDOG_FIRED`/`CLEANUP_FAIL`; `procs_after` free of `timer_probe2`; end marker present; guest start/end UTC inside the host window |
| Does **not** authorise | R2, R3, R4, R5, XP-2, CI-1, CI-2, `timefenced`, retries, deployment |

## 5. Expected current outcome if the packets were run unchanged

| Operation | Predicted outcome | Basis |
|---|---|---|
| XP-1 | completes; output answers most questions, but cannot predict AR-1-min's refusal and gives no persistence or instrumentation proof | packet and source reading |
| AR-1-min | would deploy the files (if the host tooling behaves) | scripts and fakes-based tests |
| R1 | **would end at the wrapper's first check** with `STALE_PROBE_PROCESS` (rc 4) and produce no samples | `AR3_R1_PACKET_AUDIT.md` F-1, based on real guest `pidin ar` output |

## 6. Not requested and not recommended here

AR-3 R2–R4, R5 (`--allow-hrt`), CI-1, CI-2, XP-1b (host-side, optional but recommended by condition C-X4 to confirm the running VM), XP-2.
