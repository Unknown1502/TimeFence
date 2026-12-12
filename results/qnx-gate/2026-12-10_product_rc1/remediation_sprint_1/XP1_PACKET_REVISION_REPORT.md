# XP1_PACKET_REVISION_REPORT (Phase 4)

Written for: the TimeFence owner / engineering lead.

Status: NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS. XP-1 was **not executed**; the revised packet is `packets/XP1_APPROVAL_PACKET.md` (revision 2). The earlier `decision_review/XP1_APPROVAL_PACKET.md` is unchanged.

## 1. Requested corrections and what was done

| Requested | Done | Where verified |
|---|---|---|
| Row 9 must not claim `ls -ld` shows files inside the directory | Corrected. `ls -ld` shows only the directory entry. The script prints an explicit `tf-blocker ABSENT` / `EXISTS` / `SYMLINK` marker and, only when the path is a directory, `ls -la /tmp/tf-blocker` | `scripts/xp1_run.sh` remote script lines for `## tf-blocker`; tests H1 (dry-run content, including "no ls -ld claim for files inside the dir") |
| Add `grep chmod ls openssl` to the utility inventory | Added to the `## utilities` loop; an `## openssl self-test` line prints the SHA-256 of `x\n` (`87428fc5…25c7`), and a new `## flag checks` line tests `ls -A` and `wc -l`, the two option forms AR-1-min's guest steps use | `xp1_run.sh`; tests H2, F (evidence variants `noopenssl`, `nolsA`, `nowc`) |
| Success = ssh rc 0 AND final line `## end` | Implemented and tested: otherwise `XP-1 INCOMPLETE`, exit 1, nothing retried | tests H4 (success), H6 (rc 0 without `## end`), H7+ (rc 255) |
| Document the limited `/tmp` persistence inference | Section 6 of the packet: files in `/tmp` survived between sessions within one boot (community diagnostic wrote `/tmp/timefence-diag` after the last recorded boot). Nothing shows survival across a reboot; `df -h /tmp` is the first hint. AR-1-min requires BootTime to match | packet section 6 |
| Distinguish kernel name from actual tracing capability | Section 6: `procnto-smp-instr` is a name; file listings show files only; whether tracing works is CI-1's question and is not answered or attempted by XP-1 | packet section 6 |
| Record which `ssh` and `timeout` the shell resolves; inspect ssh config without reading private keys | Done on the host without any connection: `/usr/bin/ssh` (OpenSSH_10.0p2), `/usr/bin/scp`, `/usr/bin/timeout` (GNU coreutils 8.32); `type -a` shows Git's first and Windows OpenSSH later in PATH; `timeout` also resolves to the Windows pause utility outside Git Bash. The config text was read with the key-path line redacted; the private key file was never opened. Scripts pin the absolute paths and the config and `known_hosts` sha256 values | packet section 3; `SPRINT_PLAN.md` |
| Port 2222 / recovery-clone ambiguity as an OWNER CONFIRMATION REQUIRED blocker | Recorded in packet section 5. **Not resolved**: `known_hosts` has one entry and a clone normally has the same host key; the pins prove only the host-side inputs. A running-VM check on the host (`VBoxManage list runningvms`) is a separate action and was not made | packet section 5 |
| Do not execute XP-1 | Not executed. The only run was `xp1_run.sh --dry-run`, which prints the plan and calls nothing | `logs/xp1_dry_run.txt` |

## 2. Changes beyond the list

* A runner (`scripts/xp1_run.sh`) replaces the inline command: dry-run by default, `--execute` needs `XP1_APPROVED=XP-1` and a new evidence directory, `XP1_*`/`AR1_*`/`TF_GUEST` environment variables are refused, the identity block is the same as in the AR-1-min script (a test compares them), one `ssh -T … < /dev/null` with a 90 s host timeout.
* Five evidence files: `xp1_output.txt`, `xp1_stderr.txt`, `xp1_rc.txt`, `xp1_host.txt` (times, pins, ssh version, remote-script hash), `SHA256SUMS`.

## 3. Context change that affects this packet

Records written outside this sprint at 13:06–13:25 on 2026-12-11 show that the guest was already deployed to (`/tmp/tf-blocker` exists with two files). The AR-1-min v2 verifier demands `tf-blocker ABSENT` in the XP-1 record, so a fresh XP-1 would now make `deploy_ar1_min_v2.sh --execute` stop. The packet says so (section 0a). Whether XP-1 is still wanted is the owner's decision.

## 4. Unverified

* That QNX 8.0 accepts every command in the remote script (`pidin syspage=qtime` and `=cpuinfo` section names are unverified; a wrong name prints an error and the script continues).
* `openssl dgst -sha256`, `ls -A`, `wc -l` behaviour on the guest: this is exactly what XP-1 would test.
* Which VM answers on port 2222.
* No independent external audit of the revised packet.

## 5. Evidence

`logs/deploy_v2_tests_wsl_bash.out` (266 checks, 0 failed, 1 skipped), `logs/deploy_v2_tests_gitbash.out` (see `REGRESSION_REPORT.md`), `tests/test_deploy_ar1_min_v2.sh` sections F and H.
