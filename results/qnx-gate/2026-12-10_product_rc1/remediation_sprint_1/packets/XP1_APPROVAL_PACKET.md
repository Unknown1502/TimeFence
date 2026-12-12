# XP1_APPROVAL_PACKET (revision 2): read-only guest environment record

Written for: the TimeFence owner / engineering lead.

**Status: NOT APPROVED. Nothing here has been executed.** This packet requests nothing by itself. It describes one future action that would need your separate, explicit approval ("approve XP-1"); no such approval exists. The earlier packet `decision_review/XP1_APPROVAL_PACKET.md` is kept unchanged as history.

## 0a. Context change after drafting (read before approving)

Activity **outside this sprint** (evidence directories `approved_ar1_*` and `approved_ar3_cpu_xproc_*` under `results/qnx-gate/2026-12-10_product_rc1/`, 13:06–13:25 on 2026-12-11; none created by this work) records that the guest was reached, `/tmp/tf-blocker` was created with `timer_probe2` and a `probe_remote.sh` via the older script `blocker_resolution/ar1_minimal/deploy_ar1_min.sh`, the guest wrapper was later replaced by sha256 `0c21d874…7b64`, and `timer_probe2 --probe cpu-xproc --load spin` ran. This sprint did not do or verify any of it. Consequences for XP-1: the check "`tf-blocker ABSENT`" that the AR-1-min v2 verifier demands can no longer be produced, so an XP-1 record taken now would be informational only and would make `deploy_ar1_min_v2.sh --execute` stop (exit 13). Whether XP-1 is still wanted is an owner decision; the packet is kept accurate for the case that it is.

## 0. Revision record

| Item | Revision 1 (`decision_review/XP1_APPROVAL_PACKET.md`) | Revision 2 (this file) |
|---|---|---|
| Row 9 | claimed `ls -ld /dev/timefence /tmp/tf-blocker` shows whether AR-1-min's target "already exists" and what is inside | **corrected**: `ls -ld` shows only the directory entry itself, never its contents. The script prints an explicit `tf-blocker ABSENT / EXISTS / SYMLINK` marker and, only when the directory exists, `ls -la /tmp/tf-blocker` |
| Utility inventory | `id uname date cksum sha256sum wc head sed awk cat cp rm mkdir touch sleep tr on pidin sh ksh` | **adds `grep chmod ls openssl`** (AR-1-min's guest steps need `openssl`, `chmod`, `ls`, `wc`) and an `openssl` self-test: `echo x \| openssl dgst -sha256`, which must print the known SHA-256 of "x\n" (`87428fc5…25c7`), so the output format the AR-1-min parser expects is verified, not assumed |
| Success criterion | `ssh_rc` only | **`ssh` exit code 0 AND the last non-empty output line is exactly `## end`** (a truncated session can exit 0) |
| ssh / timeout | prefixed `PATH="/c/WINDOWS/System32/OpenSSH:$PATH"` (Windows OpenSSH) | **pinned absolute `/usr/bin/ssh`, `/usr/bin/timeout`** (Git Bash), recorded below. The approved community diagnostic used a bare `ssh` from Git Bash, which resolves to the same file |
| Target identity | alias only | **pinned** (alias, host, port, user, sha256 of `ssh_config` and `known_hosts`); environment overrides refused; ambiguity about port 2222 recorded as an owner-confirmation item (section 5) |
| Command | pasted inline, unexecuted | **`scripts/xp1_run.sh`** (dry-run by default; `--execute` needs `XP1_APPROVED=XP-1` and a new evidence directory), tested on the host |
| Flag checks | none | `## flag checks` prints `ls -A OK` / `wc -l OK` (needed by AR-1-min's `ls -A` and `wc -l` steps) |
| Evidence | three files | five files incl. a host provenance record and SHA256SUMS |
| Persistence / tracing wording | none | section 6 (what the output can and cannot show) |

Test references (host-only, fakes, no guest): `tests/test_deploy_ar1_min_v2.sh` sections H1–H9 (XP-1 runner: dry-run content, no write command in the remote script, approval gate, `## end` rule, evidence accepted by the AR-1-min verifier, INCOMPLETE on rc 255 or missing `## end`); logs `logs/deploy_v2_tests_wsl_bash.out`, `logs/deploy_v2_tests_gitbash.out`. The remote script's syntax is the only thing a host cannot check: **it has never run on QNX**.

## 1. Purpose

Record, in one read-only ssh session: QNX build and architecture (`uname -a`, `pidin info`), login identity (`id`), process table and priorities (`pidin`, `pidin ar`, including the exact `pidin ar` layout the wrapper parses), timer facts (`pidin syspage=qtime`, `=cpuinfo`; section names unverified), whether `/dev/timefence` and `/tmp/tf-blocker` exist, free space and the type of `/tmp` (`df -h`), the boot image listing, the utility inventory, the openssl self-test, and whether `tracelogger` files exist. It tests no hypothesis about S1/S2.

## 2. Exact command (copy and paste; run only after approval)

```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
RS=results/qnx-gate/2026-12-10_product_rc1/remediation_sprint_1
bash $RS/scripts/xp1_run.sh --dry-run
TS=$(date -u +%Y%m%d_%H%M%S)
XP1_APPROVED=XP-1 bash $RS/scripts/xp1_run.sh --execute --evidence-dir results/qnx-gate/${TS}_xp1_env
```

The first line after `RS=` is a host-only dry run (prints the exact ssh command and the remote script; calls nothing). The last line is the only one that contacts the guest; the `XP1_APPROVED=XP-1` prefix is there because the script refuses to run without it, and it must be typed only after the separate approval. The remote script is read from `xp1_run.sh` (and printed by `--dry-run`); it is exactly:

```
echo "## uname"; uname -a
echo "## id"; id
echo "## date"; date
echo "## pidin info"; pidin info
echo "## pidin"; pidin
echo "## pidin ar"; pidin ar
echo "## syspage qtime"; pidin syspage=qtime 2>&1
echo "## syspage cpuinfo"; pidin syspage=cpuinfo 2>&1
echo "## dev/timefence"; if [ -e /dev/timefence ]; then echo "dev/timefence PRESENT"; ls -ld /dev/timefence 2>&1; else echo "dev/timefence ABSENT"; fi
echo "## tf-blocker"; if [ -L /tmp/tf-blocker ]; then echo "tf-blocker SYMLINK"; ls -ld /tmp/tf-blocker 2>&1; elif [ -e /tmp/tf-blocker ]; then echo "tf-blocker EXISTS"; ls -la /tmp/tf-blocker 2>&1; else echo "tf-blocker ABSENT"; fi
echo "## ls /tmp"; ls -la /tmp 2>&1
echo "## df"; df -h /tmp /dev/shmem 2>&1
echo "## proc/boot"; ls -l /proc/boot 2>&1
echo "## utilities"; for c in id uname date cksum sha256sum wc head sed awk cat cp rm mkdir touch sleep tr on pidin sh ksh grep chmod ls openssl; do command -v $c >/dev/null 2>&1 && echo "present $c" || echo "MISSING $c"; done
echo "## openssl self-test"; echo x | openssl dgst -sha256 2>&1
echo "## flag checks"; ls -A /tmp > /dev/null 2>&1 && echo "ls -A OK" || echo "ls -A UNSUPPORTED"; [ "$(echo x | wc -l | tr -d " ")" = 1 ] && echo "wc -l OK" || echo "wc -l UNEXPECTED"
echo "## tracelogger"; ls -l /system/bin/tracelogger /system/lib/libtracelog.so.1 /bin/tracelogger /usr/sbin/tracelogger /proc/boot/tracelogger 2>&1
echo "## end"
```

The `## flag checks` line tests the two option forms AR-1-min's guest steps rely on (`ls -A`, `wc -l`); it only lists `/tmp` to `/dev/null` and counts one line of piped text. AR-1-min refuses unless XP-1 printed `ls -A OK` and `wc -l OK`.

`rm` and `mkdir` appear only as *names* in the utility inventory (`command -v` looks them up; nothing is run). The runner passes the script as one argument with `-T` (no pty), `< /dev/null`, and the pinned options below; host timeout 90 s.

## 3. Target (pinned; not configurable)

| Item | Value |
|---|---|
| alias / host / port / user | `tf-qnx` → `127.0.0.1` : `2222`, `root` (passed as explicit `-o HostName= -o Port= -o User=`) |
| ssh config | `C:/tf-qnx/keys/ssh_config`, sha256 `fa89bf7a…4959` (checked before use) |
| known_hosts | `C:/tf-qnx/keys/known_hosts`, one entry `[127.0.0.1]:2222 ssh-ed25519`, fingerprint `SHA256:2SfGy6rm9mHxk0QHugzvsPsdB9aR1IYE7dTweZBaEA4`, file sha256 `7ab4afbc…a1c9`; `StrictHostKeyChecking=yes` |
| host key file | private key `C:/tf-qnx/keys/tf_ed25519` is named by the config; **never opened** by this work or by the tests |
| binaries | `/usr/bin/ssh` (OpenSSH_10.0p2, OpenSSL 3.2.4), `/usr/bin/timeout` (GNU coreutils 8.32), absolute paths |
| refused | any `XP1_*` (except `XP1_APPROVED`), `AR1_*`, `TF_GUEST` environment variable |

### Provenance of `ssh` and `timeout` (recorded locally, no connection made; Git Bash, 2026-12-11)

`command -v ssh scp timeout` → `/usr/bin/ssh`, `/usr/bin/scp`, `/usr/bin/timeout`. `type -a ssh` lists `/usr/bin/ssh`, `/bin/ssh`, `/usr/bin/ssh` and `/c/WINDOWS/System32/OpenSSH/ssh` (in PATH order: Git's first). `type -a timeout` additionally lists `/c/WINDOWS/system32/timeout`, the Windows pause utility, which would shadow GNU `timeout` in cmd/PowerShell; it does not in Git Bash. `ssh -V`: `OpenSSH_10.0p2, OpenSSL 3.2.4 11 Feb 2025`; `/usr/bin/ssh` sha256 `42869576…2539`, `/usr/bin/scp` `83b092f1…a14b`, `/usr/bin/timeout` `01da440d…41d1` (informational; the scripts pin paths, not binary hashes). ssh config content (key path line omitted): `Host tf-qnx`, `HostName 127.0.0.1`, `Port 2222`, `User root`, `IdentitiesOnly yes`, `BatchMode yes`, `UserKnownHostsFile C:/tf-qnx/keys/known_hosts`, `StrictHostKeyChecking yes`, `ConnectTimeout 10`, `Ciphers aes128-ctr`, `MACs hmac-sha2-256`.

## 4. Preconditions and effects

Preconditions: the owner's approval; the guest `timefence-qnx` running and reachable on 127.0.0.1:2222 (**not verified; a TCP check is itself a target contact and was not made by this work**); the owner confirmation in section 5. Effects: one ssh login (an `sshd` session and its shell; login records such as `utmp`/`wtmp`/`lastlog` if `sshd` writes them: **not checked**); every remote command is a read. Host side: a new directory with five files. Nothing is created, modified, deleted or started on the guest; no device is opened; nothing is run from `/tmp/tf-blocker`; `timefenced` and `tracelogger` are not started.

## 5. OWNER CONFIRMATION REQUIRED (target identity cannot be established from local files)

Port 2222 is the NAT forward of the original VM `timefence-qnx` and also of the recovery clone `timefence-qnx-diag-recovery-20261210` (both recorded in the earlier evidence). A clone normally carries the same ssh host key, so `known_hosts` (one entry for `[127.0.0.1]:2222`) cannot tell the two apart, and the pinned config and file hashes only prove the *host-side* identity inputs are unchanged. **Before approving, confirm which VM is currently running and forwarding port 2222.** The script does not resolve this; XP-1's own `uname -a` and `pidin info` lines record the guest's node name and boot time, which lets a later reader see which machine answered, but only after the fact. A host-side check of the running VMs (`VBoxManage list runningvms`) is a separate action ("XP-1b" in the earlier packet) and was not performed.

## 6. What the output can and cannot show

* **`/tmp` persistence.** The community diagnostic wrote `/tmp/timefence-diag` on 2026-12-10, after the last recorded boot (`Dec 09 17:28:17 UTC 2026`). That shows files in `/tmp` survive between sessions within one boot. Nothing in the evidence shows whether `/tmp` survives a reboot; `df -h /tmp` (device vs RAM-backed) is the first indication. AR-1-min therefore requires the guest's `uname -a` and BootTime to equal the XP-1 values and stops otherwise.
* **Kernel name vs tracing capability.** `pid 1` named `procnto-smp-instr` is a *name*: it suggests an instrumented kernel image, it does not show that tracing events can be collected. `ls -l /proc/boot` and the `tracelogger` file listing show files only; whether tracing works is CI-1's question, which XP-1 does not answer and does not attempt.
* **Syspage sections.** `qtime` and `cpuinfo` are unverified section names; a wrong name prints an error and the rest still runs.

## 7. Failure behaviour, evidence, exclusions

* Success = `ssh_rc=0` **and** last non-empty line of `xp1_output.txt` is `## end`; otherwise the runner prints `XP-1 INCOMPLETE`, exits 1, retries nothing, keeps the evidence.
* Evidence (new directory `results/qnx-gate/<TS>_xp1_env/`): `xp1_output.txt`, `xp1_stderr.txt`, `xp1_rc.txt`, `xp1_host.txt` (times, pinned identity, ssh version, remote-script hash), `SHA256SUMS`.
* Cleanup: none (nothing created on the guest).
* Not covered by this approval: AR-1-min, AR-3 R1–R4, CI-1, CI-2, XP-1b, XP-2, starting `timefenced`. Approving XP-1 does not approve any of them.
* Stop conditions: any nonzero ssh code (host-key mismatch, timeout), missing `## end`.

## 8. Approval

Required, separate, and not given: "approve XP-1". Until then no part of this packet may be run against the guest.
