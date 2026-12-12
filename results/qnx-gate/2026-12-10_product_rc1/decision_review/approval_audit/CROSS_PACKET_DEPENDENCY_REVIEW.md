# CROSS_PACKET_DEPENDENCY_REVIEW: XP-1, AR-1-min, AR-3 R1

Written for: the TimeFence owner / engineering lead.

Nothing was executed. No approval is granted by this review. Status: **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

## 1. The proposed order, evaluated

Proposed: XP-1 → AR-1-min → AR-3 R1. The order is sound in principle (read-only first, then a two-file copy, then the lowest-risk probe). **As the packets stand it cannot be executed to a useful end**, because R1 depends on a file (`probe_remote.sh`) with a verified defect and AR-1-min pins that file's hash. The corrected order is:

1. **XP-1** (with conditions C-X1 to C-X5 in `XP1_PACKET_AUDIT.md`).
2. **Host-side repair, no approval needed to write, none given to run on a target:** correct `probe_remote.sh` (`AR3_R1_PACKET_AUDIT.md` F-1), host-test it against the real `pidin ar` layout, rehash, revise the AR-1-min packet and script pins, and fix the `$BR` defect in the R1 command.
3. **AR-1-min** (revised packet; owner approval).
4. **AR-3 R1** (revised packet; owner approval).

Steps 3 and 4 are not requestable until step 2 is done. Step 1 may be requested now (with its conditions), because it is independent of the defect.

## 2. Facts each step must establish before the next

| Before… | The previous step must establish | Established today? |
|---|---|---|
| **AR-1-min** (after XP-1) | (a) the ssh session reaches `timefence-qnx` as root (row 2) and is the intended VM (not the recovery clone on the same port) | login as root evidenced on 2026-12-10 09:16Z; **current** state UNKNOWN; VM identity UNKNOWN |
| | (b) `/tmp` is writable and has room; filesystem type | writable: evidenced (earlier deployments and the community diagnostic wrote under `/tmp`); space: UNKNOWN until `df` |
| | (c) `/tmp/tf-blocker` and the two target file names do not already exist | UNKNOWN; **XP-1 as written cannot show it** (row 9 lists the directory entry only; condition C-X1) |
| | (d) the tools the deploy commands use exist: `mkdir`, `chmod`, `cksum`, `ls`, `[` | `mkdir` is in XP-1's list; `chmod`, `ls` are not (C-X2); `cksum` is |
| | (e) the guest has not rebooted unexpectedly or been replaced | last recorded boot `Dec 09 17:28:17 UTC 2026`; XP-1 row 4 compares |
| | (f) no probe/TimeFence process is running | XP-1 row 5/6 |
| **AR-3 R1** (after AR-1-min) | (a) both files present with exact sha256/cksum, mode 755, in `/tmp/tf-blocker` | AR-1-min establishes it, but only by 32-bit `cksum` unless revised (AR1-7) |
| | (b) the deployed `probe_remote.sh` is the **corrected** file | not true of the pinned `c8b7f6cf…` |
| | (c) `on` exists and accepts `-p 55`; `grep`, `sleep`, `pidin ar` layout, `touch`, `rm` exist | `on`, `sleep`, `grep`, `pidin ar` evidenced by the earlier community run; `touch`/`rm` in XP-1's list; whether the priority-55 request itself succeeded is **not observable** in that run (the watchdog's stderr goes to /dev/null) |
| | (d) the guest is idle of other probes and TimeFence | the wrapper checks it, but its check is defective (F-1) |
| | (e) the ELF loads (`libc.so.6`, `libgcc_s.so.1`) | **not established by any step before R1** (AR-1-min executes nothing) |
| | (f) `sshd` stays responsive | idle row: yes by design; spin rows: unverified (XP-1 shows the priorities) |

## 3. Dependencies that are currently assumed and not verified

| # | Assumption | Where it lives | Status |
|---|---|---|---|
| 1 | The guest is up, reachable on `127.0.0.1:2222`, the same instance as on 2026-12-10 | all three packets | UNKNOWN (no contact allowed) |
| 2 | Port 2222 is `timefence-qnx`, not the recovery clone | all | UNKNOWN; same port, probably same host key |
| 3 | Windows OpenSSH under Git Bash with `timeout` and MSYS argument handling works | AR-1-min, R1 (and XP-1's `timeout 90`) | UNKNOWN; first use |
| 4 | GNU `timeout` terminates a native Windows child | all | UNKNOWN |
| 5 | Guest `cksum` is the POSIX CRC and matches the host's | AR-1-min | UNKNOWN (fail-closed) |
| 6 | `pidin syspage=qtime` / `cpuinfo` are valid sections | XP-1 rows 7-8 | UNKNOWN; harmless |
| 7 | `df -h` works on QNX | XP-1 row 11 | UNKNOWN; harmless |
| 8 | `/tmp` survives a reboot | none depend on it for safety; the CI-0/AR packets mention it | UNKNOWN; XP-1 can show it only partially (boot time versus the existence of `/tmp/timefence-diag`) |
| 9 | `probe_remote.sh` stale check works | R1 | **FALSE by the evidence** (F-1) |
| 10 | The kernel supports event tracing | CI-1/CI-2 only | UNKNOWN; not part of this approval request |
| 11 | The environment variable set in the user's shell contains none of `AR1_SHA_*`, `AR1_PROBE_REMOTE_DIR`, `TF_GUEST` | AR-1-min | UNKNOWN (AR1-2) |

## 4. Failure propagation (what blocks what)

| If… | Then |
|---|---|
| XP-1 ends with `ssh_rc` ≠ 0, or the `## end` line is missing | stop; no later step is requested until the cause is understood. A host-key mismatch is a result, not an obstacle to bypass. |
| XP-1 shows `/tmp/tf-blocker` already contains either target file | AR-1-min will refuse (by design); decide cleanup first (a separate approval) |
| XP-1 shows `on` or `grep` missing, or a TimeFence/probe process present | R1 must not be requested |
| XP-1 shows boot time changed since `Dec 09 17:28:17 UTC` | guest was restarted; note it; `/tmp` contents tell about persistence |
| AR-1-min ends other than `DEPLOY OK` | stop; no retry (script refuses a second run anyway); R1 blocked |
| AR-1-min `DEPLOY OK` | R1 may be requested, nothing else follows automatically |
| R1 ends with any anomaly | stop; R2-R4 stay unrequested |

## 5. Approval boundaries

| Operation | Separate approval boundary? | Evidence |
|---|---|---|
| XP-1 | **Yes.** Its packet names its own phrase and excludes AR-1-min, AR-3, CI-1, CI-2, XP-1b. | `XP1_APPROVAL_PACKET.md` §6 |
| AR-1-min | **Yes.** `deploy_ar1_min.sh` needs `AR1_APPROVED=AR-1` and a new evidence directory; approving XP-1 gives no token. Weakness: the token is a static literal (`AR1_MIN_PACKET_AUDIT.md` check 10). | script lines 85-88 |
| AR-3 R1 | **Procedural only.** `run_one.sh` has **no** approval gate and no check that AR-1-min ran. Anyone with the AR-1 deployment in place and shell access could start R1, or any other row, with no token. The separation relies on the operator (CI-0 finding R4, restated by the packet). | `run_one.sh` (read in full) |
| R2-R4, CI-1, CI-2 | **Out of this request.** R2-R4 are prepared packets; CI-1 prepared; CI-2 blocked; none is approved or recommended here. | `CI_APPROVAL_MATRIX.md` |

**Do not treat approval of one packet as authorisation for another.** In particular, an approval phrase for AR-1-min does not create an `AR1_APPROVED` shell variable for any later step, and approval of R1 does not cover its sibling rows even though they share a wrapper and a directory.

## 6. Residual risk if the order is followed after the corrections

Low for the guest (a 60 kB file copy and a seconds-long timer probe that touches only its own threads). The main remaining uncertainty is host tooling behaviour (items 3 and 4 above), which can fail only in a way that stops or hangs the host-side shell, and the first-run unknowns of the ELF.
