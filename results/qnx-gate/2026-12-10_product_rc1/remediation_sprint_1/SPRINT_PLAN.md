# SPRINT_PLAN: TimeFence blocker remediation sprint 1

Written for: the TimeFence owner / engineering lead.

**Status: NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** This sprint changed local, non-production scripts, tests and approval documents only. No guest was contacted, nothing was deployed, nothing was committed.

## 1. Scope and authority

Authorised: local working-copy changes to non-production scripts, tests and approval documentation, in `results/qnx-gate/2026-12-10_product_rc1/remediation_sprint_1/` only. Not authorised and not done: ssh/scp or any command to the guest; deploying binaries; running XP-1, AR-1-min, AR-3 R1–R4; starting `timefenced`; running `tracelogger`; CI-1/CI-2; VM changes; installs; production-source edits; threshold changes; editing frozen evidence or earlier reports; deleting files; commit or push; sending material to external auditors. Nothing in this sprint is an approval for any target action; every target action stays behind its own owner approval.

Frozen criteria (unchanged): S1 adaptive ≤ 10 permille (observed 884/902/904), S1 hard ≤ 10 (895/881/897), S2 p99 overshoot ≤ 2 ms (10.26/9.66/9.56).

## 2. Defects taken from the earlier audit (`decision_review/approval_audit/`)

| ID | Defect | Where | Phase |
|---|---|---|---|
| W1 | `probe_remote.sh` stale-process test (`pidin ar \| grep -Eq '[c]4_matrix\|[t]imer_probe2'`) matches the wrapper's own command line, so every run ends `STALE_PROBE_PROCESS` (exit 4) | v1 `probe_remote.sh:25,48` | 1 |
| A1 | AR-1-min `deploy_ar1_min.sh` honours `AR1_SHA_*`, `AR1_PROBE_REMOTE_DIR`, `TF_GUEST`; target identity is configurable | v1 deploy script | 2 |
| A2 | guest hash check by `cksum` (weak, 32-bit CRC) | v1 deploy script | 2 |
| R1a | AR-3 R1 command uses `$BR` that is defined only in a shorthand paragraph, not in the command block | AR3 packet | 3 |
| R1b | watchdog timing and duration statements inconsistent; watchdog start failure was not fatal | AR3 packet, v1 wrapper | 3 |
| X1 | XP-1 row 9 claims `ls -ld` shows files inside the directory; utility inventory lacks `grep chmod ls openssl`; success criterion is only `ssh_rc` | XP-1 packet | 4 |
| X2 | which `ssh` / `timeout` the shell resolves is unrecorded; port 2222 is shared by the original VM and a recovery clone | XP-1 packet | 4 |

## 3. Plan and acceptance per phase

| Phase | Work | Acceptance (all host-only) |
|---|---|---|
| 1 | new wrapper `scripts/target/probe_remote.sh` (v2): process identity by argv[0] basename, fail-closed listing validation, watchdog started first and fatal on failure, identity-verified kill; fixtures from the real historical `pidin ar`; mutation tests | fixture tests incl. the self-line case pass under dash and bash × gawk and mawk; every mutant killed |
| 2 | `scripts/deploy_ar1_min_v2.sh`: pinned target identity, no environment overrides, openssl guest hash, XP-1 evidence required, never deletes, dry-run and execute share command builders | tests for every listed failure mode; every mutant killed |
| 3 | `scripts/ar3_r1_run.sh` (R1-only runner) and an end-to-end chain test running the real v2 wrapper under fakes | chain test; watchdog failure visible and fatal; mutants killed |
| 4 | `scripts/xp1_run.sh` and corrected XP-1 packet; provenance of `ssh` / `timeout` / config recorded without reading the private key | static and fake-ssh tests; owner-confirmation items listed |
| 5 | regression: syntax, existing guest-free host suite (in a scratch copy), production hashes, frozen manifests | exact commands, exit codes, log paths in `REGRESSION_REPORT.md` |
| 6 | revised packets in `packets/`; earlier packets kept unchanged as history | each packet has revision record, test references, command, target, preconditions, effects, failure behaviour, evidence, exclusions, separate approval |

## 4. Method and constraints applied

* Process: the `aqg-code-construction` ledger `.aqg/code-construction/remediation-sprint-1.md` (path `plan`). The checker needs a staged diff and staging is forbidden, so the ledger records the skipped check and a self-review. No third-party audit was sent (project rule: needs the owner's authorisation).
* **Blast radius.** `deploy_ar1_min_v2.sh` (install integrity / target identity), `ar3_r1_run.sh` and `xp1_run.sh` (trust boundary: which machine is contacted) are classed deep by the project policy. They were therefore built with pinned identity, exhaustive negative tests and one mutation suite each. An independent deep audit has **not** been run (needs authorisation); that is stated as a gap, not covered by this sprint.
* Test doubles: scripts under test run from copies in which only a marked block (`PINNED CONSTANTS`, or the `BASE` / `DEVTF` lines) differs; the tests verify that the rest is byte-identical. The shipped scripts contain no override mechanism.
* Unknown stays unknown: tests with fakes show host-side logic only. Whether QNX accepts the commands, whether `openssl dgst` prints the format the parser expects, and whether `pidin ar` prints the same layout as in the earlier evidence are exactly what XP-1 and the first approved steps would show.

## 5. Deliverables

`IMPLEMENTATION_REPORT.md`, `PROBE_WRAPPER_TEST_REPORT.md`, `AR1_HARDENING_REPORT.md`, `AR3_R1_PACKET_REPORT.md`, `XP1_PACKET_REVISION_REPORT.md`, `REGRESSION_REPORT.md`, `MUTATION_REPORT.md`, `APPROVAL_READINESS.md`, `INTEGRITY_REPORT.md` (this plan is the tenth); `packets/XP1_APPROVAL_PACKET.md`, `packets/AR1_MIN_APPROVAL_PACKET.md`, `packets/AR3_R1_APPROVAL_PACKET.md`; code in `scripts/`; tests, fixtures in `tests/`; logs in `logs/`.
