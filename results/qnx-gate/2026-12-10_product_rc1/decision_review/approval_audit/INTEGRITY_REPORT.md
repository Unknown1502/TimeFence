# INTEGRITY_REPORT (approval audit)

Written for: the TimeFence owner / engineering lead.

This report covers only the approval-packet audit task. It is separate from, and does not modify, `decision_review/INTEGRITY_REPORT.md` (sha256 `84b7b48de6ab641bfd990cbca3e0562737582fe3d0b32960ff748ac4ef1b01bb`, read first and unchanged at the end).

**NO TARGET EXECUTION WAS PERFORMED. NO APPROVAL WAS GRANTED BY THIS AUDIT.** Status: **NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

## 1. Result

| Check | Result |
|---|---|
| ssh, scp, ping or any other contact with the guest | **None.** No ssh/scp/sftp command was issued at all in this task (no shim was needed). |
| XP-1, AR-1-min (including `--dry-run`), AR-3 R1-R4, CI-1, CI-2 executed | **No.** `deploy_ar1_min.sh`, its test and mutation scripts, `run_one.sh` and `probe_remote.sh` were **read, not run** (running the test would execute the deploy script under fakes, which the task forbids). |
| `timefenced`, `tracelogger`, target probes, acceptance tests | **No** |
| VM configuration, VirtualBox, QNX install | **Untouched** (no `VBoxManage` call) |
| Production source changed | **No.** The five files with recorded hashes (`include/timefence/governor.h`, `src/core/governor.c`, `src/qnx/platform_qnx.h`, `src/qnx/platform_qnx.c`, `src/qnx/timefenced.c`) pass `sha256sum -c` against `decision_review/f1_draft/production_hashes_before_draft.sha256` at the end of the task. The full-tree snapshot diff below also shows no change to any other source file. |
| Acceptance thresholds changed | **No** |
| Frozen evidence modified or deleted | **No.** Manifests re-verified read-only at the end: `three_run_evidence_20261209_234906/SHA256SUMS.txt` 383 OK / 0 not OK; `community_timer_diagnostic_20261210_144137/SHA256SUMS.txt` 109 OK / 0 not OK. |
| Existing files modified or removed (whole `timefence` tree) | **0 modified, 0 removed** (1269 files hashed before, same 1269 present and identical after) |
| New files | 7 at the AFTER snapshot, all in `decision_review/approval_audit/`; this report is the eighth, written after the snapshot |
| Commit, push, staging | **None.** `git log` reports no commits on `main`; `git status --short` before and after are identical (14 untracked top-level entries). Limitation: untracked directories are shown collapsed, so that comparison alone proves little; the file-level hash comparison is the real evidence. |
| External transmission | **None.** No source, report or evidence was sent anywhere. External audit authorisation remains NOT GRANTED. |

## 2. Initial repository state

| Item | Value |
|---|---|
| BEFORE snapshot time | 2026-12-10T20:04:51Z (UTC; the local date is 2026-12-11) |
| BEFORE file count | 1269 (every regular file under `timefence/`, excluding `.git/`), sha256 each |
| Git | repository initialised; branch `main`; no commits; untracked: `.gitattributes .gitignore LICENSE Makefile README.md docs/ include/ results/ scripts/ src/ tests/ tools/ typescript workloads/` |
| `decision_review/` at start | 10 documents from the previous task, `evidence/`, `f1_draft/`; `approval_audit/` did not exist |
| AFTER snapshot time | 2026-12-10T20:14:42Z; 1276 files |

Snapshots, the comparison script output and the git status files are in the session scratchpad (`.../scratchpad/aa/`), which is disposable; the durable record is this report.

## 3. Existing files read (read-only)

`INTEGRITY_REPORT.md` (read first), `XP1_APPROVAL_PACKET.md`, `AR1_MIN_APPROVAL_PACKET.md`, `AR3_APPROVAL_PACKETS.md` (all in `decision_review/`); `blocker_resolution/ar1_minimal/deploy_ar1_min.sh`, `test_deploy_ar1_min.sh`, `mutation_check_ar1_min.sh`; `blocker_resolution/prepared/target_scripts/run_one.sh`, `probe_remote.sh`; `blocker_resolution/prepared/timer_probe2/timer_probe2.c`, `p2_core.h` (hashed, partly read); `blocker_resolution/APPROVAL_REQUESTS.md`, `ar1_minimal/AR1_MINIMAL_PACKET.md`, `NATIVE_HARDWARE_READINESS.md` (selected lines/whole); `community_timer_diagnostic_20261210_144137/src/diag_remote.sh`, `src/run_diag.sh`, `runs/busy_rep1/*` (status, pids, identity, host_driver, procs_before/after, ssh_stdout head), `preflight/guest_state_after_runs.txt`; `scripts/windows/deploy_qnx.ps1` (grep), `results/qnx-gate/2026-12-10_product_rc1/deploy.log` (grep); `codelab_investigation/ci0/CI0_DESIGN.md` (grep); project memory file. Outside the repository: `C:/tf-qnx/keys/ssh_config` (text), the `known_hosts` file (host and key type fields only), a name/size listing of `C:/tf-qnx/keys/`, a directory listing of `C:/Windows/System32/OpenSSH/`, `C:/tf-qnx/build/blocker_prepared/timer_probe2` (hashed and sized). **The private key `tf_ed25519` was not opened.**

`decision_review/FINAL_DECISION.md`, `PLATFORM_ACCEPTANCE_DECISION.md`, `ENGINEERING_FIX_DECISION.md` were authored in the previous task and re-hashed/unchanged; their content was relied on only through the status statements this task repeats.

## 4. New files created (all under `results/qnx-gate/2026-12-10_product_rc1/decision_review/approval_audit/`)

| File | sha256 (AFTER snapshot) |
|---|---|
| XP1_PACKET_AUDIT.md | 9daadd3a55c881369d5f98d27aea9092b151277186f2b4367280245e45c39eb2 |
| AR1_MIN_PACKET_AUDIT.md | 7af2684a0dd830f9949215d2fffccfa9b4fc9cb65c6de01534be661c79661f98 |
| AR3_R1_PACKET_AUDIT.md | 6caa38d05f8b6ed92f1fc0c0b6b82b52f64430b463abd8a5fdb34565324fd80f |
| CROSS_PACKET_DEPENDENCY_REVIEW.md | 6d1bdc8ad80bfd30be57eb2cdbcb91b6da3994a0b7339ad41c6aa676c2584961 |
| APPROVAL_DECISION_MATRIX.md | 97d5e4293e6adfd879a09004a47c74f547d4b551845756a54397d5561a466442 |
| NATIVE_HARDWARE_READINESS.md | 3d7bd6bdc39becaafd3bf1bfab07d4e1a6d31acaf113edf65caf7a9fe254a6eb |
| FINAL_APPROVAL_RECOMMENDATION.md | c3afd89b3253625ec22b6a2a3e535ed0dd923b09c18e033a5af4cef56d8eedbf |
| INTEGRITY_REPORT.md | (this file; cannot contain its own hash) |

Two of these (`XP1_PACKET_AUDIT.md`, `CROSS_PACKET_DEPENDENCY_REVIEW.md`) were corrected once by a text replacement after creation (a process count 22→25; a timestamp description; one sentence about the watchdog priority request). The hashes above are of the final contents. No other file was edited.

## 5. Hashes re-verified at the end (unchanged)

`probe_remote.sh` `c8b7f6cf…35e9` (3,172 bytes), `run_one.sh` `cbbd652a…ebb3`, `deploy_ar1_min.sh` `987747c3…576a`, `test_deploy_ar1_min.sh` `9819512b…59ba`, `mutation_check_ar1_min.sh` `f210e942…1168`, `timer_probe2` (host copy) `64c8eec2…8b74` (56,456 bytes), `XP1_APPROVAL_PACKET.md` `f828fc09…ffd01`, `AR1_MIN_APPROVAL_PACKET.md` `4e14eac9…7429e`, `AR3_APPROVAL_PACKETS.md` `8b41d596…ef348`, `FINAL_DECISION.md` `f1c40ad0…6fe`.

## 6. Things you should know

| Item | Note |
|---|---|
| Findings come from reading, not from running | no script or test was executed; the recorded test/mutation results of the earlier packet (151 checks; 16 of 16 mutants killed) are **unverified today** |
| Key evidence reused | an earlier approved run's guest output (`pidin ar` lines, status, identity) is quoted as the evidence of the guest's process layout; it is dated 2026-12-10 ~09:16Z and says nothing about the guest's present state |
| Memory | one dated entry summarising this audit was appended to the project memory file (outside the repository) after the AFTER snapshot; no other memory change |
| Residual limits | file hashes do not cover the VM, the guest, the WSL distribution or files outside `timefence/`; the BEFORE snapshot postdates the previous task's outputs |
