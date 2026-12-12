# INTEGRITY_REPORT: what was and was not touched in this task

Written for: the TimeFence owner / engineering lead.

## 0. Result

| Check | Result |
|---|---|
| Guest contacted (ssh, scp, ping, any) | **No.** The ssh/scp shims placed first on PATH during the dry-runs would have written `dr/TRAP_CALLED.txt` in the session scratchpad; that file does not exist, so no call was made through PATH. (This does not cover a direct absolute-path ssh call; none was made.) |
| `timefenced`, `tracelogger`, XP-1, AR-3, CI-1, CI-2, S1/S2 started | **No** |
| VM configuration touched, VM started/reset/rebooted | **No** |
| Production source changed | **No.** `sha256sum -c` of the five files hashed before the F1 draft passes now: `include/timefence/governor.h`, `src/core/governor.c`, `src/qnx/platform_qnx.h`, `src/qnx/platform_qnx.c`, `src/qnx/timefenced.c` all OK. |
| Acceptance thresholds changed | **No** |
| Frozen evidence modified or deleted | **No** (snapshot diff below) |
| Commit or push | **No** |
| Existing files changed or removed under the repo | **0 changed, 0 removed** across 1245 hashed files |
| New files | 22 at the AFTER snapshot, all under `decision_review/`, plus `FINAL_DECISION.md` and this file written after it |

## 1. Method

BEFORE snapshot: sha256 of every file under the `timefence` directory (1245 files), taken 2026-12-10T19:10:17Z before any document was created. AFTER snapshot: same method at the time recorded in the scratchpad (`snap_after_time.txt`), 1267 files. The two were compared by path with a script (an earlier `comm`-based comparison was discarded because of sort-order problems and is not relied on). Result: removed 0, changed 0, added 22, added outside `decision_review/` 0. The snapshots live in the session scratchpad, which is disposable and not part of the evidence set; the file list and hashes below are the durable record.

Limits of this check: it covers files under the `timefence` directory only. It does not cover the user profile, the VirtualBox VM files, the host ssh keys or the WSL distribution. Reads of those were limited as listed in section 4.

## 2. Files created (all under `results/qnx-gate/2026-12-10_product_rc1/decision_review/`)

| File | sha256 |
|---|---|
| AR1_MIN_APPROVAL_PACKET.md | 4e14eac9948aaa576cc97632c41b0e7d13c5fabaa40c760d8a17fb66bfc7429e |
| XP1_APPROVAL_PACKET.md | f828fc09c5874cf31a41df9cf5ddf9667e669b9c7869d7969a258f86c99ffd01 |
| AR3_APPROVAL_PACKETS.md | 8b41d5967e0f3f6ee007d59b2d4429cde076f774bd45ea0295098c4e57fef348 |
| CI_APPROVAL_MATRIX.md | cf9b16f8fd80c34e16c4553e180bd7bac324340bccd52f0b2e36b451e876fb7e |
| F1_AQG_DEEP_AUDIT.md | 0adf3ca6e7cecec8247f7ced20ced09ca09e6b47ae76ecb0cecadbc94f3c9c8b |
| PLATFORM_ACCEPTANCE_DECISION.md | 1e1bbbc9a5f5dfce7a67e4654d46949fa423cf0fc26b8d880d877d9a0528a7df |
| ENGINEERING_FIX_DECISION.md | 00903d910e30c6f11d71dcc028885ae1c8809740a5559cd7d2897092df89d676 |
| ROOT_CAUSE_DISCRIMINATION_PLAN.md | 70758ee45ca696fdefc154d57eb77ad2673e97d32fe0b194f8fee3048c2eac8c |
| FINAL_DECISION.md | f1c40ad01b8e80802a030402a318ac0d6958eeecf6d7aab9dc3172aa4ae4b6fe |
| INTEGRITY_REPORT.md | (this file cannot contain its own hash) |
| evidence/ar1min_dry_run_output.txt | 5b83bd3deb7bfeee131c4f6ef75ae3833456811c5623a368dafda177bee23910 |
| evidence/ar3_run_one_dry_run_output.txt | 7b70fc8203185a00437d43182094e6626939329d0b43d8ea31621373d8fef5c7 |
| evidence/ci0_host_dry_run_output.txt | 9fec75d5c908d9836cb61aef8dab821ce24842a98c357fa1a74c4e25c7539eab |
| evidence/seq_regime.awk | 0d02b034f5f1e2d034093e71997c9e078b16e33d8f2658197f91a754f23820eb |
| evidence/winlen.awk | c0d2637ca7d02c22aab6262b4088470f0d8793da927937ee6fabeb0e95e7d1b3 |
| evidence/pulse2roll.awk | 04f5c2989060ffe15c9dd7616299ef480c76474c94c9405d04ac1ed457ae1624 |
| evidence/s1_window_sequence_output.txt | 558d0762046808e2ed0698893fd45dc7c1b8ac2bd7f7b37d4b6de736cde78e59 |
| evidence/s1_window_length_output.txt | 667161a14ca6b4e12389dc2f3c9e51314d48cf29050e99d1e5b689ab7ceeaff8 |
| evidence/s1_pulse_to_roll_output.txt | aae89803321427cfbc8e98a8821772028c1f1fd056e1cd4affeae23599cab23c |
| f1_draft/F1_PROPOSED_DIFF.patch | 128a245cdaaf80d6a9e9e637a2562dcc16c5b14dc6b7379c06c1ebc71c458500 |
| f1_draft/make_draft.py | 2053a644f17573055071ec179206261e1ccb670bc40e67c659a4675d1c081516 |
| f1_draft/syn.sh | 68c4d25d828cd50609133354744abd7e60cc67b63f2359dbcc71ab8bd7deb385 |
| f1_draft/syntax_check_output.txt | 716b8ee98588feb17af02b3f4ff68dd80ac86a94cbf927454ffa8170081bda97 |
| f1_draft/production_hashes_before_draft.sha256 | 9f58943b1f961698bc633d98c949dda653c2d2fe7eeb47166d33daad14658041 |

## 3. Frozen references re-hashed (read only, unchanged)

`ci0_host.sh` 2d201e4e…, `trace_wrapper.sh` 6f811ece…, `instrumentation_query.sh` 12d96e9e…, `instr_query` 616d0be0…, `CI0_APPROVAL_REQUESTS.md` 592c0037…, `run_one.sh` cbbd652a…, `probe_remote.sh` c8b7f6cf…, `c4_matrix` d6df6242…. Canonical probe sha256 `timer_probe2` `64c8eec2…8b74`. Script hashes in the AR-1-min packet: `deploy_ar1_min.sh` 987747c3…, its test 9819512b…, mutation test f210e942….

## 4. Things I did that you should know about

| Action | Effect | Scope |
|---|---|---|
| Ran the AR-1-min dry-run (approved), the `run_one.sh` and `ci0_host.sh` default dry-runs, and the `--execute` refusal check (rc 30) | no guest contact; trap shims on PATH recorded no call | host only; outputs saved |
| Wrote the F1 draft diff and applied it only to **scratch copies** | audit subject only; never applied to the repo | scratchpad, plus the diff saved in `f1_draft/` |
| Ran `-fsyntax-only` compiles in WSL on scratch copies | no binaries deployed | host only |
| Ran awk analyses over the frozen S1 logs | read only | host only |
| Read `~/.ssh` config (key file contents not opened; the key directory was listed) | | host only |
| Read repo sources, scripts and docs | | host only |
| Did **not** run `scripts/validate_host.sh` (it overwrites `results/host`) | | |

## 5. Disclosed earlier breach (from memory, previous sessions)

A `timefenced` harness start occurred once in an earlier session before `docs/STARTUP_REPORT.md` was approved; it was disclosed then. Not repeated here.

## 6. Residual risks of this report

- Hashes cover files, not the VM, the guest or the WSL distro.
- The BEFORE snapshot was taken after some earlier-session files already existed; anything changed before 2026-12-10T19:10:17Z is outside this comparison.
- The documents contain **host simulation** numbers and **unverified** target behaviours, labelled as such. They are not target evidence.
- No external audit was transmitted; F1 was audited locally only.
