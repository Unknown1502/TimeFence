# AR1_MIN_PACKET_AUDIT: audit of the two-file deployment (AR-1-min)

Written for: the TimeFence owner / engineering lead.

**Verdict: REQUIRES CHANGES.** The deployment mechanism is close to approvable (it would be APPROVAL-READY WITH CONDITIONS on its own), but it is pinned to a `probe_remote.sh` that this audit shows would end every probe row at its first check (finding AR1-1 and `AR3_R1_PACKET_AUDIT.md` F-1). Deploying it would burn the approval, and a second deployment is refused by the script (`AR1_TARGET_EXISTS`) until a manual cleanup is approved.

No script was run, **not even `--dry-run`** (as instructed). No ssh or scp was called. This audit grants no approval. Status: **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

## 1. Authoritative version

| Item | Value |
|---|---|
| Packet | `decision_review/AR1_MIN_APPROVAL_PACKET.md` sha256 `4e14eac9948aaa576cc97632c41b0e7d13c5fabaa40c760d8a17fb66bfc7429e` (matches `decision_review/INTEGRITY_REPORT.md`). It states that it supersedes nothing and re-verifies `blocker_resolution/ar1_minimal/AR1_MINIMAL_PACKET.md`. |
| Older version | `blocker_resolution/ar1_minimal/AR1_MINIMAL_PACKET.md` (unchanged, earlier). The decision_review packet is the later one and adds findings A1 to A9 and the Windows-OpenSSH PATH prefix. |
| Script | `blocker_resolution/ar1_minimal/deploy_ar1_min.sh`, sha256 `987747c3ca9c638efe8d0a38b6898723aa0cb9a03d8c5534f240ba493ef8576a` (recomputed today: matches) |
| Test | `test_deploy_ar1_min.sh` `9819512b43e80716f05963258f1d7cdadbde462de5af3a1b3abf6e56393f59ba` (recomputed: matches) |
| Mutation | `mutation_check_ar1_min.sh` `f210e9425f27cefe1ec5a9e7dc868c18605f3746a8e3037ed81f7af6e9981168` (recomputed: matches) |
| Canonical artifacts | `C:/tf-qnx/build/blocker_prepared/timer_probe2` recomputed `64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74` (56,456 bytes) = `build_trial_6/timer_probe2` = script constant. `probe_remote.sh` recomputed `c8b7f6cf1f428f192af686087ca61c7ca918d99249ba633cfc136feabe7435e9` (3,172 bytes) = script constant. |

## 2. The twelve required checks

| # | Check | Finding | Status |
|---|---|---|---|
| 1 | Exactly two files copied | Two `scp` invocations (lines 100, 103), one file each; the test asserts exactly 2 `scp` and 2 `ssh` invocations statically and by call log | **PASS** |
| 2 | Source paths unambiguous | `timer_probe2` from `--build-dir` (`C:/tf-qnx/build/blocker_prepared`), `probe_remote.sh` from `$here/../prepared/target_scripts`. Both are hash-checked before any contact. **But** both paths are overridable by environment variables (`AR1_PROBE_REMOTE_DIR`), see AR1-2 | **PASS with defect AR1-2** |
| 3 | Hashes tied to canonical host artifacts | sha256 of both files compared with constants (lines 22-23, 49-51), exit 9 on mismatch, before any ssh. **But** the constants are overridable by `AR1_SHA_TIMER_PROBE2` / `AR1_SHA_PROBE_REMOTE` | **PASS with defect AR1-2** |
| 4 | Destination creation / existing-file behaviour | `mkdir -p /tmp/tf-blocker` after an `[ -e ]` test of the two target paths. Safe against existing regular files. **Gaps:** `[ -e ]` follows symlinks, so a *dangling* symlink at either path reads as absent and `scp` (SFTP) would write through it; `mkdir -p` succeeds silently if `/tmp/tf-blocker` is itself a symlink to another directory (AR1-3) | **PASS with defect AR1-3** (low) |
| 5 | Refuses unexpected pre-existing files | Only the **two named files**; any other file already in `/tmp/tf-blocker` is ignored (consistent with the packet's scope) | **PASS** as scoped |
| 6 | Partial-copy failure | `fail` returns 1 at the first failing step (tested for scp #1 and scp #2). After a failure in 2b the guest holds `timer_probe2` only; the packet documents manual cleanup. A re-run is refused by step 1 (safe) | **PASS**; residue stays until a cleanup is approved |
| 7 | No hidden retries / fallback | none in the script; the test counts calls after each failure ("no retry") | **PASS** |
| 8 | SSH/SCP syntax for the real environment | Command forms are correct OpenSSH syntax (`-F`, `-o`, `host:/path/`). **Under Git Bash the binary is unproven** (AR1-4): the packet recommends the Windows OpenSSH PATH prefix, whose combination with `timeout` and MSYS argument conversion has **never run** | **UNKNOWN until first execution** |
| 9 | Dry-run output represents the execution path | Same steps, same order, same remote strings (`R1`, `R3`). Differences: the plan omits the `timeout 60` that wraps both ssh calls; the plan prints `$SSHO` (a display string with escaped quotes) whereas execution passes `-F "$SSHC" -o … -o …` as separate arguments. Not misleading in effect | **PASS with note** (AR1-6) |
| 10 | Approval variable cannot be bypassed accidentally | Gate is `AR1_APPROVED` equal to the literal `AR-1` (line 85): refused with exit 30 otherwise (tested for CI-1, CI-2, AR-3, `ar-1`, `AR-1x`, empty). **Weaknesses:** a static literal, not bound to session, time or hash; an exported variable in a shell profile would satisfy it; the gate exists only in the script (running ssh/scp by hand bypasses it, as for any script). More important: the hash gate and the script directory can be disabled by *other* environment variables (AR1-2) | **PARTIAL** |
| 11 | Evidence directory creation and logging predictable | `--evidence-dir` required for execute, must not exist, parent must exist, `mkdir` (no `-p`), all refusals before any ssh; writes `deploy.txt` (the whole plan and every step's output) and `SHA256SUMS`; exit code is that of `deploy()` | **PASS** |
| 12 | No cleanup can delete unrelated files | The script contains no `rm`. The printed cleanup removes two fixed paths and `rmdir /tmp/tf-blocker` (refuses if non-empty). The test's own `rm -rf "$T"` is on a `mktemp -d` directory | **PASS** |

## 3. Findings

| ID | Severity | Finding | Required correction (file and section) |
|---|---|---|---|
| **AR1-1** | **blocking for the pinned artifact** | AR-1-min deploys `probe_remote.sh` hash `c8b7f6cf…`, which contains a verified defect: its stale-probe test matches its own wrapper process (`AR3_R1_PACKET_AUDIT.md` F-1). Every row would stop with `STALE_PROBE_PROCESS`, rc 4, before the probe starts. | Fix and re-test `probe_remote.sh` (host side, with the real guest `pidin ar` output as a fixture), rehash, then update the constants in `deploy_ar1_min.sh` (line 23) or its environment, the pins in `AR1_MIN_APPROVAL_PACKET.md` sections 2 and 3, and the script/test/mutation hashes. Deploy only the corrected file. |
| **AR1-2** | high | **Test-only environment variables silently override the hash gate and the source directory.** `AR1_SHA_TIMER_PROBE2`, `AR1_SHA_PROBE_REMOTE`, `AR1_PROBE_REMOTE_DIR` are honoured in `--execute` mode too (lines 22, 23, 25). The script comment says "never set for the real run" but nothing enforces it; `TF_GUEST` (line 20) redirects the deployment to any host name matching `[A-Za-z0-9_.-]` (ssh's host-key and key checks would likely refuse a different host, but that is a side effect, not a control). The test itself exports all four. A shell left over from a test session would deploy unverified content without any warning. | Cheapest change that keeps the script hash: in the approved execute command use `env -u AR1_SHA_TIMER_PROBE2 -u AR1_SHA_PROBE_REMOTE -u AR1_PROBE_REMOTE_DIR -u TF_GUEST bash …`, and add a pre-check line that prints `env \| grep -E '^(AR1_\|TF_GUEST)'` and expects only `AR1_APPROVED`. Preferred: make `--execute` refuse when any of the four is set (changes the hash; add a test and a mutant). `AR1_MIN_APPROVAL_PACKET.md` section 4. |
| AR1-3 | low | `[ -e ]` does not detect a dangling symlink; `mkdir -p` accepts a symlinked directory. Requires a hostile or accidental symlink in `/tmp`, which the guest's earlier history gives no sign of. Untested. | Replace each `[ -e P ]` with `[ -e P ] \|\| [ -L P ]` and test it (script change), or accept and record the residual. |
| AR1-4 | medium | **The ssh binary provenance claim (finding A1) is partly unsupported.** The packet says the MSYS binaries "have never been used against this guest". The earlier approved community diagnostic ran `run_diag.sh` from Git Bash with a **bare** `ssh`/`scp` (`community_timer_diagnostic_*/src/run_diag.sh`, same call shapes as `run_one.sh`) and ended `ssh_rc=0 scp_rc=0 verdict=OK`; which binary resolved is **UNKNOWN** (not recorded). So the bare commands are *not* shown to fail, and the proposed `PATH` prefix is a **new, untested combination**: native `ssh.exe`/`scp.exe` launched from MSYS bash with `timeout`, where MSYS may rewrite argument strings that look like POSIX paths (for example `tf-qnx:/tmp/tf-blocker/`). The proven Windows `ssh.exe` use was from PowerShell (`deploy_qnx.ps1`, `deploy.log`). | Reword A1 to "unknown which binary the earlier Git Bash run used". Before the real run (host only, no guest): print `command -v ssh scp timeout` and `ssh -V` into the evidence, and set `MSYS2_ARG_CONV_EXCL='*'` in the command so MSYS cannot rewrite arguments (documented MSYS2 behaviour, **not verified in this repository**). |
| AR1-5 | medium | `timeout 60/120` around a native Windows `ssh.exe`/`scp.exe`: whether GNU `timeout` terminates a native Windows child is **UNKNOWN**. If it does not, a hung session blocks the host shell (no guest harm). Not covered by the tests (fake ssh/scp are bash scripts). | Record as an accepted unknown, or have the owner permit a host-only loopback check beforehand. |
| AR1-6 | low | Dry-run plan omits `timeout 60` on ssh steps and shows a display-string form of the options. | Note in the packet; no change needed. |
| AR1-7 | medium | **Integrity check is weaker than available.** A6 says the guest sha256 "was not checked to exist". The repository shows the earlier deployment verified full sha256 values on the guest with `openssl dgst -sha256` (`scripts/windows/deploy_qnx.ps1:64`; `results/qnx-gate/2026-12-10_product_rc1/deploy.log`: eleven `VERIFIED … local=<sha> guest=<same sha>`). `cksum` is a 32-bit CRC. | When the script is revised for AR1-1, add the same `openssl dgst -sha256` comparison. Update A6. |
| AR1-8 | low | Guest `cksum` equals the host POSIX `cksum` only if QNX `cksum` implements the same algorithm. **UNKNOWN** (no repository evidence). A mismatch would end in `DEPLOY FAILED` (fail-closed), not a false pass. | Covered by AR1-7. |
| AR1-9 | low | The AR3 packet's claim that AR-1-min "ended with DEPLOY OK" suffices as a prerequisite is incomplete: AR-1-min never executes the ELF, so loadability of `libc.so.6` / `libgcc_s.so.1` stays unverified until R1 itself. | State it in `AR3_APPROVAL_PACKETS.md` Common facts (it lists it under "known first-run unknowns"; fine). |

## 4. What the test and mutation scripts actually cover

Not re-run: running them executes `deploy_ar1_min.sh` (under fake `ssh`/`scp` and fixture files), which this task forbids. The recorded results in the earlier packet (151 checks, 0 failed; 16 mutants, 16 killed) are therefore **UNVERIFIED today**; the scripts' content was read in full.

| Covered (by reading `test_deploy_ar1_min.sh`) | Not covered |
|---|---|
| dry-run makes no calls and creates nothing; exact `ssh`/`scp` argument strings and working directories; the call count (4) and order; refusal paths (usage, missing files, tampered fixture hashes); wrong approval tokens (six values); missing/existing/parentless evidence directory; CRLF guest output; failure at each step with no retry; static assertions (no `c4_matrix`/`s11_apply`/`out` in executable lines, no `rm -r`, `kill`, `reboot`, `tracelogger`, `timefenced` words, remote verbs limited to a whitelist) | **The real `ssh`/`scp`** (the tests put bash fakes first on `PATH`). Windows binaries, MSYS conversion, `timeout` firing (rc 124), a partially transferred file, a dangling symlink at a target path, `/tmp/tf-blocker` being a symlink, test-only environment variables set in `--execute` mode (the test *sets* them), `TF_GUEST` pointing at an arbitrary host, a different ssh banner or stderr text, guest `cksum` algorithm, a mid-transfer disconnect, a guest without `sftp-server` (previous deployments show it works), a shell with `AR1_APPROVED` exported |
| Mutants (16): copy `c4_matrix`; no approval; no existing-file check; skip either cksum comparison; dry-run executes; skip either hash check; overwrite evidence dir; `chmod 777`; ignored scp failure; `out/` directory; absolute scp path; ignored marker; ignored exit code; skipped second scp | No mutant for: removing `timeout`; `TF_GUEST` validation; the `-d "$(dirname …)"` parent check; the `[ -n "$ev" ]` check; env-override behaviour; the `tr -d '\r'` handling |

The mutation script hard-codes a WSL path (`/mnt/c/...`) and uses `perl`; it only runs under WSL.

## 5. Exact commands and effects (for the decision matrix)

Host (as proposed by the packet, **not approved**; shown only for audit):
```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
TS=$(date -u +%Y%m%d_%H%M%S)
PATH="/c/WINDOWS/System32/OpenSSH:$PATH" AR1_APPROVED=AR-1 bash results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/ar1_minimal/deploy_ar1_min.sh --execute --build-dir C:/tf-qnx/build/blocker_prepared --evidence-dir results/qnx-gate/${TS}_ar1_deploy
```
Target-side (all from the script): step 1 `if [ -e /tmp/tf-blocker/timer_probe2 ] || [ -e /tmp/tf-blocker/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK`; steps 2a/2b two `scp` uploads; step 3 `chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && ls -l /tmp/tf-blocker`. Expected guest change: one directory, two files of 56,456 and 3,172 bytes, mode 755. Expected host change: `results/qnx-gate/<TS>_ar1_deploy/{deploy.txt,SHA256SUMS}`.

## 6. Conditions that would turn REQUIRES CHANGES into APPROVAL-READY WITH CONDITIONS

1. AR1-1 resolved: corrected `probe_remote.sh`, new hashes everywhere, host test with the real `pidin ar` fixture.
2. AR1-2 mitigated (at minimum by the `env -u …` prefix plus the pre-check line in the approved text).
3. AR1-4 handled (A1 reworded; ssh/timeout provenance recorded; argument conversion disabled or checked).
4. AR1-7 adopted or explicitly waived.
5. XP-1 completed first, with its output showing `/tmp/tf-blocker` contents (XP-1 condition C-X1).

## 7. What approval of AR-1-min would not authorise

XP-1, any AR-3 row (even R1), execution of either copied file, CI-1/CI-2, `timefenced`, `tracelogger`, any retry after failure, and any cleanup command.
