# AR1_MIN_APPROVAL_PACKET: minimal deployment of `timer_probe2` and `probe_remote.sh`

Written for: the TimeFence owner / engineering lead.

**Status: NOT APPROVED for execution.** Only the AR-1-min **dry-run** is approved, and it has been run (section 2). Nothing was sent to the guest. The packet below supersedes nothing: it re-verifies `blocker_resolution/ar1_minimal/AR1_MINIMAL_PACKET.md` (unchanged) and adds the findings of this review.

Shorthand (paths relative to the `timefence` directory; commands run in Git Bash there): `BR=results/qnx-gate/2026-12-10_product_rc1/blocker_resolution`, `AR1=$BR/ar1_minimal`, `DR=results/qnx-gate/2026-12-10_product_rc1/decision_review`.

## 1. What it does, and does not do

| It does | It does not |
|---|---|
| Copy exactly two files to `/tmp/tf-blocker` on `timefence-qnx` (alias `tf-qnx`): `timer_probe2` (56,456 bytes) and `probe_remote.sh` (3,172 bytes) | Copy `c4_matrix` or `s11_apply` |
| Create the directory `/tmp/tf-blocker` if it is absent | Create `out/`, run anything, start either file, start `timefenced`, start a daemon, run any test, start a tracer |
| `chmod 755` on exactly those two files | Use sudo, add a user, change a system, timer, scheduler or network setting |
| Compare `cksum` of the guest copies with the host values | Overwrite: it stops with `AR1_TARGET_EXISTS` if either target file exists |

## 2. Verification performed today (host only; no guest contact)

| Check | Result | Evidence |
|---|---|---|
| Dry-run, exact command in section 4 | exit 0, text identical in structure to the packet's expected output; `ssh` and `scp` were **not called** (a trap shim placed first on `PATH` would have logged any call; its log file does not exist) | `evidence/ar1min_dry_run_output.txt` |
| `timer_probe2` canonical sha256 | `64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74`, matches the script constant, `build_trial_6/` and `C:/tf-qnx/build/blocker_prepared/` | recomputed with `sha256sum` |
| `probe_remote.sh` canonical sha256 | `c8b7f6cf1f428f192af686087ca61c7ca918d99249ba633cfc136feabe7435e9`, matches | recomputed |
| cksum values printed | `243745138 56456` and `4187988369 3172`, as recorded | dry-run output |
| Script hashes unchanged since the packet | `deploy_ar1_min.sh` `987747c3…576a`; `test_deploy_ar1_min.sh` `9819512b…59ba`; `mutation_check_ar1_min.sh` `f210e942…1168` | recomputed |
| Host test and mutation results (from the packet, not re-run today) | 151 checks, 0 failed; 16 mutants, 16 killed | `AR1_MINIMAL_PACKET.md` section 4 |
| Local SSH configuration (read as text only; the private key was not opened) | alias `tf-qnx` -> `127.0.0.1:2222`, `User root`, `IdentitiesOnly yes`, `BatchMode yes`, `StrictHostKeyChecking yes` with a one-entry `known_hosts`, `Ciphers aes128-ctr`, `MACs hmac-sha2-256` | `C:/tf-qnx/keys/ssh_config` |

## 3. Review findings (new)

| # | Finding | Consequence / required handling |
|---|---|---|
| A1 | **The script calls bare `ssh` and `scp`. In Git Bash these resolve to the MSYS build `OpenSSH_10.0p2` (`/usr/bin`), not to Windows `OpenSSH_for_Windows_9.5p2`.** Every earlier successful transfer to this guest (`deploy.log`, `scripts/windows/deploy_qnx.ps1`, 11 binaries VERIFIED) used the Windows binaries. The MSYS binaries have never been used against this guest. | Run the command with `PATH="/c/WINDOWS/System32/OpenSSH:$PATH"` so the proven binaries are used (section 4). The dry-run was repeated with that prefix: identical output. **Still unproven:** these particular scripts (`timeout`, quoting) with the Windows binaries under Git Bash; the first execution is that proof. |
| A2 | `scp` in OpenSSH 9+/10 uses the SFTP protocol. It worked with Windows 9.5 against this guest (`deploy.log`). | If `scp` fails, the packet stops. I will not switch to `scp -O` or another method without your approval (already stated in the packet). |
| A3 | `StrictHostKeyChecking yes` and a one-entry `known_hosts`: a changed guest host key aborts before any file is sent. | Added to the stop conditions. A key mismatch is a result to report, not to bypass. |
| A4 | Login is **root** by configuration. The packet's files are created root-owned. | Acceptable for `/tmp`; stated so that approval is informed. |
| A5 | Whether `/tmp` on this guest is RAM-backed (lost on reboot) is **unverified** (CI-0 states it; no evidence). | Not needed for safety. XP-1 (`df`, `ls /tmp`) will show it. |
| A6 | `cksum` is a 32-bit CRC. It detects transfer damage, not tampering. The host sha256 is verified before the copy; the guest sha256 is **not** computed (a guest `sha256sum` was not checked to exist). | Limitation unchanged. XP-1 checks whether `sha256sum` exists on the guest; if so a later revision could add a guest-side sha256. Not changed now (it would change a hashed script). |
| A7 | A failure after step 2 leaves the copied files in place; there is no automatic cleanup (by the rule "no hidden actions"). The cleanup command is printed in the evidence. | Cleanup stays manual and requires your instruction or an approved packet. |
| A8 | `run_one.sh` (used by AR-3) has **no** approval gate in the script (CI-0 finding R4). `deploy_ar1_min.sh --execute` does (`AR1_APPROVED=AR-1`). | The separation of AR-1-min from AR-3 is procedural for AR-3. I will not run `run_one.sh` without a separate approval. |
| A9 | The dry-run prints `PRDIR` as `…/ar1_minimal/../prepared/target_scripts` (with spaces in the path). The real run quotes it (`cd "$PRDIR"`). | No action. |

## 4. Exact commands (copyable)

**Dry-run (approved, host-only, already run once today):**
```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
PATH="/c/WINDOWS/System32/OpenSSH:$PATH" bash results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/ar1_minimal/deploy_ar1_min.sh --dry-run --build-dir C:/tf-qnx/build/blocker_prepared
```

**Execution (NOT approved; I will run it only after you write "approve AR-1-min execute"):**
```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
TS=$(date -u +%Y%m%d_%H%M%S)
PATH="/c/WINDOWS/System32/OpenSSH:$PATH" AR1_APPROVED=AR-1 bash results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/ar1_minimal/deploy_ar1_min.sh --execute --build-dir C:/tf-qnx/build/blocker_prepared --evidence-dir results/qnx-gate/${TS}_ar1_deploy
```
The evidence directory must not exist (the script creates it and refuses an existing one).

**What the execution runs on the guest (complete list, from the script):**

| Step | Command | Effect |
|---|---|---|
| 1 | `ssh … tf-qnx 'if [ -e /tmp/tf-blocker/timer_probe2 ] \|\| [ -e /tmp/tf-blocker/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK'` | refuses on existing target files; creates the directory |
| 2a | `cd "C:/tf-qnx/build/blocker_prepared" && timeout 120 scp … timer_probe2 tf-qnx:/tmp/tf-blocker/` | writes one file |
| 2b | `cd "<…>/prepared/target_scripts" && timeout 120 scp … probe_remote.sh tf-qnx:/tmp/tf-blocker/` | writes one file |
| 3 | `ssh … tf-qnx 'chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && ls -l /tmp/tf-blocker'` | permission change on two files; reads |
| 4 | (host) compare `cksum size` with the host values | prints `DEPLOY OK` or `DEPLOY FAILED` |

Windows path handling: the only `C:` path given to `scp` is in `-F "C:/tf-qnx/keys/ssh_config"` (a file argument). Source files are given as bare names after `cd` into their directory, so no drive letter can be parsed as a host (the same quirk handling as `deploy_qnx.ps1`).

## 5. Stop conditions, evidence, cleanup

* **Stop (first anomaly, no retry, evidence kept):** `AR1_TARGET_EXISTS`; `AR1_MKDIR_OK` missing; any `ssh`/`scp` non-zero status or timeout (60 s / 120 s per call); host key mismatch; a `cksum` mismatch; a host hash mismatch (exit 9, before any connection).
* **Evidence:** `results/qnx-gate/<TS>_ar1_deploy/deploy.txt` (plan, each step's output, guest `cksum` and `ls -l`, `DEPLOY OK`/`DEPLOY FAILED`) and `SHA256SUMS`.
* **Cleanup (optional, not run by the script; separate instruction needed):**
```
ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'rm /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; rmdir /tmp/tf-blocker'
```
`rmdir` refuses if anything else is inside (for example `ci0/` or `out/` from later packets). That is intended.

## 6. Risk

Low: about 60 kB in `/tmp`, nothing executed, no reboot, reset, clone or snapshot. Unverified: that the guest `sshd` accepts the SFTP upload from these scripts (proven for Windows `scp` by earlier deployments), and the behaviour of `timeout`/quoting under Git Bash with the Windows `ssh.exe` (first real use).

## 7. What approval covers

"approve AR-1-min execute" covers exactly the execution command in section 4, once. It does **not** approve XP-1, any AR-3 row, CI-1, CI-2, `timefenced`, or a retry after a failure.
