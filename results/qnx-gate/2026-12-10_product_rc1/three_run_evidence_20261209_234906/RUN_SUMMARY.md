# Three-run evidence suite: RC1 (authorised, 1 vCPU, disposable guest)

Environment (identical for the three runs): QNX `8.0.0 2026/10/30-09:10:05EDT x86pc x86_64`, **1 vCPU** (one `Processor` line, VBoxManage `cpus=1`),
VirtualBox 7.2.22r175245 on Windows 11, **NEM / Windows Hypervisor Platform** backend (VBox.log: "HMR3Init: Attempting fall back to NEM: VT-x is not available"),
guest `timefence-qnx`. Source revision: `source_manifest_final.sha256` (the repo has no commits). Binaries: `build_final/` (qcc `-Werror`, 0 warnings);
each run's `deploy.log` shows the 13 deployed files hash-verified on both sides (local = guest).
Command per run: `scripts\windows\run_product_tests_qnx.ps1 -BuildDir build_final -OutDir run<N> -Runs 1 -TimeoutSec 1200` (each run is its own harness invocation, so
the label inside every run directory is `run1`; the directory is the run number). Host: `scripts\check_run_anomalies.sh run<N>` after each run.
Guest clock (UTC): run1 18:24:21-18:28:38, run2 18:29:37-18:33:54, run3 18:34:22-18:38:39 (about 4 min 17 s each). Exit status of the runner: 1 in all three
(it returns nonzero when any check is FAIL; 3 FAIL per run, all pre-registered, see below). Raw output: `run<N>/suite_run1/` (98 files each), `run<N>_console.txt`.

## 1. Harness execution status: COMPLETE, CLEAN

* 3 of 3 runs completed (`SUITE_DONE`), 0 INCOMPLETE, 0 NOT RUN among the registered scenarios except S9 (IPC priority inheritance: not implemented in the harness; **NOT RUN**).
* Target unit tests (5 binaries on QNX, 24 check groups) PASS in every run.
* Stop-condition checklist (`run<N>/anomaly_check.txt`): **no stop condition in any run**: no unexpected daemon exit, no guest hang, no watchdog event, every
  daemon shutdown clean with `restore failures=0` (the S8-KILL daemon is SIGKILLed by design), 0 platform errors, only harness-created hogs enrolled, no test process left on
  the guest, `/dev/timefence` removed, exactly 1 processor.
* Totals over the 72 recorded results (3 x 24): PASS 39, INFO 24, FAIL 9, INCOMPLETE 0. Every check has the same status in all three runs.

## 2. Governor operational status (this platform only)

* Control path: resmgr nodes, modes, root-only ctl, non-root refused, malformed/over-limit commands refused (I1-I5 PASS x3).
* Accounting, event-driven budget pulses, window roll, MODIFY at next window (S4: 49 windows at 20 % and 46-47 at 40 %), late-thread demotion (S7: 10 threads in one enforcement),
  detection and re-demotion of a thread that re-raises its priority (S5: 182-187 LEAK events, DETECTED not prevented), SIGTERM restore of demoted threads to the exact
  original priorities (S8: `1r 1r` to `40r 30r`) all PASS x3.
* Limits observed, not defects hidden: SIGKILL of the daemon leaves demoted threads at priority 1 (S8-KILL); children of an enrolled process are not enrolled (S6, 0 members);
  adaptive mode does not limit an otherwise idle CPU (S3: about 96.5 % utilisation by design); hard mode holds a 20 % hog near 24.4-25.1 % (limit 30.0-37.3 %).
* Governor CPU cost: 0.20-0.80 % of one CPU across windows 200 ms down to 20 ms (S10, INFO).

## 3. Frozen scenario acceptance (criteria unchanged, no tuning)

| criterion (pre-registered) | r1 | r2 | r3 | verdict |
|---|---|---|---|---|
| S1 adaptive 25 %/10 ms: victim miss <= 10 permille | 884 | 902 | 904 | **FAIL x3** |
| S1 hard 25 %/10 ms: victim miss <= 10 permille | 895 | 881 | 897 | **FAIL x3** |
| S1 control (no TimeFence): miss >= 500 permille (meaningful test) | 905 | 908 | 905 | PASS x3 |
| S2 hard 100 ms: p99 overshoot <= 2 ms | 10.26 ms | 9.66 ms | 9.56 ms | **FAIL x3** |
| S3, S4, S5, S7, S8-TERM, I1-I5 | PASS | PASS | PASS | PASS x3 |

Repeatability: **S1 and S2 fail every time, with tight spread**: S1 miss permille adaptive 884-904 (spread 20), hard 881-897 (spread 16), versus a limit of 10 and a control
of 905-908, i.e. at the 10 ms window the governor made essentially no difference to the victim (hog utilisation about 73 % against a 25 % budget). S2 p99 9.56-10.26 ms
(p50 5.29-5.59 ms, max 9.8-16.2 ms), against a 2 ms limit. The single earlier harness-debug pass (not one of the three) gave S1 906/902 and S2 p99 15.99 ms: same verdicts.
Informational at 100 ms (not pre-registered): adaptive victim miss 404-409, hard 271-273 permille (hog 29.5-30.2 % utilisation), also stable.
Cause (consistent with, but not proven by, these runs): earlier characterisation of this guest showed CPU-timer expiry arriving 5-19 ms late (spike B6; ENV_TIMER_GRANULARITY_NOTES.txt),
which is as large as the 10 ms window and larger than the 2 ms overshoot limit. These numbers are properties of this VirtualBox/NEM guest and must not be quoted as QNX or native-hardware performance.

## 4. Overall release readiness: NOT claimed

* Not release-ready on the pre-registered S1/S2 criteria: they FAIL here, repeatably. No claim of "within budget at 10 ms windows" or "bounded overshoot <= 2 ms" is made.
* Platform scope: 1 vCPU only. **No multi-core claim**: the 2-vCPU guest stalls timers (BLOCKED, `2026-12-10_2vcpu_timer_diag`). Native hardware never tested.
* Supportable statement, unchanged: *Bounded, event-driven CPU-overrun control for enrolled workloads.* For windows of about 100 ms on this guest the governor demonstrably
  limits a hog (hard mode ~25-30 %) and restores cleanly; at 10 ms it does not, and the evidence says so.
* Open: S9 NOT RUN; `patchset806` aggregate not registered (user-only action); governor mutation equivalents documented (2); S6 children not enrolled; SIGKILL cannot restore.

## Anomalies and notes (all of them)

* Before these runs: guest hang after an ad-hoc debug script (VM reset, cause not established, did not recur); a 3-run suite launch made before the startup report was approved, aborted when noticed (`../ABORTED_NOTE_suite_3runs.txt`);
  three S8 test-script defects fixed in the harness (poll starvation, poll/window aliasing, KILL daemon that exited ~16 ms after start in one run and did not recur: cause not established).
* During the three runs: none.
