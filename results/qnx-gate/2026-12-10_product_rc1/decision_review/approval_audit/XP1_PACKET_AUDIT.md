# XP1_PACKET_AUDIT: audit of the XP-1 read-only guest environment packet

Written for: the TimeFence owner / engineering lead.

**Verdict: APPROVAL-READY WITH CONDITIONS.** (Conditions C-X1 to C-X5, section 5. None is a safety defect in the commands; they are precision and evidence-quality defects.)

Nothing was executed. No ssh, scp or guest contact occurred in this audit. Status stays **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** This audit grants no approval.

## 1. Authoritative version

| Item | Value |
|---|---|
| Packet | `decision_review/XP1_APPROVAL_PACKET.md`, sha256 `f828fc09c5874cf31a41df9cf5ddf9667e669b9c7869d7969a258f86c99ffd01` (matches the listing in `decision_review/INTEGRITY_REPORT.md`) |
| Other versions | None found. XP-1 appears only in this packet and in references from `FINAL_DECISION.md`, `CI_APPROVAL_MATRIX.md`, `ROOT_CAUSE_DISCRIMINATION_PLAN.md`. The older `blocker_resolution/APPROVAL_REQUESTS.md` and `codelab_investigation` documents do not define an "XP-1". |
| Why authoritative | It is the only file defining the command block; the later documents cite it. |

## 2. Destination, identity, transport (from `C:/tf-qnx/keys/ssh_config`, read as text; the private key was not opened)

| Item | Value |
|---|---|
| Alias | `tf-qnx` → `HostName 127.0.0.1`, `Port 2222` (VirtualBox NAT forward) |
| User | `root` |
| Auth | key only: `IdentityFile C:/tf-qnx/keys/tf_ed25519`, `IdentitiesOnly yes`, `BatchMode yes` |
| Host key | `StrictHostKeyChecking yes`, `UserKnownHostsFile C:/tf-qnx/keys/known_hosts` with exactly one entry `[127.0.0.1]:2222 ssh-ed25519` |
| Crypto | `Ciphers aes128-ctr`, `MACs hmac-sha2-256` |
| Timeouts | config `ConnectTimeout 10`; the command line `-o ConnectTimeout=15` overrides it (command line wins); host `timeout 90` bounds the whole session. No `ServerAliveInterval`: a hung established session is bounded only by `timeout 90`. |

**The destination identifies a TCP port, not a machine.** `127.0.0.1:2222` is whatever VirtualBox forwards there. The recovery clone `timefence-qnx-diag-recovery-20261210` uses the same port (project memory; `preflight/vm_recovery_clone_showvminfo.txt`) and, being a clone, most likely the same host key, so `StrictHostKeyChecking` would not distinguish it. Whether only `timefence-qnx` is running is **UNKNOWN** (no `VBoxManage list runningvms` was run; this audit does not contact VirtualBox). The packet's optional XP-1b is the host-side check.

## 3. Command-by-command table

Exact count: the remote script contains **14 inspection commands** (rows below), 15 `echo` marker statements (14 section headers plus `## end`) and, inside row 13, 20 iterations of the shell builtin `command -v`. The "14" in the packet counts the inspection commands only; that is accurate.

| # | Exact command (as in the packet) | Purpose | Side effects | Risk | Verdict |
|---|---|---|---|---|---|
| 1 | `uname -a` | OS version / arch | none. Earlier guest evidence of the output: `QNX timefence-qnx 8.0.0 2026/10/30-09:10:05EDT x86pc x86_64` (`community_timer_diagnostic_*/runs/busy_rep1/busy_rep1.identity.txt`) | none | OK |
| 2 | `id` | login identity | none. Earlier evidence: `uid=0(root)` | none | OK |
| 3 | `date` | guest clock for correlation | none (read only; does not set the clock) | none | OK |
| 4 | `pidin info` | CPU count, memory, boot time | none; read from procnto. Earlier evidence shows 1 processor, BootTime `Dec 09 17:28:17 UTC 2026` | none | OK |
| 5 | `pidin` | process/thread table with priorities | none; reads process manager state | none | OK |
| 6 | `pidin ar` | `pidin` in "arguments" mode: argv of every process | none. **Discloses the command line of every process** (earlier guest output shows none containing credentials: `procs_before.txt`) | low (information) | OK, see C-X5 |
| 7 | `pidin syspage=qtime 2>&1` | timer parameters from the system page | none expected; **section name `qtime` is not verified anywhere in the repository** (a grep of the repo for `syspage` found no use outside the packet). A wrong name prints an error. | none | OK; result UNKNOWN until run |
| 8 | `pidin syspage=cpuinfo 2>&1` | CPU model/flags | as row 7; `cpuinfo` section name **UNKNOWN** | none | OK; result UNKNOWN |
| 9 | `ls -ld /dev/timefence /tmp/tf-blocker 2>&1` | does the governor node / the AR-1 target exist | `stat` only. **Two precision defects:** (a) on a directory `ls -d` shows the directory entry only, **not its contents**, so it cannot tell whether `timer_probe2` / `probe_remote.sh` already exist inside `/tmp/tf-blocker`, which is exactly what makes AR-1-min refuse (`AR1_TARGET_EXISTS` tests the two files). The packet's decision table (section 4, row 3) claims this row predicts that refusal; it does not. (b) if `/dev/timefence` is a live resource-manager node, `stat` is a connect message to that process (read-only, but IPC to the governor; the packet says nothing opens the device, which holds only because `ls -d` does not open) | low | OK to run; **text must be corrected** (C-X1) |
| 10 | `ls -la /tmp 2>&1` | existing files in /tmp | none | none | OK |
| 11 | `df -h /tmp /dev/shmem 2>&1` | free space, mount type | none (statvfs). `-h` support on QNX `df` is **UNKNOWN**; an unsupported flag prints usage, nothing else happens | none | OK |
| 12 | `ls -l /proc/boot 2>&1` | boot image contents, "is the kernel `procnto-smp-instr`" | none. **Weak for its stated purpose:** `/proc/boot` lists files in the boot image, and it is **UNKNOWN** whether the kernel executable itself appears there. The kernel name is already visible in row 5/6: guest output from 2026-12-10 shows pid 1 as `procnto-smp-instr -mr -d 0777 -u 0777` (`procs_before.txt`). Name ≠ proven tracing capability; only CI-1 answers that. | none | OK, but low value |
| 13 | `for c in id uname date cksum sha256sum wc head sed awk cat cp rm mkdir touch sleep tr on pidin sh ksh; do command -v $c >/dev/null 2>&1 && echo "present $c" \|\| echo "MISSING $c"; done` | which utilities exist | none: `command -v` only resolves names, it executes nothing. **Incomplete for its consumers:** `probe_remote.sh` also uses `grep`; AR-1-min's remote commands use `chmod` and `ls`; the previous guest deployment verified files with `openssl dgst -sha256` (`scripts/windows/deploy_qnx.ps1:64`, `deploy.log`). None of `grep chmod ls openssl` is in the list. (`grep` and `chmod` are evidenced by earlier runs, so this is completeness, not a gap in safety.) | none | OK; extend list (C-X2) |
| 14 | `ls -l /system/bin/tracelogger /system/lib/libtracelog.so.1 /bin/tracelogger /usr/sbin/tracelogger /proc/boot/tracelogger 2>&1` | whether the tracer exists | none; the tracer is not started | none | OK |

**Read-only conclusion:** no command writes a file, starts a program (other than the listed read-only utilities), signals a process, changes priority, mounts, loads a module or alters kernel or configuration state. The only guest-side effects are those of the ssh login itself (an `sshd-session` and a `sh -c` process; login-record writes **UNKNOWN**; shell start-up files for a non-interactive `sh -c` **UNKNOWN**, but the same mechanism ran in earlier approved sessions with no recorded side effects).

## 4. Other audit points

| Point | Finding |
|---|---|
| Side-effect scripts | The remote script invokes no script of ours and no file under `/tmp`. `command -v` does not execute its operands. |
| SSH/connection failure | Connection refused / timeout → `ssh` exits 255, `ssh_rc=255` is written, stderr is in `xp1_stderr.txt`. Host-key mismatch → exit 255 with the message in stderr; nothing is sent. The packet's stop rule (`ssh_rc` ≠ 0, no retry) is adequate. |
| Partial / interrupted session | If the session breaks, `xp1_readonly.txt` is truncated. **The packet does not define the end marker as a success condition.** The script prints `## end` last; completeness must require both `ssh_rc=0` and `## end` as the last line (C-X3). `timeout 90` returns 124 when it fires. **Whether GNU `timeout` really terminates a native Windows `ssh.exe` under Git Bash is UNKNOWN** (the proposed PATH prefix makes `ssh` a native binary). |
| Evidence paths | `results/qnx-gate/${TS}_xp1_env/` containing `xp1_readonly.txt`, `xp1_stderr.txt`, `xp1_rc.txt`, `SHA256SUMS`. `TS` is host UTC at the moment of execution. |
| Stale / pre-existing evidence | The directory is new (`[ ! -e "$D" ] && mkdir`). Output is attributable by: the directory timestamp, the guest `date` (row 3), the guest boot time (row 4), and `SHA256SUMS`. **Edge defect:** the block is `[ ! -e "$D" ] && mkdir "$D" && ( … ) ; ( cd "$D" && sha256sum … ); cat "$D/xp1_rc.txt"`. If `$D` already existed, the first part is skipped but the last two statements still run and would print a **previous** run's `xp1_rc.txt`. Probability is negligible (second-resolution timestamp, new directory per run), but the output would then look valid. Add a host start/end timestamp to `xp1_rc.txt` (C-X3). |
| Secrets in logs | No key material is requested or printed. `pidin ar` and `ls -la /tmp` expose process command lines and file names; nothing sensitive was present in the earlier guest `pidin ar` output (25 processes, no credentials in arguments). Risk is nil to low. The ssh stderr file contains only ssh diagnostics (no `-v`). Review the output before it is shared outside the project. |
| `/tmp` persistence | **Not established by XP-1.** A listing and `df` show what exists and the filesystem, not whether it survives a reboot. One partial inference exists: row 4 prints the boot time. The last recorded boot time is `Dec 09 17:28:17 UTC 2026`. If the new boot time differs **and** `/tmp/timefence-diag` (used by the 2026-12-10 ~09:15-09:19Z diagnostic runs) is still listed, `/tmp` survived a reboot; if the boot time is unchanged there is no information. |
| Guest tool availability | Partly (row 13, needs extension, C-X2). |
| Kernel instrumentation | **Not established.** Row 5/6 shows the kernel binary name (already known: `procnto-smp-instr`); row 12 is weak. Whether event tracing works is answered only by CI-1, which is not requested. |
| Without changing the guest | Yes, with the caveats about the ssh session itself. |

## 5. Conditions for approval (the owner should require these in the approved text)

| # | Condition |
|---|---|
| C-X1 | Replace row 9 by two read-only commands, `ls -ld /dev/timefence 2>&1` and `ls -la /tmp/tf-blocker 2>&1`, so the packet can tell whether AR-1-min will refuse. This makes **15** inspection commands; the approval must name the final count. Alternatively delete the claim in `XP1_APPROVAL_PACKET.md` section 4 row 3 (then AR-1-min's own refusal remains the safeguard). |
| C-X2 | Extend row 13's list with `grep chmod ls openssl` (consumers: `probe_remote.sh`, AR-1-min step 3, the earlier guest sha256 check). |
| C-X3 | Define success as `ssh_rc=0` **and** last line `## end` in `xp1_readonly.txt`; add host start/end UTC to `xp1_rc.txt`; have the command print the rc only when the directory was created by this run. |
| C-X4 | Record before running (host side, no guest contact): the output of `command -v ssh timeout` and `ssh -V` in the shell actually used, and confirm that only `timefence-qnx` is running (XP-1b). The packet's own finding A1 is that the ssh binary differs between shells. |
| C-X5 | Treat the output as internal: review it before sharing (process command lines). |

Also noted, not a condition: `pidin syspage=qtime` and `=cpuinfo` section names are UNKNOWN; an error line is an acceptable outcome and must not be read as a failure of XP-1.

## 6. Verification performed in this audit

| What | Result |
|---|---|
| Read the packet, the ssh config, the host-key file's fields, earlier guest outputs (`procs_before.txt`, `identity.txt`) | done; read only |
| Executed anything on the guest, or any command from the packet | **no** |
| Syntax-checked the command block | **not repeated** here (the packet states it was checked with `bash -n`; not re-verified) |

## 7. What XP-1 approval would not authorise

AR-1-min, any AR-3 row, CI-1, CI-2, XP-1b, XP-2, starting `timefenced` or `tracelogger`, any retry after a failure.
