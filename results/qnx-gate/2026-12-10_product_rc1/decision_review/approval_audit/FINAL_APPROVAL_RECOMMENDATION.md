# FINAL_APPROVAL_RECOMMENDATION

Written for: the TimeFence owner / engineering lead.

**NO TARGET EXECUTION WAS PERFORMED. NO APPROVAL WAS GRANTED BY THIS AUDIT.**

Status: **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Frozen criteria unchanged (S1 adaptive ≤10 permille, S1 hard ≤10 permille, S2 p99 overshoot ≤2 ms). S1 and S2 fail on VirtualBox NEM/WHP 1 vCPU; native acceptance has not been run; root cause is unproven; F1 is REQUIRES CHANGES and unimplemented; no external audit is authorised.

## A. Verdicts

| Operation | Verdict | One-line reason |
|---|---|---|
| **XP-1** | **APPROVAL-READY WITH CONDITIONS** | read-only on the guest; defects are precision/evidence (row 9 cannot show `/tmp/tf-blocker` contents; utility list incomplete; no completeness marker rule) |
| **AR-1-min** | **REQUIRES CHANGES** | the mechanism is sound, but it deploys a `probe_remote.sh` with a verified self-match defect; test-only environment variables can silently disable the hash gate |
| **AR-3 R1** | **REQUIRES CHANGES** | with the real guest `pidin ar` layout the wrapper's stale-process check matches itself, so R1 stops at `STALE_PROBE_PROCESS` with no data; the command's `$BR` is undefined |

A safe HOLD is recommended for AR-1-min and R1. XP-1 may be submitted for the owner's decision once its conditions are written into the approved text.

## B. Critical blockers (each supported by inspected files)

| # | Blocker | Evidence |
|---|---|---|
| B1 | `probe_remote.sh:25` and `:48` match the wrapper's own argv (`… probe_remote.sh timer_probe2 <label> …`) | script read in full; real guest `pidin ar` lines such as `sh /tmp/timefence-diag/diag_remote.sh busy full busy_rep1 120 /tmp/timefence-diag/out/busy_rep1` in `community_timer_diagnostic_*/runs/busy_rep1/busy_rep1.procs_before.txt`; the earlier wrapper avoided it only because its tool name is not in its arguments; no test of `probe_remote.sh` exists |
| B2 | AR-1-min is pinned to that file (hash `c8b7f6cf…` in `deploy_ar1_min.sh:23` and the packet), so deploying first and fixing later forces a second deployment that the script refuses until a cleanup is approved | `deploy_ar1_min.sh` lines 22-23, 55 |
| B3 | R1's "exact command" cannot be pasted: `$BR` is not defined in the block | `AR3_APPROVAL_PACKETS.md` R1 row |
| B4 | The AR-1-min hash gate and source directory are overridable by `AR1_SHA_TIMER_PROBE2`, `AR1_SHA_PROBE_REMOTE`, `AR1_PROBE_REMOTE_DIR` in `--execute` mode, and the test sets them | `deploy_ar1_min.sh` lines 22-25; `test_deploy_ar1_min.sh` line 24 |

Not blockers but real unknowns: the Windows `ssh.exe`/`scp.exe` + `timeout` + MSYS argument-conversion combination has never run; whether `timeout` terminates a native Windows child; the guest `cksum` algorithm; the identity of the VM behind port 2222.

## C. Required corrections (numbered)

| # | File and section | Correction |
|---|---|---|
| 1 | `blocker_resolution/prepared/target_scripts/probe_remote.sh` lines 25 and 48 (do not edit in place without a new hash and approval record; create a corrected version and re-pin) | anchor the stale-process pattern to the executable path (`/tmp/tf-blocker/timer_probe2`, `/tmp/tf-blocker/c4_matrix`) so the wrapper's own argv cannot match |
| 2 | new host test next to the prepared scripts | test `probe_remote.sh` against fixtures: the real `procs_before.txt` plus the wrapper's own line (must not be stale) and a line with the probe running (must be stale); add mutants; record in the packet |
| 3 | `probe_remote.sh` line 37 | verify the watchdog started (`kill -0`) and record it in the status file, or document it as best-effort |
| 4 | `AR3_APPROVAL_PACKETS.md` Common facts and R1 (and R2–R4) | define `BR` inside every command block; watchdog fires at about 135 s, not 130 s; expected duration for R1 is under 2 s of probe time by code reading, not 10-20 s |
| 5 | `deploy_ar1_min.sh` lines 22-25, 52-53, 55 / `AR1_MIN_APPROVAL_PACKET.md` §4 | refuse `--execute` when any of `AR1_SHA_*`, `AR1_PROBE_REMOTE_DIR`, `TF_GUEST` is set (or at least prefix the approved command with `env -u … -u … bash …` and add a pre-check printing the `AR1_*`/`TF_GUEST` variables); add test and mutant |
| 6 | `deploy_ar1_min.sh` and `AR1_MIN_APPROVAL_PACKET.md` A6 | add the guest sha256 comparison with `openssl dgst -sha256` (as used by `scripts/windows/deploy_qnx.ps1:64` and recorded in `deploy.log`); update A6, which says guest sha256 was unchecked |
| 7 | `deploy_ar1_min.sh` step 1 | treat a dangling symlink at either target path as existing (`[ -L ]`), or record the residual |
| 8 | `AR1_MIN_APPROVAL_PACKET.md` A1 | reword: the earlier Git Bash community run used a bare `ssh`/`scp` of unrecorded provenance and succeeded; the PATH prefix is a new combination; before the real run record `command -v ssh scp timeout` and `ssh -V`, and set `MSYS2_ARG_CONV_EXCL='*'` (documented MSYS2 behaviour; not verified here) |
| 9 | `XP1_APPROVAL_PACKET.md` §2 row 9 and §4 | replace `ls -ld /dev/timefence /tmp/tf-blocker` by `ls -ld /dev/timefence` plus `ls -la /tmp/tf-blocker` (15 commands), or drop the claim that row 9 predicts AR-1-min's refusal |
| 10 | `XP1_APPROVAL_PACKET.md` §2 row 13 | add `grep chmod ls openssl` to the utility list |
| 11 | `XP1_APPROVAL_PACKET.md` §3 and §6 | success = `ssh_rc=0` and last line `## end`; write host start/end UTC into `xp1_rc.txt`; print the rc only for a directory created by this run |
| 12 | `XP1_APPROVAL_PACKET.md` §2 row 12 | note that the kernel name `procnto-smp-instr` is already evidenced (pid 1 in the earlier `pidin ar`) and that `/proc/boot` may not list the kernel; instrumentation remains a CI-1 question |
| 13 | `XP1_APPROVAL_PACKET.md` §4 | add the boot-time inference for `/tmp` persistence (compare with `Dec 09 17:28:17 UTC 2026` and the presence of `/tmp/timefence-diag`) and say plainly that persistence is not otherwise established |

## D. Dependencies for the next operation

| Next operation | Must be established first |
|---|---|
| XP-1 | corrections 9-13 in the approved text; host record of `ssh`/`timeout` provenance; the owner's confirmation that only `timefence-qnx` runs on port 2222 (XP-1b, a separate host-side approval, if the owner wants proof) |
| AR-1-min | XP-1 output reviewed (login, `/tmp` space, `/tmp/tf-blocker` contents, tools); corrections 1, 2, 5, 6, 8 done; revised packet with new hashes; environment cleared of the override variables |
| AR-3 R1 | AR-1-min `DEPLOY OK` for the corrected files; XP-1 shows `on`, `grep`, `sleep`, no probe/TimeFence process; corrections 3, 4 done; a unique label |

Each is a separate approval. None of AR-3 R2-R4, CI-1, CI-2 is requested or recommended here.

## E. Native hardware (see `NATIVE_HARDWARE_READINESS.md`)

Confirmed: the laptop is not a validated QNX board; the generic x86_64 BSP build 836 is documented against SDP 8.0.6; the guest runs 8.0.0 (a confound); nothing native has been run. **UNKNOWN:** board model, availability, access window, OS version choice, NIC/ssh path, image and licence plan, ability to run all three frozen scenarios natively. Owner questions N1-N6 in that file. No claim of native acceptance is supportable by 2026-12-15 14:00 ET on current evidence.

## F. Integrity

See `INTEGRITY_REPORT.md` in this directory: counts, hashes, git status before and after, and the statement that no target operation occurred.

## G. Final status

TimeFence remains:

**NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

**NO TARGET EXECUTION WAS PERFORMED. NO APPROVAL WAS GRANTED BY THIS AUDIT.**
