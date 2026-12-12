# Candidate QNX validation report

Date: 2026-12-11  
Scope: isolated `candidate_s1_rollover_fix`; frozen production binaries and evidence were not modified.

## Executive result

The rollover-debt candidate was compiled for QNX 8.0 x86_64 with `-Wall -Wextra -Werror`; all six deployed artifacts matched their local SHA256 hashes. The target governor regression suite passed **2,965 checks with 0 failures**. The three primary scenarios and a clean Adaptive retry ran sequentially with SSH responsive throughout.

Current debt-revision results: Adaptive S1 **106 permille** (clean-harness retry; the earlier completed run measured 116), Hard S1 **76 permille**, and S2 p99/max **8.548023/8.937147 ms**. S1 and S2 all **FAIL** their unchanged acceptance limits. The current measurements are lower than the historical pre-debt candidate's 905/910 permille, but these diagnostic runs use SSH-safe priority overrides and are not an apples-to-apples acceptance qualification.

Latest strict-build target validation (10 seconds each): Adaptive S1 **93 permille**, Hard S1 **53 permille**, and S2 p99 **9.194822 ms**; all exceed the frozen limits. Each S1 trial covered 1,000 periodic jobs; S2 covered 99 windows. The workload priorities were victim 20 / hog 30; the harness ran under a priority-55 supervisory shell. Treat results as diagnostic, not native or full acceptance qualification.

The current VM remains **VirtualBox NEM/WHP, not HM**, with a **10,741,500 ns** GIP update interval (`u32UpdateHz=93`). S2 still exceeds 2 ms; these results neither prove NEM is the sole cause nor qualify another backend. Frozen binaries/evidence and acceptance thresholds were not modified. No Windows/VM settings or frozen product source were changed.

Follow-up candidate-only observability added debt-adjusted `WINDOW d=` and per-job CSV, with no enforcement logic change. Strict builds and host/QNX tests passed. Earlier direct-priority launch attempts stalled SSH and were recovered without valid run artifacts; the completed bounded trials below used the priority-55 supervisory shell. No frozen production source, binaries, or evidence were modified.

## Acceptance comparison

| Criterion | Frozen baseline | Limit | Pre-debt candidate (historical) | Rollover-debt candidate (historical) | Latest strict-build target validation |
|---|---:|---:|---|---|---|
| Adaptive S1 victim-miss rate | 884, 902, 904 permille | <=10 permille | **FAIL — 905 permille** (1,000 jobs) | **FAIL — 106 permille** (106/1,000 jobs; clean retry; initial run 116) | **FAIL — 93 permille** (93/1,000; 10 s) |
| Hard S1 victim-miss rate | 895, 881, 897 permille | <=10 permille | **FAIL — 910 permille** (1,000 jobs) | **FAIL — 76 permille** (76/1,000 jobs) | **FAIL — 53 permille** (53/1,000; 10 s) |
| S2 overshoot | 10.26, 9.66, 9.56 ms p99 | <=2 ms p99 | **FAIL — p99 10.189761 ms; max 21.437272 ms** (99 windows) | **FAIL — p50 0.233104 ms, p95 7.011607 ms, p99 8.548023 ms, max 8.937147 ms** (99 windows) | **FAIL — p50 0 ms, p95 6.663480 ms, p99 9.194822 ms, max 9.508553 ms** (99 windows; 10 s) |

The current debt revision improves the measured miss rates and overshoot relative to the earlier candidate run, but every current value remains above its limit. The current S2 p99 is lower than the 10.7415-ms GIP interval; this does not establish that the NEM backend is harmless or identify a single latency source. Frozen baseline results remain unchanged and failing.

## Current rollover-debt revision: build and controlled run

- Build output: `build/qnx/debt-fix/x86_64/`; QNX SDP 8.0, `gcc_ntox86_64` (GCC 12.2.0), flags `-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g`.
- Strict builds passed with empty compiler diagnostic logs: `timefenced`, `target_test_governor`, `tf`, `tf_hog`, and `tf_periodic`. The daemon uses candidate core/accounting/platform sources; the existing product entry point and workload sources were compiled read-only.
- QNX target regression result: **2,965 checks, 0 failures**, including delayed-pulse debt carry, debt repayment, and idle-reactivation tests. Raw output: `results/qnx_debt_fix/debt-20261211-r1/target_test_governor.log`.
- The host regression suite also passed **2,965 checks, 0 failures**; both targeted mutation tests were killed. Logs: `results/unit_test.log` and `results/mutation_test.log`.
- Guest candidate directory: `/tmp/timefence-candidate-s1-debt-20261211-r1`. Host/guest hashes matched for the five binaries and harness. The actual build/deployment hashes are recorded in `build/qnx/debt-fix/x86_64/debt-fix-deployment.sha256`.
- Deployed artifact SHA256 values:

| Artifact | SHA256 |
|---|---|
| `timefenced` | `e6c2b6d1e177eaaaa6945fb57f66d1822497d8d9a1a8448e3b46657afd220c80` |
| `tf` | `81eb29550b6ccafc4d901595912b63bad3fed543b54aa6a17f52900fcc29aa53` |
| `tf_hog` | `0b72e659ed26cb9467da08417166922bfef238a6f755bea92bebc737526fbc66` |
| `tf_periodic` | `6a132cea042f426462c89d49dc8ddf28472b0d2ece1bb992700ed6d1eab08a03` |
| `target_test_governor` | `0affaf20c0371a5f66e3229ede9feeee1c97949c07ac82af9201dd2d0dd776c8` |
| `product_suite_candidate.sh` | `7b86eafbed6c4b031ec34523212d8e1284e6579bf4d7e0d91eeb8ae07647b713` |
- Test harness path selection is configurable through `TF_TEST_DIR`; the isolated guest run used that unique directory. It does not overwrite the baseline harness path.

Workload controls were identical across the three primary scenarios and the clean Adaptive retry: 10-second duration, 55-second guest timeout bound, 35-second workload watchdog, one workload at a time, and TCP/SSH responsiveness probes every 3 seconds. SSH remained responsive at every recorded probe. S1 used 10-ms windows, 25% budget, a 10-ms-period/2-ms-work periodic victim at priority 2, hog worker priority 9, daemon priority 40, and enforcement priority 1. S2 used hard mode, 100-ms windows, 25% budget, a priority-9 hog, and no periodic victim. The priority override is deliberately not the frozen absolute 20/30 configuration; measurements remain diagnostic and cannot be claimed as strict frozen-workload acceptance.

Raw run directories, including suite/event logs, per-window overshoots, workload output, and result lines:

| Run | Raw result and event files |
|---|---|
| Adaptive S1 | `results/qnx_debt_fix/debt-20261211-r1/suite_debt_adaptive_clean/s1_adaptive.periodic` (1,000 jobs, 106 misses; 10.6%); `s1_adaptive.events`. The earlier complete run is retained under `suite_debt_adaptive/` (116 misses). |
| Hard S1 | `results/qnx_debt_fix/debt-20261211-r1/suite_debt_hard/s1_hard.periodic` (1,000 jobs, 76 misses; 7.6%); `s1_hard.events` |
| S2 hard | `results/qnx_debt_fix/debt-20261211-r1/suite_debt_s2/s2_hard.overshoot` (99 windows; p50 233,104 ns, p95 7,011,607 ns, p99 8,548,023 ns, max 8,937,147 ns); `s2_hard.events` |

The first Adaptive invocation completed its scenario and wrote `SUITE_DONE` and full results (116 misses), but returned shell status 126 because of a trailing CRLF artifact at the end of the harness. The harness was normalized to LF and Adaptive was repeated under a separate run tag; the clean 106-miss result is used in the acceptance table, and both logs are retained. The host recomputed S2 quantiles from the pulled overshoot samples using the harness's percentile indexing. `results/qnx_debt_fix/debt-20261211-r1/SHA256SUMS.txt` covers the collected raw files and run metadata. Before every run, `pidin ar` confirmed `timefenced` absent; post-run inspection also confirmed the test daemon/workloads had exited. The NEM backend and GIP interval were read-only checked during this run.

## Observability candidate and original-priority S1 validation

The candidate event schema now records `d=<debt-adjusted overshoot_ns>` on each `WINDOW` event. Existing `a` (current-window CPU), `b` (budget), and `c` (flags) remain unchanged. The event formatter emits the new field; enforcement, accounting, and timer decisions were not changed by this observability patch. The candidate S1 harness now enables per-job CSV output and adds a no-governor `s1_control` scenario. The comparison was prepared for the original priorities: victim 20, hog worker 30; 10-ms period, 2-ms work, 10-ms window, 25% budget.

- Strict QNX build: daemon, CLI, workloads, and target tests built with `qcc -Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g`; compiler logs are empty.
- QNX target governor tests: **2,975 checks, 0 failures**, including a regression asserting that `WINDOW d=` formats the 1-ms debt-adjusted excess.
- Host Clang 19 strict build/tests: **2,975 checks, 0 failures**. Targeted host mutation tests both killed the deadline-postponement and debt-discard mutants. The installed Windows Clang package lacks `clang_rt.asan.lib`, so this host run did not include ASan/UBSan; QNX target validation was run separately.
- Six deployed candidate artifacts passed host/guest SHA256 verification. Local deployment hashes: `build/qnx/observability-s1/x86_64/observability-deployment.sha256`.
- Raw host-side test outputs and attempt status: `results/observability-s1/s1-original-priorities-20261211/`.

The corrected watchdog harness SHA256 is `90470385b40661eaa5401678d5a54f6aafe245ce978e0faba0603cd0e4cd4974`. Earlier direct-priority launch attempts stalled SSH; they were recovered using the authorized VM poweroff/reboot path and produced no valid run artifacts. The completed bounded trials below were then run sequentially through `on -p 55 sh` as a supervisory shell, while the actual victim and hog workload priorities remained 20 and 30. Each trial used `SECS=5`, file-backed output, and `sync` before reporting completion. The priority-55 supervisory shell is a measurement condition and limits interpretation to diagnostic results, not strict acceptance qualification.

The earlier timed-out attempts had no valid logs or metrics and are not included in the results below. The successful cases were run only after confirming the guest was clean.

The VM was hard-powered off and rebooted under the previously authorized recovery procedure between failed launch attempts. Final inspection found the VM running, TCP `127.0.0.1:2222` reachable, SSH responsive, and no `timefenced`, `tf_hog`, or `tf_periodic` process in `pidin ar`. It remains in NEM/WHP with GIP interval `10,741,500 ns`; no VM or Windows settings changed. Pre-recovery VBox logs are retained under `results/observability-s1/s1-original-priorities-20261211/bounded-retry-20261211/`.

### Latest bounded trials

Read-only backend verification before the trials: the VM was running with one vCPU; `VBox.log` reports `HM: ... VT-x is not available`, NEM "Snail" mode, `u32UpdateHz=93`, and `u32UpdateIntervalNS=10741500`. `showvminfo` reports HPET off and APIC/IOAPIC on. No backend, VM, or Windows settings were changed.

Trial configuration: 5-second scenario duration; 10-ms victim period / 2-ms work; 10-ms S1 window and 25% budget; victim priority 20, hog priority 30; candidate daemon priority 40 and enforcement priority 1. S2 used hard mode, 100-ms window, 25% budget, and no periodic victim. The `s1_control` case has no TimeFence daemon. Before each scenario, `pidin ar` showed no candidate workload or `timefenced`; after each successful scenario, the logs were synced and no candidate workload remained. A priority-55 supervisory shell was used for the harness; do not treat these as native or full-duration acceptance results.

| Scenario | Sample/result | p99 response or overshoot | Maximum | Other measured values | Verdict |
|---|---:|---:|---:|---|---|
| No-governor control | 500 jobs; 405 misses (810 permille) | Response 4,979,259,594 ns | Response 5,011,139,362 ns | Hog utilization 99.0% | Informational control |
| Adaptive S1 | 500 jobs; 50 misses (100 permille) | Response 14,926,961 ns | Response 17,686,370 ns | Max start-late 15,685,741 ns; hog 78.9%; governor CPU 0.61% | **FAIL** (limit <=10 permille) |
| Hard S1 | 500 jobs; 15 misses (30 permille) | Response 12,836,275 ns | Response 14,097,813 ns | Max start-late 12,096,061 ns; hog 21.8%; governor CPU 0.38% | **FAIL** (limit <=10 permille) |
| S2 hard | 50 windows | Overshoot p50 36,092 ns; p95 6,708,309 ns; p99 10,885,133 ns | 10,885,133 ns | Threshold 2,000,000 ns | **FAIL** |

These short trials show Adaptive and Hard still above the S1 miss threshold and S2 well above the p99 threshold on NEM/WHP. The no-governor control itself misses 810 permille with the same 20/30 workload priorities. This comparison does not isolate the remaining S1 misses to governor logic versus guest timer/scheduling effects. The measured S2 p99 is close to the 10.7415-ms GIP update interval, but this correlation does not prove NEM/WHP is the sole cause. Re-test on HM or another qualified backend is still required; no S1/S2 acceptance criterion passes based on this run.

Raw guest logs and CSVs were pulled to `results/observability-s1/s1-original-priorities-20261211/bounded-retry-20261211/`. The directory contains the four `suite_bounded_*` run directories, the S2 raw overshoot samples, and `SHA256SUMS.txt`; **all 28 collected raw files match their guest-side SHA256 hashes**. Run-specific result lines and event/CSV artifacts are in:

- `suite_bounded_control_prio55/suite_bounded_control_prio55/` (no-governor control).
- `suite_bounded_adaptive_5s/suite_bounded_adaptive_5s/` (Adaptive S1).
- `suite_bounded_hard_5s/suite_bounded_hard_5s/` (Hard S1).
- `suite_bounded_s2_5s/suite_bounded_s2_5s/` (S2 events and overshoot samples).

Final guest check: TCP `127.0.0.1:2222` reachable, SSH responsive, and `pidin ar` showed no `timefenced`, `tf_hog`, or `tf_periodic` process. The VM remains running in NEM/WHP; no Windows/VM settings were changed.

### Fresh strict build and 10-second target validation

The candidate was rebuilt into the separate `build/qnx/validation-20261211/x86_64/` directory using QNX SDP 8.0 / GCC 12.2.0. The flags were `-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g`. The candidate daemon/platform/core, CLI, workloads, and target governor test all compiled with exit code 0 and no diagnostics. The QNX target regression suite passed **2,975 checks, 0 failures**.

The six files deployed to isolated guest directory `/tmp/timefence-candidate-validation-20261211-r2` were SHA256-verified host-to-guest:

| Artifact | SHA256 |
|---|---|
| `timefenced` | `8659181bce9bf4b15b078547171caf997ef5099f98d285c079e117a11a279853` |
| `tf` | `c87c02d76a91fb61bfb996be5df5b35ac1463364da357352ee943bbe92f5dd1a` |
| `tf_hog` | `0b72e659ed26cb9467da08417166922bfef238a6f755bea92bebc737526fbc66` |
| `tf_periodic` | `6a132cea042f426462c89d49dc8ddf28472b0d2ece1bb992700ed6d1eab08a03` |
| `target_test_governor` | `d5f864afb94381713986073b3de4c444d5ff137a56d1ab4853b1cb0773763850` |
| `product_suite_candidate.sh` | `90470385b40661eaa5401678d5a54f6aafe245ce978e0faba0603cd0e4cd4974` |

The three workloads ran sequentially for 10 seconds each at victim priority 20 and hog priority 30, with 10-ms period / 2-ms work, 10-ms S1 window, and 25% budget. S2 used hard mode, 100-ms window, 25% budget. The harness supervisory shell ran at priority 55; this is a diagnostic runner condition and means these are not strict production-configuration acceptance results. Per-job CSV/event/summary logs were written on the guest and synced after each scenario.

| Criterion | Measured result | Limit | Status |
|---|---:|---:|---|
| Adaptive S1 | 93/1,000 misses = **93 permille** | <=10 permille | **FAIL** |
| Hard S1 | 53/1,000 misses = **53 permille** | <=10 permille | **FAIL** |
| S2 hard | 99 windows; p50 **0 ns**, p95 **6.663480 ms**, p99 **9.194822 ms**, max **9.508553 ms** | p99 <=2 ms | **FAIL** |

The no-governor 5-second control from the preceding bounded run measured 810 permille missed jobs, showing substantial victim scheduling delay even without TimeFence under this one-vCPU workload. The latest candidate runs reduce misses relative to that control but still fail S1; that does not prove a candidate-only defect or an exact platform cause. S2 p99 is close to the observed 10.7415-ms NEM GIP update interval, which implicates the NEM/WHP timing environment, but correlation is not proof of the timer-delivery component. No qualified non-NEM/HM backend was used. `ClockPeriod` is not installed as a guest shell command, so the QNX clock period was not freshly queried in this validation; do not infer guest tick resolution from VBox GIP alone.

Hard-mode event trace provides a narrower latency boundary: 282 `PULSE` events were followed by 282 `ENFORCE` events. Monotonic event timestamps show pulse-to-enforcement latency p50 **6.247 us**, p95 **13.777 us**, p99 **40.733 us**, max **68.371 us**. At pulse handling, process CPU had exceeded the 2.5-ms budget by p50 **1.893 ms**, p95 **5.568 ms**, p99 **5.911 ms**, max **6.609 ms**. Thus, for observed Hard pulses, the governor's post-pulse enforcement path is short compared with the millisecond-scale overrun; the dominant delay is upstream of or at pulse receipt. These measurements do not split timer expiry/delivery from daemon run-queue scheduling because the trace has no independent kernel timer-expiry timestamp.

Adaptive's trace contained one budget pulse/enforcement and 876 `WINDOW` records with positive carried debt (max debt-adjusted excess **5.496 s**). This is consistent with the candidate's adaptive policy retaining a demoted member and allowing it to consume otherwise-idle CPU while debt remains; the low pulse count alone is not evidence that notifications were lost. It also shows debt continues to grow during these windows, so the S1 victim-miss result remains a failure.

`VBoxManage list vms` showed the other registered QNX profiles powered off; none was verified as a qualified non-NEM backend. The only running target was `timefence-qnx`, in NEM/WHP. The 25 collected run/test files were copied to `results/qnx-validation-20261211-r2/`; every host SHA256 matched the guest-side SHA256 manifest. Build logs, host/guest executable hashes, target test output, and final guest inspection are under `build/qnx/validation-20261211/x86_64/`.

After the final run and watchdog interval, SSH remained responsive and `pidin ar` showed no `timefenced`, `tf_hog`, `tf_periodic`, or pending harness watchdog process. VM settings were not changed; frozen baseline evidence/binaries and acceptance thresholds remain untouched.

## Backend verification (read-only)

- `VBoxManage showvminfo timefence-qnx --machinereadable`: `VMState=running`, `cpus=1`, `hpet=off`, `apic=on`, `ioapic=on`, `x2apic=off`, and NAT forward `127.0.0.1:2222` to guest port 22.
- Latest `VBox.log` at `C:\tf-qnx\vbox\local\vbox_files\timefence-qnx\Logs\VBox.log`: NEM partition initialized; `u32UpdateHz=93`; `u32UpdateIntervalNS=10741500`; `fSupportsTscDeadline=false`.
- Conclusion: **not HM**. The current attempt cannot qualify a native-HM backend.
- The fresh boot log contains no matching `Guru Meditation`, triple-fault, or `VERR_` fatal entry in the inspected records. The prior log ends with the explicitly authorized poweroff; this is not evidence that the earlier SSH stall was a VirtualBox crash.

## Earlier pre-debt QNX build and transfer (historical)

SDK: `C:\Users\prajw\qnx800`, QNX SDP compiler target `gcc_ntox86_64` (GCC 12.2.0).

Flags:

```text
-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g
```

All builds had zero warnings/errors and passed ELF64/x86-64/QNX-interpreter checks:

| Candidate binary | SHA256 |
|---|---|
| `timefenced` | `FA0A884512BCEE2EA4BFF445A09B10A9CBFE46C48785DD9B2CAC1DDBBAE29064` |
| `tf` | `B7A7407F5993B12B35AE7BC9C84DB6450C1BDBF2FA610B9D80525A56C669B756` |
| `tf_hog` | `EBB0939EAB71E91A1D3F7044BAF41D7B1FE28805C5942F459807476DF8D35F15` |
| `tf_periodic` | `20EC3F498705C426F1CF694F5FC08E9118B456499F56C47045872972E658F497` |
| `target_test_governor` | `2F4F8B6F3B78CDCAD811EC6BF515A57EF3D4F308827ACF7076226CEFCCD3DB4F` |

The copied test harness uses the distinct guest directory `/tmp/timefence-candidate-s1-20261211`; its SHA256 is `B35846B4CDD57DDB4CAD24C2C91FF2D2A4C2064D086CFEB733E05FDF5585CB6C`. The regular baseline harness and baseline `/tmp/timefence-rc1` path were not used or overwritten.

The deployment script verified matching local and guest SHA256 values and executable permissions for all six files. The target governor suite output is saved in `results/qnx_target_unit_test.log`:

```text
test_governor: 2913 checks, 0 failures
```

## Earlier recovery and pre-debt QNX runs (historical)

### Recovery and the interrupted run

The recovered partial guest log at `results/recovered_runs/suite_candidate_run1/suite.log` ends immediately after `== scenario s1 ==`; `results.txt` is empty, while `s1_off.periodic` records a 10-second period-10-ms victim at priority 20. No completion marker or candidate acceptance result was written. These artifacts place the interruption in the initial no-governor S1 control case, before candidate-mode measurements.

After the authorized hard poweroff and clean boot, SSH responded. `pidin ar` showed SSHD at priority 10 and `io-sock` at priority 21; no test process remained. The interrupted control harness would run a priority-30 hog, which can outrank both services on this one-vCPU guest. This makes guest CPU/priority starvation the leading explanation for the SSH stall. It is not proven: the pre-poweroff guest thread state was not captured, so an exact guest-side hang mechanism cannot be established. The inspected VBox logs show NEM operation but no matching crash/triple-fault record.

### Separate bounded pre-debt validation runs

Each pre-debt case ran for 10 seconds under a 55-second guest timeout with a 35-second workload watchdog, in its own output directory. SSH was polled during each run and remained responsive. The S1 victim remained higher priority than the hog and than the hog's enforced priority, but absolute priorities were lowered solely in the candidate test harness: victim 2, hog worker 9, candidate enforcement priority 1. S2 used hard mode, 25%/100-ms budget, and a priority-9 hog. These measurements predate rollover-debt accounting.

| Run | Raw result | Raw event stream |
|---|---|---|
| Adaptive S1 | `results/recovered_runs/suite_recovery2_s1_adaptive/s1_adaptive.periodic` — 1,000 jobs, 905 misses; hog utilization 74.9%, governor CPU 0.55% | `results/recovered_runs/suite_recovery2_s1_adaptive/s1_adaptive.events` |
| Hard S1 | `results/recovered_runs/suite_recovery2_s1_hard/s1_hard.periodic` — 1,000 jobs, 910 misses; hog utilization 75.2%, governor CPU 0.48% | `results/recovered_runs/suite_recovery2_s1_hard/s1_hard.events` |
| S2 hard | `results/recovered_runs/suite_recovery2_s2/s2_hard.overshoot` — 99 windows; p50 5,328,994 ns, p99 10,189,761 ns, max 21,437,272 ns | `results/recovered_runs/suite_recovery2_s2/s2_hard.events` |

The S2 quantiles were independently recomputed from the pulled overshoot file using the harness percentile indexing. All pulled files, including the incomplete first run and the initial priority-6/5 retry, are listed in `results/recovered_runs/SHA256SUMS.txt`. The guest's unique candidate `/tmp/timefence-candidate-s1-20261211` tree is retained; no baseline `/tmp` paths were used.

### Interpretation

- These historical pre-debt S1 results were **905/910 permille**; the current debt-revision runs are reported above and measured **106/76 permille** (clean Adaptive retry; initial Adaptive run 116) under the same SSH-safe priority values.
- Historical pre-debt S2 p99 was **10.189761 ms**; current debt-revision S2 p99 is **8.548023 ms**. Both fail the 2-ms limit, and neither run separates NEM timer delivery from guest scheduling.
- The priority override means neither revision is a strict reproduction of the frozen absolute 20/30 workload. Regression suites passing are not S1/S2 acceptance.

## Validation status and safe next step

| Gate | Status |
|---|---|
| Current backend verification | **Complete: NEM/WHP, 10,741,500 ns GIP; not HM** |
| Current debt-revision strict QNX build and transfer | **PASS; all six host/guest hashes match** |
| Current debt-revision QNX target regression | **PASS: 2,965 checks, 0 failures** |
| Current debt-revision host regression/mutations | **PASS: 2,965 checks, 0 failures; both targeted mutants killed** |
| Current debt-revision S1 Adaptive | **FAIL: 106 permille vs <=10** (clean retry; initial run 116) |
| Current debt-revision S1 Hard | **FAIL: 76 permille vs <=10** |
| Current debt-revision S2 p99 | **FAIL: 8.548023 ms vs <=2 ms** |
| Current run artifact collection | **Complete; raw run files collected and SHA256 manifest created** |
| Observability-only candidate build/tests | **PASS: strict QNX build; 2,975 host and 2,975 QNX target checks; both targeted mutations killed** |
| Bounded original-priority no-governor control | **COMPLETE: 500 jobs; 810 permille misses; informational baseline** |
| Bounded original-priority Adaptive S1 | **FAIL: 100 permille vs <=10** (500 jobs; priority-55 supervisory shell) |
| Bounded original-priority Hard S1 | **FAIL: 30 permille vs <=10** (500 jobs; priority-55 supervisory shell) |
| Bounded S2 p99 | **FAIL: 10.885133 ms vs <=2 ms** (50 windows; NEM/WHP) |
| Raw bounded-run artifacts | **COMPLETE: 28 files; guest/host SHA256 values match** |
| Fresh strict QNX candidate build | **PASS: 5 binaries, `-Wall -Wextra -Werror`, zero diagnostics** |
| Fresh QNX target regression | **PASS: 2,975 checks, 0 failures** |
| Latest 10-second Adaptive S1 | **FAIL: 93 permille vs <=10** (1,000 jobs) |
| Latest 10-second Hard S1 | **FAIL: 53 permille vs <=10** (1,000 jobs) |
| Latest 10-second S2 p99 | **FAIL: 9.194822 ms vs <=2 ms** (99 windows, max 9.508553 ms) |
| Fresh build/run artifact verification | **PASS: 6 deployed files and 25 collected run/test files hash-verified** |
| Guest state after trials | **CLEAN: SSH responsive; no candidate daemon or workload processes** |

No frozen acceptance criterion is met. The 10-second results are diagnostic, not production acceptance qualification, and the priority-55 supervisory runner is part of their measurement conditions. The QNX tick is now confirmed at 1 ms. Filtered QNX traces measure the daemon's monotonic deadline-timer path, but do not expose an identifiable per-process CPU-timer expiry; CPU-timer-to-pulse latency therefore remains unmeasured. NEM/WHP remains a strong S2 suspect, not a proven sole cause. Do not patch governor logic or claim native acceptance until the CPU-timer path is measured and an owner-approved HM or qualified non-NEM target has been tested.

## QNX clock and filtered system-trace diagnostics (2026-12-11)

The candidate-only `diagnostics/clock_resolution_probe.c` was built with QNX SDP 8.0 using `-Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g` and executed from an isolated `/tmp` directory. It only queried clock APIs. Results:

| Read-only query | Result |
|---|---:|
| `clock_getres(CLOCK_MONOTONIC)` | 1,000,000 ns |
| `clock_getres(CLOCK_REALTIME)` | 1,000,000 ns |
| `ClockPeriod(CLOCK_REALTIME, NULL, &old, 0)` | 1,000,000 ns, `fract=0` |

This confirms a 1-ms QNX system tick / clock resolution (1000 Hz), not a 10-ms guest tick. It does not characterize VirtualBox host wake-up latency. `pidin info` reported QNX 8.0.0 and one online virtual CPU. The probe source and captured output are `diagnostics/clock_resolution_probe.c` and `results/qnx-trace-20261211/guest_clock_resolution.txt`.

Two bounded, trace-enabled diagnostic runs used the existing candidate harness, original victim/hog priorities 20/30, daemon priority 40, and a priority-55 supervisory runner. Each workload ran for 5 seconds; trace collection used `tracelogger -s 8 -F 1 -b 128 -k 16`. `-F 1` excluded the noisy kernel-call class while retaining system, interrupt, process, thread, and communication events. Both decoded traces had **zero `CONTROL:DROPPED` events**. An initial unfiltered capture had 474 drop markers reporting **5,683,194 dropped events** and is retained but excluded from latency conclusions.

| Run | Trace-enabled workload result | Pulse-time process CPU excess |
|---|---|---|
| Hard S1, 10-ms window / 25% budget | 500 jobs; 23 misses = **46 permille** (diagnostic; still >10) | 139 budget `PULSE` records; p50 **2.072425 ms**, p95 **5.627522 ms**, p99 **6.112662 ms**, max **6.524933 ms** |
| Hard S2, 100-ms window / 25% budget | 50 windows; overshoot p50 **0.380010 ms**, p95 **8.601183 ms**, p99/max **10.971577 ms** (diagnostic; still >2 ms) | 50 budget `PULSE` records; p50 **0.377603 ms**, p95 **8.601183 ms**, p99/max **10.970928 ms** |

The S2 trace-enabled p99 is **1.776755 ms higher** than the latest untraced 10-second p99 (9.194822 ms). This is not a matched comparison and shows that tracing materially perturbed the measured workload; neither run is acceptance qualification.

QNX 8.0 trace decoding identifies `_NTO_TRACE_SYS_TIMER` as a timer-expiry event and `COMM:SND_PULSE_EXE` as a delivered `SIGEV_PULSE`. In both traces, the only `timefenced` timer expiry visible was timer ID 0: **442** expiries in Hard S1 and **50** in S2. Source order identifies ID 0 as the daemon's `CLOCK_MONOTONIC` window-deadline timer, created before the per-member CPU-clock timers. No corresponding per-process CPU-clock timer expiry was identifiable in the trace, despite the candidate's budget-pulse records; the CPU-clock crossing/expiry-to-notification interval therefore cannot be isolated by this capture.

For the **monotonic deadline timer only**, one-to-one trace event pairing measured:

| Stage | Hard S1 p50 / p95 / p99 / max | S2 p50 / p95 / p99 / max |
|---|---|---|
| Timer expiry → `SIGEV_PULSE` delivery | 2.724 / 4.883 / 18.129 / 26.804 us | 4.157 / 9.546 / 20.071 / 20.071 us |
| `SIGEV_PULSE` delivery → pulse receive | 28.622 / 60.608 / 251.514 / 691.299 us | 56.311 / 132.076 / 151.431 / 151.431 us |
| Thread READY → RUNNING | 25.782 / 55.826 / 243.901 / 688.623 us | 51.831 / 115.592 / 146.693 / 146.693 us |

These are elapsed trace-cycle intervals for the monotonic deadline timer and the daemon's shared dispatch/scheduling path, not direct CPU-budget-timer measurements. They show no multi-millisecond delay in that path, but cannot prove the CPU timer has the same expiry latency or explain its pre-pulse CPU excess. The QNX trace does not provide an independent timestamp for the CPU-budget crossing in these runs.

Current backend verification remains **VirtualBox NEM/WHP, not HM**: `VBox.log` reports NEM “Snail” and GIP update interval **10,741,500 ns** (93 Hz); `showvminfo` reports 1 vCPU, HPET off, APIC/IOAPIC on. `systeminfo` says a hypervisor is detected; `Win32_DeviceGuard` reports VBS status 2 and HVCI service ID 2 configured/running. Windows optional-feature inspection requires elevation, and the active boot entry's `hypervisorlaunchtype` was not established. Because the VM remains NEM/WHP, no clean HM/non-NEM acceptance suite was run. See `BACKEND_SWITCH_GUIDE.md` for owner-approved inventory, switch, verification, and exact reversal steps; no host or VM settings were changed.

Raw traces, run logs, guest checksums, and clock-query output are under `results/qnx-trace-20261211/`. Acceptance remains **FAIL** for Adaptive S1, Hard S1, and S2; the filtered trace narrows general daemon dispatch latency but does not resolve the CPU-timer expiry layer.

### Diagnostic evidence finalization

The standalone clock probe binary is retained separately at `build/qnx/clock-trace-20261211/clock_resolution_probe`; its strict-build record and SHA256 are in `results/qnx-trace-20261211/clock_probe_build.txt`. The final read-only backend snapshot, guest process/file inventory, and `SHA256SUMS.txt` are alongside the raw traces. All 25 entries in the manifest were rechecked with no hash mismatches. The VM was responsive over SSH; the diagnostic-only `/tmp/timefence-clock-trace-20261211-2030` directory was removed after confirming the copied evidence. The final guest process listing contained no TimeFence workload, probe, or `tracelogger` process. Windows optional-feature inspection was unavailable without elevation; no host or VM settings were changed.

## Final HM-gated validation attempt (2026-12-11 20:50 local)

The read-only preflight did **not** confirm native HM. `VBoxManage showvminfo timefence-qnx --machinereadable` reports `VMState=running`, `hwvirtex=on`, one vCPU, HPET off, APIC/IOAPIC on, and x2APIC off. `hwvirtex=on` is the VM configuration, not evidence that HM is the active execution engine. The active `VBox.log` states `HM: HMR3Init: Attempting fall back to NEM: VT-x is not available`, followed by `NEM: NEMR3Init: Snail execution mode is active!`; therefore this VM is **NEM/WHP, not HM**. Its GIP timer update interval remains **10,741,500 ns at 93 Hz** (`fSupportsTscDeadline=false`). The guest clock-resolution probe previously measured `CLOCK_MONOTONIC` and `CLOCK_REALTIME` at **1,000,000 ns**; this is the QNX clock resolution, distinct from the host GIP interval.

SSH was reachable and the read-only guest process listing showed no TimeFence workloads. Since the required HM backend is absent, no run is represented as an HM acceptance trial. Results for this attempt:

| Criterion | Frozen baseline | Limit | Final HM-mode result | Status |
|---|---:|---:|---|---|
| Adaptive S1 | 884, 902, 904 permille | <=10 permille | Not measured; blocked because backend is NEM/WHP | **BLOCKED; acceptance remains FAIL** |
| Hard S1 | 895, 881, 897 permille | <=10 permille | Not measured; blocked because backend is NEM/WHP | **BLOCKED; acceptance remains FAIL** |
| S2 p99 | 10.26, 9.66, 9.56 ms | <=2 ms | Not measured; blocked because backend is NEM/WHP | **BLOCKED; acceptance remains FAIL** |

For context only, the latest prior candidate diagnostic run under NEM/WHP measured Adaptive S1 **93 permille**, Hard S1 **53 permille**, and S2 p99 **9.194822 ms**; all failed their limits and are not HM results. Frozen baselines, binaries, thresholds, VM settings, and guest data were not modified. No clean validation run was started because it could not answer the requested HM-mode validation under the observed backend. The active `VBox.log` was in use by VirtualBox during inspection, so it was not copied or hashed.

## Backend and guest recheck (2026-12-11 21:18 local)

The VM was found in `saved` state, then resumed from that saved state without changing VM configuration. `VBoxManage showvminfo` now reports `VMState=running`, `hwvirtex=on`, one vCPU, HPET off, APIC/IOAPIC on, and x2APIC off. The active log still identifies the initialized execution engine as NEM/WHP: `HM: HMR3Init: Attempting fall back to NEM: VT-x is not available`, `NEM: NEMR3Init: Snail execution mode is active!`; the GIP interval is **10,741,500 ns at 93 Hz**, and `fSupportsTscDeadline=false`. `hwvirtex=on` is configuration only and does not mean HM is active. The guest resumed and SSH became responsive; `pidin ar` showed no `timefenced`, `tf_hog`, `tf_periodic`, candidate probe, or `tracelogger` process. No validation workload was started.

Host-side evidence still shows a hypervisor detected by `systeminfo` and `Win32_DeviceGuard` VBS status 2 with security service ID 2 configured and running. This supports that Windows VBS/HVCI is active and consistent with VirtualBox being unable to obtain VT-x. Optional Windows feature state could not be queried without elevation; `bcdedit` did not expose a readable `hypervisorlaunchtype` entry. The available evidence does **not** establish BIOS VT-x configuration, so a BIOS policy cause is not confirmed. No host security, boot, VM, frozen-artifact, or threshold setting was changed.
