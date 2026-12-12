# APPROVAL_REQUESTS — what I would ask for next, one small packet at a time

Written for: the TimeFence owner / engineering lead.

## Current execution state

- **AR-1 actual deployment:** authorized and completed on 2026-12-11. Guest SHA256 verification and the `pidin ar` self-match check passed. Evidence: `../approved_ar1_complete_20261211_1313/`.
- **AR-3 CPU-xproc spin row:** authorized and completed on 2026-12-11 with `timefenced` absent. The run produced 160 samples across four budget series with zero missed samples. Evidence and limits are recorded in `../approved_ar3_cpu_xproc_20261211_1320/`.
- No other target packets or reruns are authorized by those completed approvals. AR-3 did not authorize starting `timefenced`, changing governor parameters, or changing VM/hypervisor settings.

The approval state below is retained as a **historical request snapshot** and is superseded by the execution state above.

## Historical approval request state (at time of original packet)

Only AR-1-min **dry-run** has been approved. No actual deployment is approved. No guest execution is approved. No CI-1, AR-3 or CI-2 execution is approved. **No approval may be inferred from this document or from my recommendations.** Silence, "bhai dede" and "continue" do not approve a target action.

Each packet below is separate, is consumed by one run, and is only valid for the exact commands in it. The full field-by-field specification of every packet is in `EXPERIMENT_MATRIX.md`; this file is the short form to answer.

Phases 3-8 (model, architecture, experiment design, fix plan, validation, decision) are **complete**; this is the point at which the mission allows asking for target approval.

## Recommended order, smallest first

| Order | Packet | Category | What you would be approving | Touches the guest? | Risk | Why now |
|---|---|---|---|---|---|---|
| 1 | AR-1-min **actual** (copy the minimal packet to the guest) | D | only `timer_probe2` (sha256 `64c8eec2...b74`) and corrected `probe_remote.sh` (sha256 `0c21d874...7b64`) copied to `/tmp/tf-blocker` on `timefence-qnx`, existing files refused, copy compared by `cksum`, nothing run | yes (writes two files under `/tmp`) | low: no execution | prerequisite for every target packet below; subsequently authorized and completed as recorded above |
| 2 | XP-1 environment record | R | 6 read-only commands in one SSH session | yes (read-only) | negligible | removes unknowns about CPU count and clock |
| 3 | XP-3 / AR-3 rows `p2a_mono_idle`, then `p2a_mono_spin` | T | two `timer_probe2` runs (limit 120 s each; the packet states about 10-20 s needed per run) | yes (the second makes the single vCPU busy at SCHED_RR 5) | low-moderate: a spinning guest may delay SSH; the first anomaly stops | gives the first measurement of the delay without TimeFence |
| 4 | XP-3 rows `p1_cpu_xproc_spin` and `p2a_mono_spin_exits` | T | the other two AR-3 rows | yes | as above | separates hypervisor vs guest kernel |
| 5 | XP-4 phase analysis | H | host-only analysis of the logs from 3-4 | no | none | go/no-go for D2 |
| 6 | XP-2 re-arm semantics probe | D, T | a new probe program (not yet written) | yes | low | decides the S1 regime question |
| later | XP-5, XP-6, XP-7, XP-8, XP-9, XP-10 | V / T / N / G | see `EXPERIMENT_MATRIX.md` | yes | higher (VM change, tracer, governor start) | after the first six |

Packets 3 and 4 may be requested as a single approval if you prefer fewer decisions; I recommend splitting them because the first spin row is the first moment the guest is loaded.

## Packet text, ready to answer

### Request 1: AR-1-min, actual deployment (category D)

* **Does:** per `blocker_resolution/ar1_minimal/AR1_MINIMAL_PACKET.md`: verifies the two files' sha256 on the host, creates `/tmp/tf-blocker`, copies `timer_probe2` and `probe_remote.sh` with the existing key-only SSH alias, sets permissions, compares `cksum`. `c4_matrix` and `s11_apply` are **not** copied. Refuses to overwrite existing guest files. Does not execute any copied file. The real run originally required `AR1_APPROVED=AR-1` and a new `--evidence-dir`; the authorized run is now complete (see current execution state above).
* **Exact commands:** as printed by `deploy_ar1_min.sh --dry-run` (already approved to run in dry-run mode). I will paste the dry-run output with the approval request. Not retyped here so that the packet cannot drift from the validated one.
* **Stop conditions:** hash mismatch, SSH failure, existing files at the destination (no overwrite).
* **Cleanup:** delete only the files this packet created (listed); verify with `ls`.
* **Evidence:** `results/qnx-gate/<ts>_ar1_min/`.
* **Not included:** running anything; starting `timefenced`; VM changes.

### Request 2: XP-1 environment record (category R)

* Commands: `uname -a`, `pidin info`, `df -k /tmp`, `date`, `ls -la /tmp`.
* Stop: any non-zero exit or timeout; no retry.
* Cleanup: none. Evidence: `results/qnx-gate/<ts>_xp1_env/`.

### Request 3: timer probe rows idle, spin (category T; = AR-3 first rows)

* Commands: the exact lines `run_one.sh --dry-run timer_probe2 ...` prints for `p2a_mono_idle` (`--probe mono --load idle`) and `p2a_mono_spin` (`--probe mono --load spin`), pasted from the dry-run when the request is made (AR-3 in `blocker_resolution/APPROVAL_REQUESTS.md`, unchanged).
* Duration: limit 120 s per row (about 10-20 s used); watchdogs: tool alarm 120 s, guest watchdog 130 s, host timeout 180 s; the probes are foreground and finite; no daemon; `timefenced` not started.
* Stop conditions: first anomaly; `missed_samples > 0`; SSH loss (host `timeout` ends the session; no VM reset).
* Cleanup: probe exits itself; `pidin` check for leftovers.
* Evidence: `results/qnx-gate/<ts>_timer_probe2/<label>/`.
* Risk: the spin row loads the only vCPU at a low priority, so SSH may become sluggish (whether `sshd` runs above that priority was not checked). The three time limits bound it. If the guest does not come back, recovery is **your** decision (I will not reset it).

### Requests 4-6: as in `EXPERIMENT_MATRIX.md` (XP-3 remaining rows, XP-4, XP-2)

Each will be sent with its own exact commands once the preceding packet's result is in. XP-2 needs a program I have not written; writing and host-testing it (host-only, category H) can be done on request, with the built binary's hash recorded before any deployment request.

## What I am not asking for

No governor start (the standing rule: nothing is started before you approve `docs/STARTUP_REPORT.md`); no tracelogger; no VM configuration change; no QEMU installation or download; no native-hardware action; no `SCHED_SPORADIC` run (you must set its criteria first); no change of any threshold; no commit or push.

## How to answer

Reply with the packet numbers and the category, for example: "approve request 1" or "approve request 2 and 3, row limit 90 s". Anything not named stays unapproved. A rerun needs a new approval.
