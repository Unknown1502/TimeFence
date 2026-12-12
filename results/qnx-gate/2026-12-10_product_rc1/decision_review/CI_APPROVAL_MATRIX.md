# CI_APPROVAL_MATRIX: dependency order and approval status of every target-side packet

Written for: the TimeFence owner / engineering lead.

**Approved today: the AR-1-min dry-run only (and it has been run). Nothing else.** No deployment, guest execution, XP-1, AR-3 row, CI-1 or CI-2 is approved. Packet detail lives in the files named in the last column; this file is the order, the dependencies and the resolution of the CI-0 idle-row defect.

## 1. Matrix

| Packet | Category | What touches the guest | Runs our code there? | Needs first | Enables | Status now | Detail |
|---|---|---|---|---|---|---|---|
| AR-1-min dry-run | host-only | nothing | no | none | confidence in the commands | **approved and done** (exit 0) | `AR1_MIN_APPROVAL_PACKET.md` section 2 |
| XP-1 read-only record | R (read-only guest) | one ssh session of read-only commands | no (system utilities only) | none | decisions in `XP1_APPROVAL_PACKET.md` section 4 | **requested, not approved** | `XP1_APPROVAL_PACKET.md` |
| XP-1b host VM config re-read | host-side read of VirtualBox config | nothing (no guest contact) | no | none | re-confirmation of VM settings | optional, **not requested** | `XP1_APPROVAL_PACKET.md` section 5 |
| AR-1-min execute | D (deployment) | writes two files to `/tmp/tf-blocker` | **no** (files are copied, not run) | dry-run done; XP-1 recommended (shows an existing `/tmp/tf-blocker`) | every probe packet | **requested, not approved** | `AR1_MIN_APPROVAL_PACKET.md` |
| AR-3 R1 `p2a_mono_idle` | T (target execution) | runs `timer_probe2` 10–20 s, idle load | yes (the probe) | AR-1-min `DEPLOY OK` | control data | **requested, not approved** | `AR3_APPROVAL_PACKETS.md` |
| AR-3 R2 `p2a_mono_spin` | T | one busy vCPU for 10–20 s | yes | R1 done | load effect on plain timers | prepared; request after R1 and XP-1 | same |
| AR-3 R3 `p1_cpu_xproc_spin` | T | as R2 | yes | R2 done | clock-type effect | prepared; later | same |
| AR-3 R4 `p2a_mono_spin_exits` | T | as R2 | yes | R2 done | exit-free hypothesis | prepared; later | same |
| AR-3 R5 `mono-hrt --allow-hrt` (AR-5) | T, own approval | as R2, plus a high-resolution timer setting | yes | R2 done | candidates B and D3 | not requested | `AR3_APPROVAL_PACKETS.md` |
| CI-1 instrumentation query | D + T | writes `/tmp/tf-blocker/ci0/` (two files); runs `instr_query` once (one read-only system call) | **yes, a binary never run on QNX** | XP-1 `/proc/boot` showing an instrumented kernel is a sensible precondition | whether CI-2 can ever work | prepared; **not requested now** | `CI0_APPROVAL_REQUESTS.md` Packet 1 (unchanged) |
| CI-2 traced probe | D + T (starts `tracelogger`) | starts the tracer for up to 30 s per traced run, plus untraced controls | yes | CI-1 = INSTRUMENTED; tracer and `root` verified; untraced matched controls from AR-3; a decision on how a trace will be read | stage 2-6 separation | **BLOCKED; not proposed** (section 3) | `CI0_APPROVAL_REQUESTS.md` Packet 2 plus the corrections in section 2 below |
| XP-2 re-arm semantics probe | D + T | a new standalone probe | yes | the program (not written yet), host build and hash; AR-1-min | decides re-arm/postponement semantics | **not requested** (does not exist yet) | `ROOT_CAUSE_DISCRIMINATION_PLAN.md` |
| AR-4 two-vCPU clone | V + D + T | clone VM start | yes | an owner decision on clone ports | second-CPU behaviour | not requested | `blocker_resolution/APPROVAL_REQUESTS.md` |
| Any S1/S2/S9 run | G (governor start) | starts `timefenced` | yes | **approval of `docs/STARTUP_REPORT.md`** first (standing rule) | acceptance results | not requested | none |

## 2. Resolution of the CI-0 idle-row defect (R2 in `AR1_MINIMAL_PACKET.md`)

**The defect (verified in `p2_core.h`):** the original CI-2 rows `u_idle` and `tr_idle` used `--probe cpu-xproc --load idle`. `timer_probe2` rejects that at start-up ("cpu-xproc needs --load spin"). A traced idle row would have burned a tracelogger window and failed (wrapper exit 24).

**Resolution:** the historical CI-0 documents are **not edited** (`CI0_APPROVAL_REQUESTS.md` sha256 `592c0037…9e6f` is unchanged). Instead, the CI-2 row set is defined here with **matched probe modes**: an idle/spin comparison must use the same probe, and a clock comparison must use the same load.

| Pair (matched) | Untraced control (`run_one.sh`) | Traced run (`ci0_host.sh trace`) | Probe arguments |
|---|---|---|---|
| M-idle (plain timer, idle) | `u_mono_idle` | `tr_mono_idle` | `--probe mono --load idle` |
| M-spin (plain timer, busy) | `u_mono_spin` | `tr_mono_spin` | `--probe mono --load spin` |
| C-spin (CPU-time timer, busy; the governor arrangement) | `u_cpu_spin` | `tr_cpu_spin` | `--probe cpu-xproc --load spin` |

`cpu-xproc` has no idle counterpart by construction; its idle control is M-idle (a different clock, stated explicitly in any comparison).

**Dry-run check (host only, today):** the three corrected traced commands and CI-1's deploy/query commands were run in the driver's default dry-run mode: all exit 0, nothing contacted (trap shim, no calls), and `--execute` without `CI0_APPROVED` was refused with exit 30. Output: `evidence/ci0_host_dry_run_output.txt`. Example of a corrected traced row (copyable; **do not run without a CI-2 approval, which is not requested**):

```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
CI0=results/qnx-gate/2026-12-10_product_rc1/codelab_investigation/ci0
TS=$(date -u +%Y%m%d_%H%M%S)
PATH="/c/WINDOWS/System32/OpenSSH:$PATH" CI0_APPROVED=CI-2 bash $CI0/ci0_host.sh --execute trace --label tr_mono_idle --dest results/qnx-gate/${TS}_kernel_trace_probe --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=tr_mono_idle -- /tmp/tf-blocker/timer_probe2 --probe mono --label tr_mono_idle --limit 120 --load idle
```
Corrected untraced controls: `… run_one.sh timer_probe2 u_mono_idle 120 results/qnx-gate/${TS}_kernel_trace_probe --probe mono --load idle` (and `u_mono_spin`, `u_cpu_spin` likewise).

## 3. Why CI-2 is not proposed now

The mission rule is to propose a traced experiment only if its prerequisites have been verified. None has:

| CI-2 prerequisite | Verified? |
|---|---|
| The running kernel reports tracing support | **No.** CI-1 was never run; `instr_query` was compiled but never executed on any QNX system (even on the host only a fake `TraceEvent` stub was used). |
| `tracelogger` and `libtracelog.so.1` exist on the guest at the path used | **No.** `/system/bin/tracelogger` is the recipe's suggestion; XP-1 (item 14) and CI-1 step 3 look for it. |
| The ssh login is root (tracelogger is root-only) | **Configured** (`User root`) but not observed; XP-1 prints `id`. |
| `pidin ar` layout, `on`, `sleep`, `cp`, `cksum` exist as the wrapper assumes | **No.** XP-1 items 6 and 13. |
| A way to read a trace (`traceprinter`) | **No.** Its option set was not discoverable (`-h` printed only `unknown option`); no parser exists. |
| Perturbation of timing by tracing quantified | **No.** The documentation gives no overhead figure; the matched untraced controls are the only handle, and they exist only after AR-3. |
| Trace buffer / `/dev/shmem` pressure on a guest with 1 GiB RAM | **No** (XP-1 `df`). |

CI-2 becomes proposable when XP-1, CI-1 and AR-3 R1/R2 are done and a trace-reading step is defined.

## 4. Order I recommend

1. **XP-1** (read-only; decides the rest).
2. **AR-1-min execute** (two files).
3. **AR-3 R1** `p2a_mono_idle`, then, after reading it, **R2** `p2a_mono_spin`.
4. **R3**, **R4** only if R2 shows a delay worth decomposing.
5. **CI-1** only if XP-1 shows an instrumented kernel image; then reconsider CI-2.
6. **XP-2** after the program is written, host-tested and hashed.
7. Anything that starts `timefenced` last, and only after `docs/STARTUP_REPORT.md` is approved.

Each step ends the sequence if it ends in an anomaly. No step is retried without a new decision.
