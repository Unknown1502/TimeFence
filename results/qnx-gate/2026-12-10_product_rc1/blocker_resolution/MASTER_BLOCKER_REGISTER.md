# MASTER_BLOCKER_REGISTER.md

Status string (unchanged): **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

Frozen results (immutable, unchanged by this mission): S1 adaptive 884 / 902 / 904 and hard 895 / 881 / 897 permille (limit <= 10); S2 p99 10.26 / 9.66 / 9.56 ms (limit <= 2 ms). Platform: QNX 8.0.0 guest `timefence-qnx` on VirtualBox 7.2.22 NEM/WHP, 1 vCPU.

Each blocker has **exactly one** state: RESOLVED, PARTIALLY RESOLVED, PREPARED - AWAITING APPROVAL, BLOCKED - EXTERNAL DEPENDENCY, or OPEN - NEEDS EVIDENCE. A script that compiles or a document that exists never makes an item RESOLVED. "Prepared" means built and host-tested, not run on a target.

| ID | Blocker | State | What is established | What is missing | Evidence (under `blocker_resolution/`) |
|---|---|---|---|---|---|
| B01 | S1 hard / adaptive CPU-share overshoot fails (881-904 permille vs <= 10) | **OPEN - NEEDS EVIDENCE** | the failure is real and reproducible x3; 99.77-99.97 % of hard-mode overshoot accrues before the budget pulse is handled | the cause of the late pulse; a platform or change under which S1 passes | `S1_S2_DIAGNOSTIC_DESIGN.md` s2, `host_validation/overshoot_decomposition_run1.txt` |
| B02 | S2 p99 overshoot 9.56-10.26 ms vs <= 2 ms | **OPEN - NEEDS EVIDENCE** | same decomposition; lateness is roughly uniform 0-10 ms (p50 5.3-5.6, p95 9.3-9.5), consistent with the community's ~10 ms timer grid; a shape observation, not a proof | as B01 | same |
| B03 | Where the lateness is introduced (hypervisor vs guest vs host) | **PARTIALLY RESOLVED** | location narrowed: **before** the pulse is dequeued; the handler takes ~7 us; not in TimeFence's enforce path (`PRODUCTION_CODE_AUDIT.md`) | the mechanism is **unproven** (hypervisor, guest kernel and host remain open) | `S1_S2_DIAGNOSTIC_DESIGN.md` s3 |
| B04 | Discriminating timer probes 1, 2a, 2b, 3 (1-vCPU C0/C1/C1x, 2-vCPU D0-D4) | **PREPARED - AWAITING APPROVAL** | one program `timer_probe2`, 90 host checks, 63 mutants (60 killed, 3 documented equivalent), qcc -Werror build, reproducible hash, guest wrapper with watchdog, `--dry-run` output | execution (AR-1, AR-3, AR-4, AR-5) | `APPROVAL_REQUESTS.md`, `prepared/` |
| B05 | HRT as a fix for the CPU-time budget timer | **PARTIALLY RESOLVED** | documentation: `TIMER_TOLERANCE` on a CPU-time clock is EINVAL and `ClockPeriod`'s `new` is unused, so no HRT fix is implementable for this timer; none was implemented | the empirical confirmation on this guest (probe 2b covers a *monotonic* clock only) | `RESEARCH_SOURCES.md` B |
| B06 | Multicore on VirtualBox (#1003) | **BLOCKED - EXTERNAL DEPENDENCY** | upstream issue open; no fix through 7.2.22; reporters' mechanism consistent with 4 of 5 observations; the project's earlier notes ("hog pinned to either CPU did not help") are in tension with it | an upstream fix or another hypervisor / hardware; probe 3 rows can only characterise | `VIRTUALBOX_NEM_ANALYSIS.md` |
| B07 | Native-hardware validation | **BLOCKED - EXTERNAL DEPENDENCY** | readiness plan written; no suitable machine: the laptop (i5-1135G7, Wi-Fi only, RST/RAID disks) is not on the BSP validated list and is not to be repurposed; cloud targets are virtualised; generic x86_64 BSP 836 is "Experimental" | a supported physical board or a user-approved machine; no disk/USB write is permitted | `NATIVE_HARDWARE_READINESS.md` |
| B08 | S9 (IPC / priority inheritance) never run | **PREPARED - AWAITING APPROVAL** | scenario, collector and evaluator exist; evaluator re-tested on host (23 checks, 14/14 mutants) | the run (AR-6: starts the governor, STARTUP_REPORT approval) and the user's confirmation of the (A)+(B) reading | `S9_S11_C4_COVERAGE_AUDIT.md` s1 |
| B09 | S11 (SCHED_SPORADIC baseline) criteria | **BLOCKED - EXTERNAL DEPENDENCY** | the plan gives no numeric criteria; none were invented | the **user** must decide the criteria and the low-priority / replenishment parameters | `S9_S11_C4_COVERAGE_AUDIT.md` s2 |
| B10 | S11 tooling | **PARTIALLY RESOLVED** | `s11_apply` (dry-run default) + parameter module: 85 checks, 62 mutants (58 killed, 4 equivalent), builds with -Werror | execution and criteria (B09); not deployed | same |
| B11 | Plan-conformant S2 (agreement within 1 tick; p99 <= ncpu x (tick + 1 ms)) | **PARTIALLY RESOLVED** | evaluator for the two plan statements, 34 checks x 2 awks, with a data-validity rule that can only yield INCONCLUSIVE | the observer process is not written; user decisions on sampling point, mode, window; governor start (AR-7) | `S1_S2_DIAGNOSTIC_DESIGN.md` s6 |
| B12 | C4: cross-process SchedSet permissions, standalone | **PREPARED - AWAITING APPROVAL** | `c4_matrix` 15 cases K01-K15, 60 host checks, 29 mutants killed; root-only, numeric uids, throw-away children | the run (AR-1, AR-2) | `S9_S11_C4_COVERAGE_AUDIT.md` s3 |
| B13 | Same-uid ESRCH from SchedGet/SchedSet(pid, tid=1) contradicts the documentation | **OPEN - NEEDS EVIDENCE** | documented rule recorded; production code returns a bare errno (cannot attribute to SchedGet or SchedSet) | the C4 run (B12) to separate the calls and the cases | `PRODUCTION_CODE_AUDIT.md` F4 |
| B14 | Patchset 8.0.6 aggregate marker missing on the installed 8.0.0 baseline | **BLOCKED - EXTERNAL DEPENDENCY** | all 233 applicable pinned packages are present at exact versions with verified asset hashes; QSC itself reported them already installed; the marker is a registration state | only the user can register or reinstall through QSC; it is **not forced** and no marker is fabricated | `QNX_806_BASELINE_PLAN.md` s1 |
| B15 | QNX SDP 8.0.6 baseline (separate installation) | **PREPARED - AWAITING APPROVAL** | the supported route is documented (new baseline, Conservative policy); disk space checked (`D:` 834.6 GB free); plan written | the user's QSC install under their own account (AR-9) | `QNX_806_BASELINE_PLAN.md` |
| B16 | GitHub #1003 comment | **BLOCKED - EXTERNAL DEPENDENCY** | text drafted, not posted; the browser is signed out of GitHub | user sign-in and a post confirmation | `APPROVAL_REQUESTS.md` AR-12 |
| B17 | TeamForge post reply | **BLOCKED - EXTERNAL DEPENDENCY** | post is published | a response from QNX staff | none |
| B18 | Build reproducibility of the prepared tools | **RESOLVED** | the same hash from three independent builds (trials 4-6); the cwd-dependent size difference of trials 2-3 was found, fixed and kept as a record | none | `build_trial_1..6`, `host_validation/` |
| B19 | Integrity of the frozen evidence | **RESOLVED** | 383/383 and 109/109 recorded hashes verified at the start (run1) and the end (run2) of the mission; `src/` + `include/` match the final source manifest (0 mismatches). Four harness/build files (Makefile, two Windows scripts, `product_suite_remote.sh`) differ from the manifest; this is the S9 harness work already recorded in `docs/DEVELOPMENT_LOG.md` line 291, dated before this mission | none | `host_validation/integrity_check_run1.txt`, `integrity_check_run2.txt` |
| B20 | Overall release readiness | **OPEN - NEEDS EVIDENCE** | gate passed on 1 vCPU; S1/S2 fail x3; documentation exists | resolution or an agreed, documented disposition of B01, B02 and the gaps B07-B13 | `EXECUTION_SUMMARY.md` |

## Counts

| State | Items |
|---|---|
| RESOLVED | 2 (B18, B19) |
| PARTIALLY RESOLVED | 4 (B03, B05, B10, B11) |
| PREPARED - AWAITING APPROVAL | 4 (B04, B08, B12, B15) |
| BLOCKED - EXTERNAL DEPENDENCY | 6 (B06, B07, B09, B14, B16, B17) |
| OPEN - NEEDS EVIDENCE | 4 (B01, B02, B13, B20) |

Nothing that fails a frozen criterion was converted into a pass, and no blocker was marked RESOLVED because a file exists. The two RESOLVED items are internal properties of this mission's own artefacts, not product validation.

## What would change a state

* B01, B02, B03: the AR-3 / AR-4 outcomes, **and** a platform on which the lateness is absent (native hardware or another hypervisor) to turn a hypothesis into a root cause. No outcome of the probes alone proves one.
* B08, B12, B13: approvals AR-6, AR-2.
* B09, B11: user decisions listed in `APPROVAL_REQUESTS.md` AR-7 and AR-8.
