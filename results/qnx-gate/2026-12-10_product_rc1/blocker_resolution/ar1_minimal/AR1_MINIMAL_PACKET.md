# AR-1-min: minimal guest deployment (timer_probe2 + probe_remote.sh), and AR-3 as a separate approval

**Nothing in this document has been executed on a guest.** The wrapper fix and host-only tests do not deploy or run a target probe. `timefenced` and the governor were never started. Status: *NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.* Evidence from target probes is not an acceptance criterion and cannot by itself prove a root cause.

Paths below are relative to `timefence/`. `BR=results/qnx-gate/2026-12-10_product_rc1/blocker_resolution`, `AR1=$BR/ar1_minimal`. Commands run from Git Bash in the `timefence` directory.

## 1. What changed compared with the original AR-1

| | Original AR-1 (`deploy_to_guest.sh`) | AR-1-min (`deploy_ar1_min.sh`, new) |
|---|---|---|
| Files copied to the guest | `c4_matrix`, `timer_probe2`, `probe_remote.sh` | **`timer_probe2`, `probe_remote.sh` only** |
| `c4_matrix`, `s11_apply` | `c4_matrix` copied; `s11_apply` never | **neither is copied** |
| Guest directories created | `/tmp/tf-blocker` and `/tmp/tf-blocker/out` | `/tmp/tf-blocker` only (`out/<label>` is created by `probe_remote.sh` itself, line 21 `mkdir -p "$OUT"`) |
| Existing files on the guest | silently overwritten | **refused** (`AR1_TARGET_EXISTS`, nothing copied) |
| Host-side check before copying | file exists | file exists **and sha256 equals the canonical value** |
| Dry-run text | partly abbreviated (`<the three files>`, `ssh ...`, `cksum /tmp/tf-blocker/*`) | prints every exact command, every file and permission change, and the cleanup |
| Execute gate | none in the script (approval is procedural) | needs `AR1_APPROVED=AR-1` in the environment, and a new `--evidence-dir` |
| Evidence | `deploy.txt` made by hand from the printed output | `deploy.txt` + `SHA256SUMS` written by the script into a new directory |

The original `deploy_to_guest.sh`, `run_one.sh` and all binaries are unchanged. The guest wrapper at `$BR/prepared/target_scripts/probe_remote.sh` is now the tested v2 implementation; its updated hash is listed in section 3. The earlier dry-run checksum in `$BR/APPROVAL_REQUESTS.md` was refreshed to match it.

## 2. What I found inspecting `deploy_to_guest.sh` and its dry-run output

Recorded dry-run output (from `$BR/APPROVAL_REQUESTS.md`, not re-run):
```
files to copy (host cksum):
  3073910737 40728 c4_matrix
  243745138 56456 timer_probe2
  3560225619 9430 probe_remote.sh
DRY RUN (nothing executed). Would run:
  ssh -F "C:/tf-qnx/keys/ssh_config" -o BatchMode=yes tf-qnx 'mkdir -p /tmp/tf-blocker/out'
  scp -F "C:/tf-qnx/keys/ssh_config" -o BatchMode=yes <the three files> tf-qnx:/tmp/tf-blocker/
  ssh ... 'chmod 755 /tmp/tf-blocker/c4_matrix /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; cksum /tmp/tf-blocker/*'
```

| # | Finding (file:line of `deploy_to_guest.sh`) | Consequence for the minimal packet |
|---|---|---|
| F1 | Line 13 hard-codes `files=("$bd/c4_matrix" "$bd/timer_probe2" "$here/probe_remote.sh")`; there is no option to drop one. | The original cannot do a minimal deployment. It is left untouched and a new script was written. |
| F2 | **No dependency on `c4_matrix` or `s11_apply` is demonstrated.** `timer_probe2.c:304` only `fork()`s itself (no `exec`, `system`, `popen`, `dlopen`); `probe_remote.sh:14` lists `c4_matrix` only as an allowed tool *name*, and `:19-20` checks `-x` of the **selected** tool only; `run_one.sh` the same. The ELF needs `libc.so.6` and `libgcc_s.so.1` (guest system libraries), nothing from `/tmp/tf-blocker`. | `c4_matrix` is needed only by AR-2 (C4 matrix), which is not requested here; `s11_apply` only by AR-8. |
| F3 | The dry-run prints `cksum /tmp/tf-blocker/*` (all files in the directory) but the real command (line 25) cksums three named files. The dry-run is therefore not an exact preview. | The new dry-run prints the exact remote commands. |
| F4 | Line 23 creates `/tmp/tf-blocker/out`, which no step needs in advance. | Not created by AR-1-min. |
| F5 | Line 24 passes absolute `C:/...` paths to `scp`. Whether this OpenSSH build treats `C:` as a host name was **not verified**. | The new script runs `scp` from inside each source directory with a relative file name (the pattern `run_one.sh` already uses for the download). |
| F6 | No check that the binary is the canonical one; it only compares the guest copy with whatever file is on the host. | New script verifies sha256 against the canonical value first (wrong build directory → exit 9, no ssh). |
| F7 | Overwrites existing guest files without notice. | Refused. |
| F8 | On a failure of the third `ssh` (line 25) the host temp file `/tmp/tf_deploy_cksum.$$` is left behind. | New script uses no temp file. |
| F9 | `cksum` is a 32-bit CRC. | It detects transfer damage, not tampering; the host-side sha256 check (F6) covers the source side. Stated as a limitation. |

## 3. Files and hashes preserved

| File | sha256 | cksum (POSIX) | In AR-1-min? |
|---|---|---|---|
| `timer_probe2` (identical in `build_trial_6` and `C:\tf-qnx\build\blocker_prepared`) | `64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74` | `243745138 56456` | **copied** (verified by the script before copying) |
| `probe_remote.sh` (corrected v2 at `$BR/prepared/target_scripts/`, including QNX shell `field()` fix) | `0c21d874df8bccf752fd141a8ae2ff5623c7ef4017bf3898939d96d627397b64` | `3560225619 9430` | **copied** (verified by deployment pin) |
| `c4_matrix` | `d6df62427822a901c2a2b00f5aac74496278edccb064e45b9dac934e526c4f54` | `3073910737 40728` | not copied |
| `s11_apply` | `0db7d89d370adb6bba298d9e341459a220a897b002d79dd24d05ffc5e336a7e3` | | not copied |
| `deploy_to_guest.sh` (original, unused) | `7ba1c50ffc41d2b1ab41c2fd9521bd1b9e15bb2c62070e00d25a38872a71a4e6` | | not used |
| `run_one.sh` (used by AR-3) | `cbbd652a5fed3174768c63ac7353b2eaa2da5c4eda362ea76c611589a84eebb3` | | not copied (host-side) |

New files (this packet adds only these, in `$AR1/`):

| File | Bytes | sha256 |
|---|---:|---|
| `deploy_ar1_min.sh` | 7250 | `987747c3ca9c638efe8d0a38b6898723aa0cb9a03d8c5534f240ba493ef8576a` |
| `test_deploy_ar1_min.sh` | 11603 | `9819512b43e80716f05963258f1d7cdadbde462de5af3a1b3abf6e56393f59ba` |
| `mutation_check_ar1_min.sh` | 2432 | `f210e9425f27cefe1ec5a9e7dc868c18605f3746a8e3037ed81f7af6e9981168` |

## 4. Packet AR-1-min: deployment only

| # | Item | |
|---|---|---|
| 1 | Purpose | Put the two files that AR-3 (and the untraced controls of CI-2) need onto the guest. No hypothesis. **It runs nothing.** |
| 2 | Exact dry-run command (host only; calls neither `ssh` nor `scp`) | `bash $AR1/deploy_ar1_min.sh --dry-run --build-dir C:/tf-qnx/build/blocker_prepared` |
| 3 | Exact deployment command | `AR1_APPROVED=AR-1 bash $AR1/deploy_ar1_min.sh --execute --build-dir C:/tf-qnx/build/blocker_prepared --evidence-dir results/qnx-gate/<YYYYMMDD_HHMMSS>_ar1_deploy` (the evidence directory must not exist; the script creates it). I will set `AR1_APPROVED` only after your explicit "approve AR-1-min", for this one invocation. |
| 4 | Permissions | The existing ssh login (key `C:/tf-qnx/keys/ssh_config`, `BatchMode`). No sudo, no new user, no system or timer setting. |
| 5 | Runtime / size | Seconds; about 56 kB + 3 kB copied; four connections in total (ssh, scp, scp, ssh); `timeout 60`/`120` on each. |
| 6 | Snapshot / backup | None needed (only `/tmp`). The baseline snapshot is untouched. The guest is not rebooted, reset or cloned. |
| 7 | Evidence | `results/qnx-gate/<ts>_ar1_deploy/deploy.txt` (plan, each step's output, the guest `cksum` and `ls -l`, `DEPLOY OK`/`DEPLOY FAILED`) and `SHA256SUMS`. |
| 8 | Stop conditions | Any ssh/scp error, `AR1_TARGET_EXISTS`, `AR1_MKDIR_OK` missing, a `cksum` mismatch, wrong host sha256. First anomaly: stop, keep the evidence, **no retry**, report. |
| 9 | Risks | **Low.** About 60 kB in `/tmp`; unverified: that this guest's `sshd` accepts `scp` uploads (OpenSSH 10 `scp` uses the SFTP protocol; earlier project scripts use `scp`, but I did not verify an upload to this guest). If it fails, that is an honest result; I will not switch to legacy `scp -O` or any other method without your approval. |

### Exact dry-run output expected
Composed from the script's text with the recorded hashes and cksums (the real dry-run was **not** run; the format was produced by the host test on fixture files and the fixture values replaced). `<BUILD_DIR>` is `C:/tf-qnx/build/blocker_prepared`; `<PREPARED_DIR>` is `…/blocker_resolution/ar1_minimal/../prepared/target_scripts` as Git Bash prints it.

```text
AR-1 MINIMAL deployment plan (guest alias: tf-qnx)
host files (sha256 verified against the canonical values):
  64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74  timer_probe2     (cksum 243745138 56456)   from <BUILD_DIR>
  0c21d874df8bccf752fd141a8ae2ff5623c7ef4017bf3898939d96d627397b64  probe_remote.sh  (cksum 3560225619 9430)   from <PREPARED_DIR>
NOT copied: c4_matrix, s11_apply.
guest changes, in order (nothing is started or executed from /tmp/tf-blocker):
  1. ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'if [ -e /tmp/tf-blocker/timer_probe2 ] || [ -e /tmp/tf-blocker/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK'
       creates directory /tmp/tf-blocker only if neither target file exists; stops with AR1_TARGET_EXISTS otherwise
  2. (cd "C:/tf-qnx/build/blocker_prepared" && timeout 120 scp -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes timer_probe2 tf-qnx:/tmp/tf-blocker/)
     (cd "<PREPARED_DIR>" && timeout 120 scp -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes probe_remote.sh tf-qnx:/tmp/tf-blocker/)
       creates two files: /tmp/tf-blocker/timer_probe2 and /tmp/tf-blocker/probe_remote.sh (mode as created by sftp, made explicit in step 3)
  3. ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && ls -l /tmp/tf-blocker'
       permission change: chmod 755 on exactly those two files; then cksum of both and a directory listing (read-only)
  4. host: compares each guest 'cksum size' with the host values above; prints DEPLOY OK or DEPLOY FAILED
privileges: the existing ssh login only (key file C:/tf-qnx/keys/ssh_config); no sudo, no new user, no system setting.
host files created in --execute mode: <evidence-dir>/deploy.txt and <evidence-dir>/SHA256SUMS (directory must be new).
cleanup (optional, NOT run by this script): ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'rm /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; rmdir /tmp/tf-blocker'
DRY RUN COMPLETE: nothing executed. ssh and scp were NOT called. This does not prove the guest accepts these commands.
```

### Every remote change (the complete list)

| Step | Remote command (exact) | Creates / changes | Reversible by |
|---|---|---|---|
| 1 | `if [ -e /tmp/tf-blocker/timer_probe2 ] \|\| [ -e /tmp/tf-blocker/probe_remote.sh ]; then echo AR1_TARGET_EXISTS; exit 3; fi; mkdir -p /tmp/tf-blocker && echo AR1_MKDIR_OK` | directory `/tmp/tf-blocker` (if absent). Reads two paths. | `rmdir /tmp/tf-blocker` |
| 2a | `scp … timer_probe2 tf-qnx:/tmp/tf-blocker/` (run from the build directory) | file `/tmp/tf-blocker/timer_probe2` (56 456 bytes) | `rm` |
| 2b | `scp … probe_remote.sh tf-qnx:/tmp/tf-blocker/` (run from the prepared directory) | file `/tmp/tf-blocker/probe_remote.sh` (3 172 bytes) | `rm` |
| 3 | `chmod 755 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && cksum /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh && ls -l /tmp/tf-blocker` | **permission change:** mode 755 on exactly those two files. `cksum` and `ls -l` only read. | `chmod 644` or `rm` |
| cleanup (optional, **not run** by the script) | `rm /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; rmdir /tmp/tf-blocker` | removes exactly what AR-1-min created (`rmdir` refuses if anything else, e.g. CI-1's `ci0/`, is inside; that is intended) | |

Host side, `--execute` only: a new directory `<evidence-dir>` with `deploy.txt` and `SHA256SUMS`. Dry-run creates nothing.

### Confirmation: no governor, daemon or test is started
* The guest verbs used are `[ -e ]`, `echo`, `exit`, `mkdir -p`, the sftp write by `scp`, `chmod`, `cksum`, `ls -l`. A test asserts the remote command text contains no other verb and the script contains no `kill`, `rm -r`, `reboot`, `shutdown`, `slay`, `nohup`, `on -p`, `tracelogger` or `timefenced`.
* The files become executable (755) but **neither is run**. The first execution of `timer_probe2` is AR-3, which needs its own approval (section 6).
* Each ssh login naturally starts the usual `sshd` session shell; nothing persists after it ends. `timefenced`, `/dev/timefence`, `qconn`, the timer configuration and the kernel are not touched.

### Host test of the new script (no guest contact)
`bash $AR1/test_deploy_ar1_min.sh` under bash 5.2.21 (WSL), fake `ssh`/`scp` on `PATH`, fixture files, temp dir removed (`TEMP_DIR_REMOVED=yes`): **151 checks, 0 failed.** `bash $AR1/mutation_check_ar1_min.sh`: **16 mutants, 16 killed, 0 survived** (adds `c4_matrix` to the copy; removes the approval gate, the existing-target check, either checksum comparison, either sha256 check, the dry-run guard; `chmod 777`; an `out/` directory; an absolute scp source; ignores a failing step or the return code; skips the second copy). Covered: dry-run calls nothing and creates nothing; every approval-gate refusal; exact call order and exact command text; scp run with relative names from the right directory; each failure stops with the exact number of calls (no retry); CRLF from the guest; `TF_GUEST` override.
Limits: the fakes cannot show how the real guest `sshd`, `sftp` or `ksh` behave; the script was tested under bash, not under Git Bash itself (it uses `timeout`, `sha256sum`, `cksum`, `awk`, `tr`, `grep`, which the existing driver scripts already use); a dry-run does not prove the guest will accept the commands.

## 5. Review of the CI-0 approval packets (`CI0_APPROVAL_REQUESTS.md`)

Not edited (their hashes are recorded in `CI0_INTEGRITY_REPORT.md`); the corrections below supersede the text there.

| # | Finding | Correction |
|---|---|---|
| R1 | Packet 3 says AR-1 copies `c4_matrix`, `timer_probe2` and `probe_remote.sh`. | Superseded by AR-1-min (two files). `c4_matrix` is not needed by any CI-0 packet. |
| R2 | **Defect in Packet 2 (CI-2): the `u_idle` and `tr_idle` rows use `--probe cpu-xproc --load idle`, which `timer_probe2` rejects at start-up** (`p2_core.h:117`: "cpu-xproc needs --load spin (an idle process never reaches a CPU-time budget)"). The traced idle row would waste a tracelogger window and end with probe exit status non-zero (wrapper exit 24); the untraced one would be reported as a tool failure. The same arguments appear in `CI0_DRY_RUN_OUTPUT.md` (the dry-run itself is unaffected, the wrapper does not validate probe arguments). | The idle rows must use `--probe mono --load idle`; the spin rows (`--probe cpu-xproc --load spin`) are valid. Corrected lines: `… run_one.sh timer_probe2 u_idle 120 <dest> --probe mono --load idle` and `… trace --label tr_idle … -- /tmp/tf-blocker/timer_probe2 --probe mono --label tr_idle --limit 120 --load idle`. The CI-2 "idle vs spin" comparison then contrasts a plain monotonic timer when idle with the CPU-time timer under a spinner; adding a `--probe mono --load spin` traced row is a design choice for you. I will fold this into `CI0_APPROVAL_REQUESTS.md` only if you ask, because that changes a hashed deliverable. |
| R3 | CI-2's prerequisite "AR-1 has deployed `timer_probe2` and `probe_remote.sh`" is satisfied by AR-1-min. CI-1/CI-2 deployments use `/tmp/tf-blocker/ci0/` and `mkdir -p` the parent, so the order CI-1 → AR-1-min (or the reverse) does not conflict (AR-1-min only refuses if the two target **files** exist). | none |
| R4 | `ci0_host.sh` has an environment approval gate (`CI0_APPROVED`); `run_one.sh` (AR-3, untraced controls) has **none**: its separation from AR-1 is procedural only. | I will not run `run_one.sh` without a separate "approve AR-3" from you. I did not change `run_one.sh`. |
| R5 | Recommended order "AR-1 → CI-1 → AR-3 → CI-2" stays valid with AR-1-min in place of AR-1. | none |

## 6. Packet AR-3: execution (separate approval, not covered by AR-1-min)

**Approving AR-1-min does not approve AR-3, CI-1, CI-2, AR-2 or any other run.** AR-3 is the first step that executes a deployed file. Prerequisite: AR-1-min ended with `DEPLOY OK`.

| # | Item | |
|---|---|---|
| 1 | Purpose | Does a **plain** monotonic timer show the same 0-10 ms lateness as the CPU-time timer on the 1-vCPU guest, and does adding kernel entries (`--exits`) change it (H1 versus H2/H4)? Not an acceptance criterion; cannot prove a root cause. |
| 2 | Exact commands (one invocation per row, in this order; run only after approval; `<ts>` chosen at execution) | `TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 p2a_mono_idle 120 results/qnx-gate/<ts>_timer_probe2 --probe mono --load idle` then `… p2a_mono_spin 120 … --probe mono --load spin`, `… p1_cpu_xproc_spin 120 … --probe cpu-xproc --load spin`, `… p2a_mono_spin_exits 120 … --probe mono --load spin --exits`. All four argument sets pass `p2_core.h` validation. Dry-run of any row: add `--dry-run` as the first argument (host only; prints the three command lines, contacts nothing). |
| 3 | Guest side effects | Per row `/tmp/tf-blocker/out/<label>/` (identity, procs before/after, pids, raw output, stderr, status); one `timer_probe2` process, a spinner child at SCHED_RR 5 in the spin rows, up to two helper threads, a priority-55 PID-only watchdog. **The single vCPU is busy at a low priority during the spin rows** (whether `sshd` runs above that was not checked, so an ssh session may feel slow). Each row about 10-20 s of its 120 s limit. |
| 4 | Permissions | Existing ssh login, as root (the program sets the scheduling policy of its own children only). |
| 5 | Watchdogs | tool `alarm(120)` + 112 s monotonic deadline; guest watchdog kills only the recorded PID after 130 s; host `timeout 180`; `pidin` leftover check. |
| 6 | Evidence | `results/qnx-gate/<ts>_timer_probe2/<label>/` with `SHA256SUMS`, `host_driver.txt` verdict. |
| 7 | Stop conditions | non-zero tool exit, `WATCHDOG_FIRED`, `CLEANUP_FAIL`, a TimeFence process seen, missing end marker, ssh/scp error. The first anomaly stops the sequence; nothing is retried. |
| 8 | Cleanup | Built in; optional removal of one row's guest files: `ssh … 'rm -r /tmp/tf-blocker/out/<label>'`. The guest is not rebooted or reset. |
| 9 | Risks | **Low to moderate**: responsiveness of the 1-vCPU guest in the spin rows; no persistent change. Unverified until the first run: that `libgcc_s.so.1` and `libc.so.6` are loadable (a loader error would end row 1 harmlessly with a non-zero status), and the `on`/`pidin`/`sleep` utilities and `pidin ar` layout that `probe_remote.sh` uses. CI-1's read-only step 3 would show these first if you want them confirmed before AR-3. |

You may approve AR-3 as a whole, or row by row (for example only `p2a_mono_idle` first, the least intrusive row).

## 7. What I am waiting for
Two **separate** answers. Nothing is run, deployed or contacted until each is given:
1. **AR-1-min**: approve the deployment (dry-run first, then the real command), or ask for changes.
2. **AR-3**: approve all four rows, selected rows, or hold until after CI-1.

Open decisions that are yours: whether to fold correction R2 into `CI0_APPROVAL_REQUESTS.md`; the CI-2 row set after R2; whether CI-1 comes before AR-3.
