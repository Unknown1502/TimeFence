# AR1_MIN_APPROVAL_PACKET (revision 2): copy exactly two files to the guest

Written for: the TimeFence owner / engineering lead.

**Status: NOT APPROVED. Nothing here has been executed.** This packet requests nothing by itself. It describes one future action that needs your separate, explicit approval ("approve AR-1-min"). No such approval exists, and approving XP-1 does not imply it. The earlier packet in `decision_review/` (AR-1-min revision 1) is kept unchanged as history.

## 0a. Context change after drafting (read before approving)

Activity **outside this sprint** (evidence directories `approved_ar1_wrapper_20261211`, `approved_ar1_retry_20261211_131146`, `approved_ar1_complete_20261211_1313`, `approved_ar3_cpu_xproc_*`, 13:06–13:25 on 2026-12-11) records that the AR-1 deployment has already been done by the older script `blocker_resolution/ar1_minimal/deploy_ar1_min.sh` (`mkdir -p`, `cksum` verification, bare `ssh`/`scp`, `TF_GUEST` honoured): first attempt `Connection refused`, second attempt a TCP pre-flight failure with no ssh made, third `DEPLOY OK` (guest BootTime `Dec 11 07:44:39 UTC 2026`), then the guest wrapper was replaced (be11abb3… → `0c21d874…7b64`) after the QNX shell mis-evaluated the old `field()`. This sprint did not do or verify any of this. Consequence: **`deploy_ar1_min_v2.sh --execute` would now refuse** (guest step 1: `/tmp/tf-blocker` exists and is not empty → exit 14; also no XP-1 record can show `tf-blocker ABSENT`). That refusal is the designed fail-safe, not a defect. This packet is therefore only usable if the owner first decides, separately, how to treat the existing guest directory (for example a cleanup that this sprint neither performs nor proposes to run). If the owner accepts the existing deployment, this packet is moot and the open item is the *evidence* for it, not another copy.

## 0. Revision record

| Item | Revision 1 (`blocker_resolution/ar1_minimal/deploy_ar1_min.sh`, sha256 `17d0f69d…6069` as last observed 13:17; **not modified by this sprint**; the file was changed by someone else at 13:17:44, see section 0a) | Revision 2 (`scripts/deploy_ar1_min_v2.sh`) |
|---|---|---|
| Files copied | `timer_probe2` and `probe_remote.sh` (already two) | the same two; **adds a post-copy `ls -A` check that the directory holds exactly those two names** |
| Environment overrides | `AR1_SHA_TIMER_PROBE2`, `AR1_SHA_PROBE_REMOTE`, `AR1_PROBE_REMOTE_DIR` and `TF_GUEST` change the expected hashes, the source directory and the target alias | **none**. Any `AR1_*` other than `AR1_APPROVED`, or `TF_GUEST`, aborts with exit 12 in both modes. Hashes, paths, alias, host, port, user are constants inside the script |
| Target identity | alias only; bare `ssh`, `scp`, `timeout` found through `PATH` | **pinned**: absolute `/usr/bin/ssh`, `/usr/bin/scp`, `/usr/bin/timeout`; `ssh_config` and `known_hosts` sha256 checked before use; explicit `-o HostName/Port/User/IdentitiesOnly/StrictHostKeyChecking/UserKnownHostsFile` |
| Guest hashing | `cksum` (a 32-bit CRC, not a cryptographic hash) | `openssl dgst -sha256` **only**; if `openssl` is missing the script stops (exit 14), no fallback. Needs an XP-1 record that shows `openssl` present and its output format verified |
| Existing destination | refuses only if either target *file* exists; `mkdir -p` accepts any existing path | refuses a symlink, a non-directory or a **non-empty** `/tmp/tf-blocker`; `mkdir` without `-p`; explicit destination file names |
| Deletion | none; prints a cleanup command | none; prints a cleanup command (the two files, then `rmdir`) |
| Execution of deployed files | none | none |
| Dry-run vs execute | one plan builder | **same builders**; a test compares the dry-run plan with the commands the execute path issues |
| Continuity | none | guest `uname -a` and BootTime must equal the XP-1 record, else stop before any copy |
| Evidence | `deploy.txt`, `SHA256SUMS` | the same, plus plan, both source hashes, destination, alias and per-step results |
| Wrapper copied | the wrapper in `prepared/target_scripts` (originally sha256 `c8b7f6cf…35e9`, whose stale-process check matched its own command line) | the corrected v2 wrapper, sha256 `0c21d874…7b64` (pinned and compared with the shipped file by a test) |

Test references (host only, fakes, no guest): `tests/test_deploy_ar1_min_v2.sh` (266 checks; sections A dry-run, B success path with four recorded calls and plan == execute, C gates, D environment overrides / PATH decoys / pin tampering, E wrong hashes, F XP-1 evidence variants, G guest refusals / partial copy / hash mismatch / extra file, H XP-1 runner, I production-pin dry-run); `tests/mutation_deploy_ar1_min_v2.sh` (47 mutants); logs `logs/deploy_v2_tests_wsl_bash.out`, `logs/deploy_v2_tests_gitbash.out`, `logs/mutation_deploy_ar1_min_v2.out`. The remote commands have **never run on QNX**; only a host check of their text exists.

## 1. Purpose

Place the two files that R1 needs, and prove by hash that the guest holds exactly the reviewed bytes. It starts no experiment and runs nothing from the copied files.

## 2. Exact command (copy and paste; run only after approval)

```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
RS=results/qnx-gate/2026-12-10_product_rc1/remediation_sprint_1
BUILD=/c/tf-qnx/build/blocker_prepared
XP1D=$(ls -d results/qnx-gate/*_xp1_env | sort | tail -n 1)
echo "XP-1 evidence directory: $XP1D"
bash $RS/scripts/deploy_ar1_min_v2.sh --dry-run --build-dir "$BUILD" --xp1-evidence "$XP1D"
TS=$(date -u +%Y%m%d_%H%M%S)
AR1_APPROVED=AR-1 bash $RS/scripts/deploy_ar1_min_v2.sh --execute --build-dir "$BUILD" --xp1-evidence "$XP1D" --evidence-dir results/qnx-gate/${TS}_ar1_min_v2
```

`BUILD`, `XP1D`, `RS` and `TS` are all set inside this block. The dry run calls neither ssh nor scp; it verifies the host files, the pins and the XP-1 record and prints the exact guest commands. Only the last line contacts the guest, and the `AR1_APPROVED=AR-1` prefix may be typed only after the separate approval. A host-only dry run without an XP-1 directory (exit 0, 2026-12-11) is saved as `logs/ar1_dry_run_no_xp1.txt`.

## 3. Target and preconditions

* Target (pinned, not configurable): `tf-qnx` → `127.0.0.1:2222`, user `root`; `ssh_config` sha256 `fa89bf7a…4959`; `known_hosts` sha256 `7ab4afbc…a1c9` (fingerprint `SHA256:2SfGy6rm9mHxk0QHugzvsPsdB9aR1IYE7dTweZBaEA4`).
* **OWNER CONFIRMATION REQUIRED** (inherited from XP-1, section 5 of `XP1_APPROVAL_PACKET.md`): port 2222 may be forwarded to the original VM or to the recovery clone; the pins cannot distinguish them. Confirm which VM is running before approving anything.
* A complete, accepted XP-1 record (`ssh_rc=0`, last line `## end`, `openssl`/`chmod`/`ls`/`wc` present, openssl self-test hash, `ls -A OK`, `wc -l OK`, `tf-blocker ABSENT`, age ≤ 24 h, same pins). Without it `--execute` stops with exit 13.
* Host files: `timer_probe2` sha256 `64c8eec2…8b74` (56456 bytes) in `/c/tf-qnx/build/blocker_prepared`; `probe_remote.sh` sha256 `0c21d874…7b64` (9430 bytes). Any difference stops with exit 9.

## 4. Effects, failure behaviour, evidence

* Guest changes, in order: (1) one ssh: precheck, then `mkdir /tmp/tf-blocker`; (2) two scp copies; (3) one ssh: `chmod 755` on the two files, `openssl dgst -sha256` on both, `ls -A` of the directory. Nothing else is created or changed. No `sudo`, no system setting, no process started.
* Success needs both guest hashes to equal the pins and the directory listing to be exactly the two names; the script then prints `DEPLOY OK`.
* On any failure it stops at once, retries nothing, deletes nothing. A partial copy stays and a later run refuses (directory not empty) until you decide on cleanup. The exact cleanup command (remove the two files, then `rmdir`) is printed, not run.
* Exit codes: 0 ok; 1 step failed; 9 usage / host file / hash; 12 forbidden environment; 13 XP-1 evidence; 14 guest precheck refused; 15 pinned identity; 30 no approval variable; 31 evidence directory.
* Evidence: `results/qnx-gate/<TS>_ar1_min_v2/deploy.txt`, `SHA256SUMS`.
* Duration: three short ssh/scp exchanges; host timeouts 60 / 120 / 120 / 60 s. A runtime figure has **not been measured**.

## 5. Exclusions (not approved by this packet)

XP-1 itself, AR-3 R1–R4, CI-1, CI-2, XP-1b, XP-2, running `timer_probe2` or the wrapper, starting `timefenced`, `tracelogger`, copying `c4_matrix` or `s11_apply`, any VM change.

## 6. Known limits

* The deployed wrapper is only exercised on the guest by R1; AR-1-min proves the bytes arrived, not that they work.
* `ls -A`, `wc -l`, `chmod 755`, `openssl dgst -sha256` and `mkdir` behaviour on QNX 8.0 is assumed; XP-1's `## flag checks` and `## openssl self-test` lines test two of these before AR-1-min is allowed.
* No independent external audit of this revision was performed (none authorised).

## 7. Approval

Required, separate, and not given: "approve AR-1-min". Until then no part of this packet may be run against the guest.
