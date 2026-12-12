# Preflight record: authorised three-run evidence suite (TimeFence RC1)

Authorisation: the user's "EXECUTION AUTHORIZATION - TIMEFENCE RC1 THREE-RUN EVIDENCE SUITE" (scope: disposable QNX 8.0 guest, 1 vCPU,
`timefenced` as root with `--exit-after`, harness-created `tf_hog`/`tf_periodic` only; every stop condition in that text applies).
No governor was started during this preflight. The only guest processes started were our own `tf_hog` for the watchdog check.

| # | Item | Result | Evidence (this directory) |
|---|---|---|---|
| 1 | Read `docs/STARTUP_REPORT.md` | done (written and self-reviewed this session; section 8 discloses earlier starts) | `docs/STARTUP_REPORT.md` |
| 2 | Read `docs/GATE_RESULT.md` and the frozen criteria (`docs/GATE.md`) | done. A2 freeze, B2 20/20, C1 N+1 tids unchanged. S1/S2 criteria are pre-registered in `tests/target/product_suite_remote.sh` (S1 miss_permille <= 10 at 25%/10 ms; S2 p99 overshoot <= 2 ms) and are NOT changed | |
| 3 | Previous single-pass results and aborted-suite note inspected | done: S1 adaptive+hard FAIL (906/902 permille), S2 FAIL (p99 15.99 ms); S3/S4/S5/S7/I1-I5 PASS; S6/S10 INFO; S8 INCOMPLETE then fixed in the TEST SCRIPT (poll starvation, aliasing) and PASS | `../harness_smoke_full_run1b/`, `../harness_smoke_s8_run3/`, `../ABORTED_NOTE_suite_3runs.txt` |
| 4 | Governor static checks | **PASS** (gating: strict gcc warnings at -O0/-O2/-O3 and `-fanalyzer`, no diagnostics; 18 advisories recorded, not gating, reviewed: 2 cast-qual in read-only helpers, 16 format-truncation=2 on intentionally bounded snprintf). A first run with `cast-qual` and `format-truncation=2` gating failed; kept | `preflight/static_check.log`, `preflight/static_check_first_pass_FAILED_with_strict_flags.log` |
| 5 | Governor mutation tests | **PASS after test gaps were closed.** Run 1: 27 killed, 14 SURVIVED, 3 invalid (kept). Run 2 (after 6 new tests): 1 survivor (leak scan could touch hard-mode members; kept). Final: 44 mutants, 42 killed, 2 documented equivalent (with reasons), 0 survived, 0 invalid. Unit suite 979 checks, 0 failures; `make test` all green | `preflight/governor_mutation.log`, `..._run1_FAILED_14_survivors.log`, `..._run2_1_survivor.log`, `preflight/governor_checks_summary.txt` |
| 6 | Guest identity and exactly 1 vCPU | **PASS**: `QNX timefence-qnx 8.0.0 2026/10/30-09:10:05EDT x86pc x86_64`; exactly one `Processor` line; VBoxManage `cpus=1`; VirtualBox 7.2.22r175245; VBox.log "HMR3Init: Attempting fall back to NEM: VT-x is not available" (NEM/WHP backend) | `preflight/guest_identity_and_clean_state.txt` |
| 7 | Known-good baseline preserved and recoverable | **PASS**: `timefence-qnx-baseline-1vcpu` is powered off, 1 vCPU; its flat disk SHA-256 `8D4A2477...C3C2A` equals the value recorded in `2026-12-10_baseline_manifest/disk-vbox-at-poweroff.txt` (re-hashed now) | |
| 8 | Host-side timeout, watchdog, recovery | **PASS**: runner `-TimeoutSec` polls the detached guest suite (timeout is recorded INCOMPLETE, never PASS) and the tool call has its own outer timeout; the priority-55 watchdog was exercised alone: hog alive at t+2 s, gone by t+7 s (killed at ~4 s), guest stayed responsive. Recovery procedure: if SSH is silent for >120 s, take a console screenshot, `VBoxManage controlvm timefence-qnx reset` (guest disk intact; baseline VM is the fallback), STOP and report, no retry | `preflight/watchdog_verification_guest.log` |
| 9 | No leftover `timefenced` / `tf_hog` / `tf_periodic` | **PASS**: none running, `/dev/timefence` absent (checked after the watchdog test) | `preflight/guest_identity_and_clean_state.txt` |
| 10 | Source revision and binary hashes | repo has NO commits, so the revision is the SHA-256 manifest of all sources: `source_manifest_final.sha256` (53 files). Binaries: `build_final/` (qcc, `-Werror`, 0 warnings, ELF64 x86-64 with the QNX interpreter). Product binaries are byte-identical to the single-pass build (timefenced `6b799bd2...`, tf `131c7606...`, tf_hog `fa4b3539...`, tf_periodic `7d9b0170...`); the target unit tests were rebuilt to include the new governor tests. The runner re-verifies SHA-256 on the guest at deploy | `source_manifest_final.sha256`, `build_final/`, each run's `deploy.log` |

## Conduct of the three runs

Each run is a separate invocation of the registered harness (`scripts/windows/run_product_tests_qnx.ps1 -Runs 1`), so the
anomaly checklist can be applied between runs; a stop condition prevents the next run. No source, threshold, window, budget or
workload parameter is changed between runs. The preflight deviations from the frozen state are test-side only:
`tests/target/product_suite_remote.sh` S8 was fixed (before this authorisation, evidence kept) and `tests/host/test_governor.c`
gained tests; no product source (`src/`, `include/`, `workloads/`) changed since the single-pass build.

Preflight verdict: **PASS**. The suite may start.
