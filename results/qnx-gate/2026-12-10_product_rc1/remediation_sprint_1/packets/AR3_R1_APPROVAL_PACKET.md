# AR3_R1_APPROVAL_PACKET (revision 2): one idle-control run of timer_probe2

Written for: the TimeFence owner / engineering lead.

**Status: NOT APPROVED. Nothing here has been executed.** This packet requests nothing by itself. It describes one future action that needs your separate, explicit approval ("approve AR-3 R1"); no such approval exists, and approving XP-1 or AR-1-min does not imply it. The earlier packet `decision_review/AR3_APPROVAL_PACKETS.md` is kept unchanged as history. R2, R3 and R4 are **not** prepared here and are not covered.

**R1 is an idle control and first-use smoke test only. It does not discriminate between hypotheses.** An idle run says what the timer does with nothing competing; R2 and the XP-2 experiment are still needed to separate the candidate causes.

## 0a. Context change after drafting (read before approving)

Activity **outside this sprint** (evidence directories under `results/qnx-gate/2026-12-10_product_rc1/`: `approved_ar1_*`, `approved_ar3_cpu_xproc_20261211_1313` and `_1320`, written 13:06–13:25 on 2026-12-11) records a guest deployment and two runs of `timer_probe2 --probe cpu-xproc --load spin` through the wrapper: the first ended `STALE_PROBE_PROCESS` before any probe started (the QNX shell evaluated the old `field()` parameter expansion wrongly, although `pscan` had parsed the real `pidin ar` correctly), the second, after `field()` was rewritten and the guest wrapper replaced (sha256 `0c21d874…7b64`), ended `verdict=OK` (160 samples, 0 missed, status `exit_code=0`, watchdog ready with 26 polls). That is the only evidence that the wrapper works on QNX; this sprint did not produce or verify it, and it does not cover the `mono idle` arguments R1 uses. Consequences for R1:

1. **The runner's precondition cannot be met as things stand.** `scripts/ar3_r1_run.sh` demands evidence written by `deploy_ar1_min_v2.sh --execute` (`deploy.txt` ending `DEPLOY OK` with the pinned hashes and a recorded guest `uname`/BootTime). The existing deployment was made by another script and its evidence has a different format; the runner would stop with exit 13. Nothing was changed to bypass this: loosening the gate is a new reviewed change, not a convenience.
2. Whether R1 is still worth running after the cpu-xproc result is an owner decision. This sprint takes no position.
3. The new `field()` is awk-based (it was written outside this sprint) and is covered by two host checks added at the same time; the host shells used here are dash and bash, not the QNX shell.

## 1. Revision record

| Item | Revision 1 (`decision_review/AR3_APPROVAL_PACKETS.md`, R1 section) | Revision 2 (this file) |
|---|---|---|
| `BR` variable | used in command blocks without being defined | **not used**; every block defines `RS`, `XP1D`/`AR1D`, `TS` itself |
| Watchdog timing | wrong poll count / duration in the text | **26 polls × 5 s = 130 s** for a 120 s limit (formula `(limit+10+4)/5`), tool alarm 120 s, host `ssh` timeout 180 s; stated in the dry-run output and tested |
| Watchdog start | failure not fatal | **fatal and visible**: the watchdog is started first and must create a ready file within 5 s and still be alive; otherwise `WATCHDOG_START_FAILED`, exit 7, and the probe never starts |
| Signalling | could signal a recycled PID | before `kill -9` the watchdog re-reads `pidin ar` and signals only if the recorded `pid:tool` is still listed (tool = argv[0] basename); otherwise it signals nothing and writes a note |
| Stale-process test | matched the wrapper's own command line (every run → exit 4) | matches argv[0] basename only; unusable listing → exit 6, fail-closed (see `PROBE_WRAPPER_TEST_REPORT.md`) |
| Target | alias from environment (`TF_GUEST`) and bare `ssh`/`scp` | **pinned** identity and absolute binaries as in AR-1-min; `AR1_*`, `AR3_*` (except `AR3_R1_APPROVED`), `XP1_*`, `TF_GUEST` refused (exit 12) |
| Runner | `run_one.sh` (no approval gate, any tool/arguments) | **`scripts/ar3_r1_run.sh`**: R1 only (tool, limit and arguments are constants; no way to request `--load spin` or another probe) |
| Label | free text | must match `^p2a_mono_idle_[0-9]{8}_[0-9]{6}$`; the guest output directory must not exist |
| Verdict | partial | OK only if ssh rc 0, scp rc 0, status first line `exit_code=0`, none of the failure notes, `# EXIT_STATUS=0`, ≥ 1 summary line, 0 missed samples; **all** anomalies are collected and printed |

`run_one.sh` and `deploy_to_guest.sh` (in `blocker_resolution/prepared/target_scripts/`) are not modified by this sprint.

Test references (host only, fakes, no guest): `tests/test_ar3_r1_run.sh` (151 checks: dry-run content, refusals, precheck mismatches, an end-to-end chain with the real v2 wrapper under fake `pidin`/`on`/`sleep`, watchdog failure and hung-probe cases; dash and bash), `tests/test_probe_remote.sh` (150 checks × dash/bash × gawk/mawk), `tests/mutation_ar3_r1_run.sh` (28 mutants), `tests/mutation_probe_remote.sh` (38 mutants); logs `logs/ar3_r1_tests_dash.out`, `logs/ar3_r1_tests_bash.out`, `logs/probe_remote_tests_*.out`, `logs/mutation_*.out`. The chain test self-skips (printing `SKIPPED`) where the host `openssl` rewrites `/tmp` paths (Git Bash); it ran in WSL.

## 2. Exact command (copy and paste; run only after approval and only once section 0a item 1 is resolved)

```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
RS=results/qnx-gate/2026-12-10_product_rc1/remediation_sprint_1
AR1D=$(ls -d results/qnx-gate/*_ar1_min_v2 | sort | tail -n 1)
echo "AR-1-min evidence directory: $AR1D"
TS=$(date -u +%Y%m%d_%H%M%S)
bash $RS/scripts/ar3_r1_run.sh --dry-run --deploy-evidence "$AR1D" --label p2a_mono_idle_${TS} --dest-dir results/qnx-gate/${TS}_ar3_r1
AR3_R1_APPROVED=AR-3-R1 bash $RS/scripts/ar3_r1_run.sh --execute --deploy-evidence "$AR1D" --label p2a_mono_idle_${TS} --dest-dir results/qnx-gate/${TS}_ar3_r1
```

`RS`, `AR1D` and `TS` are defined inside the block and the same `TS` is used for the label and the destination. The dry run verifies the pinned host files and the AR-1-min evidence and prints the plan; it calls neither ssh nor scp. Only the last line contacts the guest, and the `AR3_R1_APPROVED=AR-3-R1` prefix may be typed only after the separate approval.

## 3. What the run does

* **P1, one read-only ssh (timeout 60 s):** `openssl` present; `uname -a` and BootTime equal the AR-1-min record; `/tmp/tf-blocker` is a real directory (not a symlink); `out/<label>` does not exist; `openssl dgst -sha256` of the two deployed files equals the pins; the directory lists only `timer_probe2`, `probe_remote.sh` and (optionally) `out`. Any difference stops the run before the wrapper starts.
* **P2, one ssh (host timeout 180 s):** `sh /tmp/tf-blocker/probe_remote.sh timer_probe2 <label> 120 /tmp/tf-blocker/out/<label> --probe mono --load idle`. The wrapper refuses to start if `pidin ar` is unusable, a probe or TimeFence process is listed, or `/dev/timefence` exists; it starts the priority-55 watchdog first; the tool has its own 120 s alarm.
* **P3, one scp (timeout 90 s):** collects `/tmp/tf-blocker/out/<label>/*` into the new destination directory; `SHA256SUMS` of what arrived is written after the verdict.

## 4. Target, preconditions, effects

* Target (pinned, not configurable): `tf-qnx` → `127.0.0.1:2222`, user `root`; same config / known_hosts hashes as XP-1. **OWNER CONFIRMATION REQUIRED** (original VM or recovery clone on port 2222): see `XP1_APPROVAL_PACKET.md` section 5.
* Preconditions: the owner's approval; a valid AR-1-min v2 evidence directory (section 0a item 1); the guest not rebooted since (BootTime check); no probe, `timefenced`, `tf_hog`, `tf_periodic`, `tf_ipc` process and no `/dev/timefence`.
* Effects on the guest: creates `/tmp/tf-blocker/out/<label>/` with the wrapper's files (`.identity`, `.scan`, `.procs_before/after`, `.raw`, `.stderr`, `.status`, `.pids`, `.probe_pid`, `.wd_ready`, `.watchdog_out`, possibly `.wd_procs`, `.watchdog_fired`, `.watchdog_note`), runs `timer_probe2 --probe mono --load idle` for about 120 s of wall time at most (code reading only: the probe is expected to finish much sooner; **no figure has been measured**), runs a short `sleep 5` loop watchdog. No daemon, no governor, no tracer, nothing outside the output directory is created or changed.
* Host: a new directory with the collected files, `plan.txt`, `host_driver.txt`, `p1_output.txt`, `ssh_stdout.txt`, `scp_stdout.txt`, `SHA256SUMS`.

## 5. Failure behaviour

Nothing is retried, killed by name, deleted or rebooted. Exit codes: 0 verdict OK; 1 anomaly or step failed; 9 usage / bad label; 12 forbidden environment; 13 AR-1-min evidence not acceptable; 14 guest precheck refused; 15 pinned identity; 30 no approval variable; 31 destination problem. If the wrapper's watchdog cannot be started the probe is never started (exit 7 inside the wrapper → ssh rc non-zero → verdict ANOMALY). A watchdog that dies after being accepted leaves the probe protected only by its own alarm (documented limitation). Cleanup (not run; owner decision): `rm -r /tmp/tf-blocker/out/<label>`; the exact command is printed by the dry run.

## 6. Exclusions

R2, R3, R4, XP-1, XP-1b, XP-2, CI-1, CI-2, `--load spin`, `c4_matrix`, `timefenced`, `tracelogger`, any VM or host setting. Approving R1 does not approve any of them.

## 7. Known limits

* The R1-specific arguments (`--probe mono --load idle`) have not run on QNX in the evidence available to this sprint; the cpu-xproc run used different arguments.
* QNX shell behaviour is not covered by the host tests (dash/bash only); the `field()` incident in section 0a is the proof that this matters.
* `openssl`, `ls -A`, `sed`, `head`, `pidin info` output on the guest are assumed in P1; AR-1-min (if it ever runs) and XP-1 would have tested a subset.
* No independent external audit of this revision was performed (none authorised).

## 8. Approval

Required, separate, and not given: "approve AR-3 R1". Until then no part of this packet may be run against the guest.
