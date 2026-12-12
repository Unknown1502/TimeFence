# PROBE_WRAPPER_TEST_REPORT: probe_remote.sh self-match defect (Phase 1)

Written for: the TimeFence engineering lead and anyone deciding whether the wrapper can be trusted on the guest.

Status: NOT RELEASE-READY — BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS. Host-only tests with fakes. **Host tests are not target validation**, and section 6 shows why that matters.

## 1. The defect

v1 tested for a stale probe with `pidin ar | grep -Eq '[c]4_matrix|[t]imer_probe2'`. `pidin ar` lists every process with its full argument vector, including the wrapper itself (`sh /tmp/tf-blocker/probe_remote.sh timer_probe2 <label> …`). The pattern therefore matched the wrapper's own line, every run ended `STALE_PROBE_PROCESS` (exit 4), and no probe could ever start. Evidence: the real guest listings in `tests/fixtures/real_*.txt` are byte copies of earlier guest evidence; the earlier guest runs ended exit 4 for this reason.

## 2. The fix (v2, `scripts/target/probe_remote.sh`, sha256 `0c21d874df8bccf752fd141a8ae2ff5623c7ef4017bf3898939d96d627397b64`)

* Identity comes from function `pscan`, an `awk` scanner over the `pidin ar` layout (`pid Arguments` header, then `<pid> <argv…>`). A **probe** is a process whose argv[0] **basename** is exactly `timer_probe2` or `c4_matrix`; a **TimeFence process** is `timefenced`, `tf_hog`, `tf_periodic` or `tf_ipc`. Later arguments are never searched, so the wrapper (argv[0] = `sh`) and any text mentioning a tool name cannot match.
* The listing is **unusable and the run is refused (exit 6)** when `pidin` fails, the file is missing or empty, there is no header, a line has no leading pid, pid 1 is absent, a pid is duplicated, or a pid has no arguments (ambiguous). Nothing is guessed.
* A watchdog is started first and must prove it is alive (ready file within 5 s) or the probe never starts (exit 7). Before `kill -9` it re-reads `pidin ar` and signals only if the recorded `pid:tool` is still listed; a recycled PID, an unusable listing or a tool mismatch leaves a note and signals nothing.
* Exit codes: 2 args, 3 mkdir, 4 stale probe, 5 TimeFence process or `/dev/timefence`, 6 listing unusable, 7 watchdog start failed, 8 output directory exists.

## 3. Fixtures (`tests/fixtures/`, built by `tests/make_fixtures.sh`)

| Fixture | Origin | Expected `pscan` result |
|---|---|---|
| `real_busy_rep1_procs_before.txt` (sha256 `639d9c58…`) | byte copy of historical guest evidence | `STATUS=OK` no probe, no TimeFence |
| `real_idle_rep1_procs_after.txt` (`4f7288e6…`) | byte copy of historical guest evidence | same |
| `synth_wrapper_self` | real listing + the wrapper's own line mentioning `timer_probe2` | OK, **no probe** (the regression) |
| `synth_probe_running`, `synth_multiple` | real listing + probe line(s) | the probe(s), exact pids |
| `synth_similar_text` | `timer_probe2.bak`, `timer_probe2x`, arguments naming a tool | no probe |
| `synth_timefence_present` | `timefenced`, `tf_hog` | TF list |
| `synth_no_header`, `synth_garbage_line`, `synth_no_pid1` | malformed | `MALFORMED_NOHEADER` / `MALFORMED_LINES` / `MALFORMED_NO_PID1` |
| `synth_dup_pid`, `synth_pid_no_args` | PID reuse / ambiguity | `AMBIGUOUS` |
| `synth_empty`, `synth_header_only` | empty | `EMPTY` |
| `synth_crlf`, `synth_truncated_at_line` | line-ending and truncation | OK |

The synthetic files are derived from the real listing; they are labelled synthetic and no real-guest status is claimed for them. `tests/fixtures/EXPECTED_PSCAN.txt` holds the exact expected line for each.

## 4. Test suite (`tests/test_probe_remote.sh`)

The wrapper runs from a sandbox copy in which only the `BASE=` and `DEVTF=` lines differ (verified by a check); fake `pidin`, `on`, `sleep` and probe programs sit first on `PATH`; `sleep 1` is modelled as 0.2 s and `sleep 5` can be made to fail on the n-th call. Groups: **A** `pscan` on every fixture (exact output); **B1** wrapper self-line is not stale; **B3–B6** stale probe / TimeFence detection before start; **B20** `/dev/timefence` present; **B7–B8** unusable listings fail closed; **B9** watchdog start failure is fatal before the probe starts; **B10** watchdog fires on a hung probe after verifying identity; **B11** PID reuse: recorded PID listed under another program → nothing signalled; **B12** listing unusable at fire time → nothing signalled; **B13a/b** `sleep 5` failing at once (wrapper sees a dead watchdog → exit 7) or mid-run (watchdog stops, no signal, `WATCHDOG_NOTE WD_SLEEP_FAILED`, documented limitation); **B14–B16** post-run checks; **B17–B19, B21** argument validation; **C** static properties (only `kill -9` of a verified PID and `kill -0` of the watchdog; no `pkill`/`killall`/`slay`/`reboot`/`rm -r`/`nohup`/`tracelogger`; every `rm` is limited to this run's prefix; no grep of `pidin ar` output). Three checks were added outside this sprint at 13:17: the deployed copy equals the remediation copy (`cmp`), and `field()` returns the right value for `PROBES` and `TF`.

On the readiness probe: the watchdog waits 1 s, creates `<prefix>.wd_ready`, then polls for the stop file with `sleep 5`. The 1-second readiness step prevents the parent from accepting a watchdog whose sleep implementation is broken. It does **not** guarantee a later `sleep 5` works; that is tested separately (B13a/b).

## 5. Results (host only)

| Shell × awk | Command | Exit | Result | Output / error file |
|---|---|---|---|---|
| dash × gawk | `TEST_SH=/bin/dash TEST_AWK=gawk bash ./test_probe_remote.sh` (WSL `kinwise-ubuntu`) | 0 | `checks=150 failed=0` | `logs/probe_remote_tests_dash_gawk.out` / `.err` (empty) |
| dash × mawk | same, `TEST_AWK=mawk` | 0 | `checks=150 failed=0` | `logs/probe_remote_tests_dash_mawk.out` / `.err` |
| bash × gawk | `TEST_SH=/bin/bash` | 0 | `checks=150 failed=0` | `logs/probe_remote_tests_bash_gawk.out` / `.err` |
| bash × mawk | same | 0 | `checks=150 failed=0` | `logs/probe_remote_tests_bash_mawk.out` / `.err` |

Mutation results are in `MUTATION_REPORT.md`. Earlier in the sprint, with the same fixtures, the suite showed 144–148 checks and one stale-pin interaction after the wrapper was edited outside this sprint (section 6); both are explained in `INTEGRITY_REPORT.md`.

## 6. What the host tests did not catch (real-QNX evidence from outside this sprint)

Records written at 13:06–13:25 on 2026-12-11 (`approved_ar3_cpu_xproc_20261211_1313`, `…_1320`, `approved_ar1_complete_20261211_1313/AR1_WRAPPER_UPGRADE.txt`; not produced by this sprint) show that on the guest the **first** v2 run (wrapper sha256 `be11abb3…`) ended `STALE_PROBE_PROCESS` although `scan_before` reported `STATUS=OK PROBES=- TF=- UNIDENT=-`: the QNX shell evaluated the parameter-expansion version of `field()` wrongly and returned the key text instead of the value. `pscan` itself parsed the real QNX `pidin ar` correctly. `field()` was then rewritten with `awk`, the guest copy replaced, and the second run ended `verdict=OK` (watchdog ready, 26 polls, 160 samples, 0 missed). Lessons recorded here: (1) dash and bash passing says nothing about the QNX shell; (2) the awk-based `field()` is now covered by two host checks, but they run on dash/bash too; (3) that second run is the only on-guest observation that the wrapper, whose own argument vector names `timer_probe2`, was not counted as a probe (`scan_before` and `scan_after` both `PROBES=-`); the idle control R1 has still not run.

## 7. Limits

* The v1 wrapper bytes (sha256 `c8b7f6cf…35e9`) are no longer on disk: the file at `blocker_resolution/prepared/target_scripts/probe_remote.sh` was replaced by the v2 content outside this sprint, so a RED run against the actual v1 file is not possible. The regression is covered by mutant M01 (reinstates the v1 grep and fails 24 checks) and by the real evidence of the earlier exit-4 runs.
* A probe started through an interpreter or under a different file name is not recognised (argv[0] is what the process reports, not a verified executable path).
* A watchdog that dies after being accepted leaves the probe protected only by the tool's own alarm.
* `/dev/timefence` is tested through a substituted path constant, not the real device node.
* No independent audit was run.
