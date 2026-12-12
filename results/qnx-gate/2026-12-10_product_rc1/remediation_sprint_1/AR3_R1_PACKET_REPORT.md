# AR3_R1_PACKET_REPORT (Phase 3)

Written for: the TimeFence engineering lead and the owner who would approve AR-3 R1.

Status: NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS. R1 was **not run**. R2, R3 and R4 were **not prepared**. The revised packet is `packets/AR3_R1_APPROVAL_PACKET.md`; the old `decision_review/AR3_APPROVAL_PACKETS.md` is unchanged.

**R1 is an idle control and first-use smoke test only.** It does not discriminate between hypotheses; R2 and XP-2 are still needed for that.

## 1. Requirement → result

| Requirement | Result | Evidence |
|---|---|---|
| `BR` defined in every command block | The new packet does not use `BR` at all; every block defines its own `RS`, `AR1D`, `TS` (same `TS` for label and destination) | packet section 2 (read the block; the shell variables are all assigned inside it) |
| Correct watchdog timing and durations | probe alarm 120 s; watchdog 26 polls × 5 s = 130 s (`(120+10+4)/5 = 26`); host ssh timeout 180 s; precheck ssh 60 s, scp 90 s. Wrapper code computes the poll count, the dry-run prints the same numbers, and the tests assert both | `test_ar3_r1_run.sh` A (dry-run text), `test_probe_remote.sh` B (polls in `.pids`), mutants M25, M26, R27 |
| Watchdog start failure visible and fatal before the probe starts | wrapper starts the watchdog first, requires a ready file within 5 s and a live process; otherwise `WATCHDOG_START_FAILED`, exit 7, probe never launched; the runner then reports ANOMALY (ssh rc ≠ 0, status line) | `test_probe_remote.sh` B9, B13a; `test_ar3_r1_run.sh` E; mutants M18–M21, R12, R13, R18 |
| No signal to a reused PID | the watchdog re-reads `pidin ar` and kills only if `pid:tool` is still listed with the tool as argv[0] basename | B10, B11, B12; M22, M23, M27, M28 |
| Explicit target identity | pinned absolute binaries, config and known_hosts hashes, explicit `-o` options, same block as AR-1-min (a test compares the two blocks); `AR1_*`, `AR3_*` (except the approval variable), `XP1_*`, `TF_GUEST` refused | `test_ar3_r1_run.sh` C; R20, R22–R25 |
| Bounded execution | tool alarm, watchdog, host `timeout` on every ssh/scp; nothing retried | A, E; R26, R27 |
| Unique label | `^p2a_mono_idle_[0-9]{8}_[0-9]{6}$`; guest `out/<label>` must not exist (precheck and wrapper both); host destination must not exist | C, D; R02, R11, R19 |
| R1 only | tool, limit and arguments are constants; there is no option to pass `--load spin` or another probe | `test_ar3_r1_run.sh` C; R21 |
| Do not prepare R2–R4, do not run R1 | satisfied | – |

## 2. What the end-to-end test does

`tests/test_ar3_r1_run.sh` runs the real runner and the real v2 wrapper against fakes: the pinned `ssh`/`scp` execute the guest command text locally inside a sandbox where `/tmp/tf-blocker` is a temporary directory; `pidin`, `on`, `sleep` and the probe are fakes; the process listing is the **real historical guest listing plus the wrapper's own command line** — the situation that broke v1. Cases: A dry-run content and no calls; B success chain; C gates (approval, labels, evidence, environment, existing destination); D guest-precheck refusals (wrong uname, wrong BootTime, wrong hashes, extra files, existing label) where the wrapper must never start; E run-time anomalies (status file, watchdog failure, hung probe killed by the verified-PID watchdog, missed samples, no summary line, scp failure) which must never be reported OK.

## 3. Results (host only)

| What | Command | Exit | Result | Files |
|---|---|---|---|---|
| R1 chain, dash | `TEST_SH=/bin/dash bash ./test_ar3_r1_run.sh` (WSL) | 0 | `checks=151 failed=0 skipped=0` | `logs/ar3_r1_tests_dash.out` / `.err` |
| R1 chain, bash | `TEST_SH=/bin/bash bash ./test_ar3_r1_run.sh` (WSL) | 0 | `checks=151 failed=0 skipped=0` | `logs/ar3_r1_tests_bash.out` / `.err` |
| R1 chain, Git Bash | same | see `REGRESSION_REPORT.md` | the chain self-skips (host `openssl` rewrites `/tmp`); reported as SKIPPED, never as passed | – |
| Mutants | `TEST_SH=/bin/dash bash ./mutation_ar3_r1_run.sh` | see `MUTATION_REPORT.md` | 28 mutants | `logs/mutation_ar3_r1_run.out` |

Wrapper tests (150 checks × 4 shell/awk combinations) are in `PROBE_WRAPPER_TEST_REPORT.md`.

## 4. Why a new runner (and `run_one.sh` untouched)

`blocker_resolution/prepared/target_scripts/run_one.sh` (sha256 `cbbd652a…`) uses bare `ssh`/`scp`/`timeout`, honours `TF_GUEST`, has no approval gate and accepts any tool and arguments. Making it safe would change a general-purpose script that other work uses, so R1 got its own R1-only runner `scripts/ar3_r1_run.sh`. The older script is not modified.

## 5. Estimates (code reading, **not measured**)

The probe's own loop is expected to finish well inside its 120 s alarm (about 0.74 s per the code; end-to-end about 3–10 s including ssh set-up and scp). These numbers come from reading the code and must not be quoted as observed.

## 6. Context change and blockers

1. **The runner demands AR-1-min v2 evidence** (`deploy.txt` ending `DEPLOY OK`, same pins, guest uname/BootTime recorded). The guest was deployed by another route outside this sprint, so that evidence does not exist and the runner would stop with exit 13. Nothing was loosened. Options for the owner (not decided or implemented here): clean the guest and run AR-1-min v2 as designed; or commission a reviewed, small change that lets the runner accept a verified existing deployment.
2. **Whether R1 is still wanted** after the cpu-xproc result recorded outside this sprint (`approved_ar3_cpu_xproc_20261211_1320/AR3_ANALYSIS.md`) is the owner's call.
3. **Real-QNX note:** that outside run is the only evidence of the wrapper working on QNX (watchdog ready, 26 polls, 160 samples). It used `--probe cpu-xproc --load spin`, not R1's `--probe mono --load idle`. It also exposed a QNX-shell incompatibility that the dash/bash tests could not see (`PROBE_WRAPPER_TEST_REPORT.md`, section 6).
4. OWNER CONFIRMATION REQUIRED (port 2222: original VM or recovery clone) is inherited from XP-1.

## 7. Documentation fix still open

The header comment of `scripts/ar3_r1_run.sh` still says "First anomaly => verdict ANOMALY"; the code accumulates **all** anomalies (mutant R28 guards that). The comment is stale, not the behaviour; it will be corrected once the mutation run no longer depends on the file text (see `IMPLEMENTATION_REPORT.md`).

## 8. Unverified

QNX acceptance of any command in P1/P2/P3; the `mono idle` run itself; `openssl` on the guest; QNX shell behaviour of the wrapper beyond what the outside run showed; no independent external audit.
