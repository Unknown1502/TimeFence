# AR1_HARDENING_REPORT (Phase 2)

Written for: the TimeFence engineering lead and the owner who would approve AR-1-min.

Status: NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS. The hardened script was **not run against any guest**; ssh and scp were replaced by logging fakes in every test.

Script: `scripts/deploy_ar1_min_v2.sh`. The predecessor `blocker_resolution/ar1_minimal/deploy_ar1_min.sh` was not modified by this sprint (it was changed by someone else at 13:17:44; see `INTEGRITY_REPORT.md`).

## 1. Requirement → implementation → test

| Requirement | Implementation | Tests (`tests/test_deploy_ar1_min_v2.sh`) | Mutants that must die (`tests/mutation_deploy_ar1_min_v2.sh`) |
|---|---|---|---|
| Deploys only `timer_probe2` and `probe_remote.sh` to `/tmp/tf-blocker` | two `scp` calls to explicit destination file names; no wildcard; `c4_matrix` and `s11_apply` never referenced | B (exactly 4 recorded calls: ssh, scp, scp, ssh), G (extra file in the directory is a failure) | D41, D45, D46 |
| No env overrides `AR1_SHA_TIMER_PROBE2`, `AR1_SHA_PROBE_REMOTE`, `AR1_PROBE_REMOTE_DIR`, `TF_GUEST` | hashes, directories, alias, host, port, user are constants in one PINNED CONSTANTS block; any `AR1_*` except `AR1_APPROVED`, and `TF_GUEST`, abort with exit 12 **in both dry-run and execute** | D (each variable, both modes; `PATH` decoy `ssh`/`scp`/`timeout` ignored because paths are absolute; tampering with pins in a copy is detected) | D01–D03 |
| Explicit reviewed target identity | absolute `/usr/bin/ssh`, `/usr/bin/scp`, `/usr/bin/timeout`; `ssh_config` and `known_hosts` sha256 compared with pins (exit 15 on mismatch); known_hosts must hold exactly one entry; every call passes `-o HostName= Port= User= IdentitiesOnly=yes StrictHostKeyChecking=yes UserKnownHostsFile= BatchMode=yes ConnectTimeout=15 ServerAlive…` | A, D, I (the shipped script against the real local config and known_hosts, host-only, in Git Bash) | D04–D13 |
| Guest sha256 via `openssl dgst -sha256`, only if XP-1 verified openssl; stop safely without it | the XP-1 record must show `present openssl`, `present chmod`, `present ls`, `present wc`, the self-test hash of `x\n`, `ls -A OK`, `wc -l OK`; guest step 1 stops with exit 14 (`AR1_NO_OPENSSL`) when `openssl` is missing; no `cksum`/`sha256sum` fallback | F (variants `noopenssl`, `nochmod`, `nolsA`, `nowc`, `nohashfmt`), G | D23–D26b, D30, D42, D43 |
| Refuse if destination files exist; partial copy must not delete anything | refuses a symlink, a non-directory, or a non-empty `/tmp/tf-blocker` (exit 14); `mkdir` without `-p`; the script contains no `rm`; a partial copy stays and the cleanup command is printed | G (symlink, file, non-empty, scp failure leaving a file, hash mismatch) | D31, D32, D44 |
| Never run the deployed files; start nothing | no guest command executes anything under `/tmp/tf-blocker`; only `chmod 755`, `openssl dgst`, `ls -A` on it | B (guest command text inspected), static checks | D19, D44 |
| Dry-run and execute are consistent | one set of builders produces both the printed plan and the issued commands | B (plan text equals the recorded commands) | D19 |
| Logs identify source hashes, destination and alias | `deploy.txt` records the plan (host hashes, destination, alias, pins), per-step return codes, guest hashes, listing, verdict; `SHA256SUMS` over it | B | – |
| Continuity with XP-1 | guest `uname -a` and BootTime must equal the XP-1 values (exit 14) | G | D33, D34 |
| XP-1 evidence cannot be forged cheaply | `SHA256SUMS` verifies; `xp1_rc.txt` exactly `ssh_rc=0`; last non-empty output line `## end`; `tf-blocker ABSENT`; host record has the same pins and target; age ≤ 24 h | F | D17, D20–D22, D26–D29 |
| Approval gate | `--execute` needs `AR1_APPROVED=AR-1`, an XP-1 directory and a **new** evidence directory | C | D16–D18 |

## 2. Results (host only)

| What | Command | Exit | Result | Files |
|---|---|---|---|---|
| Deploy tests, WSL bash | `bash ./test_deploy_ar1_min_v2.sh` (WSL `kinwise-ubuntu`) | 0 | `checks=266 failed=0 skipped=1` (the skipped check is section I, which needs Git Bash) | `logs/deploy_v2_tests_wsl_bash.out` / `.err` |
| Deploy tests, Git Bash | same, Git Bash | see `REGRESSION_REPORT.md` | see there | `logs/deploy_v2_tests_gitbash.out` / `.err` |
| Mutants | `bash ./mutation_deploy_ar1_min_v2.sh` | see `MUTATION_REPORT.md` | 47 mutants | `logs/mutation_deploy_ar1_min_v2.out` |

## 3. Decisions to note

* The pinned values live **in the script** and are only substituted in a *copy* by the tests (everything outside the block is verified byte-identical), so the shipped file has no override mechanism at all. Changing a pin is a code change that shows up in review and in the hash recorded by the packet.
* `PIN_SHA_PR` (the wrapper hash) follows the wrapper. It changed from `be11abb3…` to `0c21d874…` when the wrapper's `field()` was rewritten outside this sprint (13:17:14); a test fails if the pin and the shipped wrapper disagree, which is how the stale pin in `ar3_r1_run.sh` was caught.
* `openssl` availability on the guest is treated as unknown until XP-1 shows it. The script refuses rather than falling back to `cksum` (a 32-bit CRC).

## 4. Limits and unverified items

* **Context change:** the guest has already been deployed to by another route (`INTEGRITY_REPORT.md`, section 3). This script would now refuse on the existing directory (exit 14) and on the absent XP-1 record (exit 13). That is the designed behaviour, but it means this script has no pending use unless the owner decides to clean up the guest first.
* Never executed on QNX. The guest-side text (`command -v`, `uname -a`, `pidin info | sed`, `ls -A | wc -l`, `mkdir`, `chmod 755`, `openssl dgst -sha256`) is checked only for host-side syntax. The `sed` that extracts `BootTime:` assumes the `pidin info` layout seen in earlier evidence.
* Windows OpenSSH (`C:\Windows\System32\OpenSSH\ssh.exe`) is never used; its hash was not recorded. `/usr/bin/ssh` hashes are in `SPRINT_PLAN.md` for information only (the script pins paths and config hashes, not binary hashes).
* The port-2222 original-versus-clone ambiguity is **not resolved by any pin**; it is an OWNER CONFIRMATION REQUIRED item in the XP-1 packet.
* No independent external audit was run (none authorised).
