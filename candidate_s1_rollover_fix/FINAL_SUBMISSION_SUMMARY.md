# TimeFence rollover-debt candidate — final submission summary

Date: 2026-12-11  
Scope: isolated candidate only. Frozen baselines/binaries and acceptance thresholds were not changed.

## Decision

**Not accepted.** The current VirtualBox guest is not executing under native HM, so no final HM acceptance suite was run. Existing QNX candidate measurements fail all frozen limits:

| Metric | Frozen baseline | Limit | Latest candidate observation | Result |
|---|---:|---:|---:|---|
| Adaptive S1 | 884 / 902 / 904 permille | <=10 permille | 93 permille (93/1,000 misses) | **FAIL** |
| Hard S1 | 895 / 881 / 897 permille | <=10 permille | 53 permille (53/1,000 misses) | **FAIL** |
| S2 p99 | 10.26 / 9.66 / 9.56 ms | <=2 ms | 9.194822 ms (99 windows; max 9.508553 ms) | **FAIL** |

The earlier rollover-debt QNX run measured Adaptive 106 and Hard 76 permille, and S2 p99 8.548023 ms. The latest candidate observations improve on the pre-debt candidate observations (905 / 910 permille, and 10.189761 ms p99), but runs are not all matched in workload/priority conditions; treat the numbers as diagnostic improvement, not a controlled causal comparison or acceptance evidence. The latest S1 run kept victim/hog priorities at 20/30 under a priority-55 supervisory harness.

## S1 defect and candidate correction

The isolated timer probe recorded 107/240 rearm trials in which sampled CPU use was already beyond the previous deadline while `timer_getexpstatus()` still returned the not-expired error (`-1/EINVAL`). A window-roll relative timer rearm could therefore move the active deadline forward before expiry notification. When a delayed pulse arrived after rollover, evaluating only the new, low-consumption window could lose the previous window's excess. This identifies a rollover/accounting blind spot in the candidate path; it does not establish that every historical S1 miss had this cause.

The candidate accounts `debt_ns` across a roll, subtracts debt from remaining budget, and evaluates enforcement against that debt before a fresh timer is armed. A delayed pulse is reconciled against observed CPU use and the carried debt. Relevant implementation: [`acct.c`](src/core/acct.c), [`governor.c`](src/core/governor.c); regressions: [`test_governor.c`](tests/test_governor.c).

- Debt-revision host and QNX target suites: **2,965 checks, 0 failures**.
- Follow-up observability revision (debt-adjusted window events; enforcement logic unchanged): host and QNX target suites: **2,975 checks, 0 failures**.
- Targeted deadline-postponement and debt-discard mutation tests were both **killed**.
- QNX strict build used `-Wall -Wextra -Werror`.

These are correctness/test results, not proof that S1 meets the acceptance threshold. The latest 93/53 permille results still fail.

## S2 backend gate

Read-only inspection of `VBox.log` reports `HM: HMR3Init: Attempting fall back to NEM: VT-x is not available`, followed by `NEM: NEMR3Init: Snail execution mode is active!`. `VBoxManage showvminfo` reports `hwvirtex=on`, but that setting does **not** show HM is active. The observed GIP update is **93 Hz / 10,741,500 ns** and `fSupportsTscDeadline=false`. The QNX guest reports **1,000,000 ns (1 ms)** resolution for monotonic and realtime clocks; guest resolution and VirtualBox GIP interval are distinct.

Final HM validation is gated on an owner-approved host where VirtualBox can actually use VT-x/AMD-V without the NEM/WHP fallback (or another separately qualified target). The observed NEM timing correlates with the S2 failures but does not prove it is their sole cause. No host or VM settings were changed.

The VM remains responsive over SSH. The final `pidin ar` listing showed no `timefenced`, workload, probe, or `tracelogger` process. Historical `/tmp` candidate directories were left untouched.

### Latest backend recheck

At 21:18 local time the VM was in `saved` state; its existing saved state was resumed without configuration changes. SSH recovered and `pidin ar` showed no TimeFence workload or diagnostic process. `VBox.log` still says `HM: HMR3Init: Attempting fall back to NEM: VT-x is not available` and `NEM: NEMR3Init: Snail execution mode is active!`; the GIP remains **10,741,500 ns / 93 Hz**, with TSC deadline support disabled. Windows reports a detected hypervisor and VBS status 2 with security service ID 2 running, consistent with VBS/HVCI holding virtualization away from VirtualBox. Optional-feature inspection requires elevation, and BIOS VT-x policy is not established by available evidence. No HM run was performed.

## Artifact and checksum index

[`FINAL_SUBMISSION_SHA256SUMS.txt`](FINAL_SUBMISSION_SHA256SUMS.txt) is the submission index for the candidate source, tests, builds, reports, and principal result records. It includes the current `CONTROL_RUN_STATUS.txt` hash without rewriting historical evidence.

Raw evidence is indexed by:

- Debt-fix QNX run: [`results/qnx_debt_fix/debt-20261211-r1/SHA256SUMS.txt`](results/qnx_debt_fix/debt-20261211-r1/SHA256SUMS.txt) — 34 entries verified.
- Latest QNX validation: [`results/qnx-validation-20261211-r2/SHA256SUMS.txt`](results/qnx-validation-20261211-r2/SHA256SUMS.txt) — 25 entries verified.
- QNX clock/trace diagnostics: [`results/qnx-trace-20261211/SHA256SUMS.txt`](results/qnx-trace-20261211/SHA256SUMS.txt) — 25 entries verified.
- Bounded observability run: [`results/observability-s1/s1-original-priorities-20261211/bounded-retry-20261211/SHA256SUMS.txt`](results/observability-s1/s1-original-priorities-20261211/bounded-retry-20261211/SHA256SUMS.txt) — 28 entries verified.
- Recovered historical runs: [`results/recovered_runs/SHA256SUMS.txt`](results/recovered_runs/SHA256SUMS.txt) — 51 entries verified.

Checksum audit covered 173 entries across all six existing `SHA256SUMS.txt` files: **172 matched; one historical entry is stale**. The mismatch is the old recorded hash for `results/observability-s1/s1-original-priorities-20261211/CONTROL_RUN_STATUS.txt`; its current hash is included in the submission index. The old manifest and evidence were intentionally preserved, not silently rewritten.

Detailed measurements, limitations, and prior diagnostic runs are in [`CANDIDATE_QNX_VALIDATION_REPORT.md`](CANDIDATE_QNX_VALIDATION_REPORT.md). Patch and host replay details are in [`S1_CANDIDATE_PATCH_REPORT.md`](S1_CANDIDATE_PATCH_REPORT.md).
