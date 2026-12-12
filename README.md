# TimeFence

**Event-Driven CPU Overrun Control for QNX 8.0**

TimeFence is a bounded, event-driven CPU-overrun control mechanism for enrolled workloads on
QNX 8.0. Each enrolled group of processes (a *partition*) gets a CPU-time budget per
window. When the group exhausts its budget, TimeFence takes back the CPU it is taking from
everyone else until the next window. It does this by demoting the group's threads, or by
stopping them in an explicitly opted-in hard mode.

It is **not** a replacement for QNX Adaptive Partitioning. It does **not** reserve CPU or
guarantee a minimum share; a configured percentage is a limit, not a reservation. It is
**not** safety-certified (no ISO 26262 or other certification).

Hackathon category: Automotive & Mobility. Also targeting Best Use of QNX-specific Technologies.

## Status (2026-12-10)

Tags: **[V]** verified by running it, **[M]** measured on QNX, **[J]** judgment. Details: [docs/RESULTS.md](docs/RESULTS.md), [docs/LIMITS.md](docs/LIMITS.md),
[docs/STARTUP_REPORT.md](docs/STARTUP_REPORT.md), evidence under `results/qnx-gate/2026-12-10_product_rc1/three_run_evidence_20261209_234906/`.

**Release readiness: NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

Governor lifecycle, resource-manager and selected control paths passed three runs. The pre-registered CPU-budget efficacy criteria S1 and S2 failed in all three runs.

What that means, in the same words as [docs/RESULTS.md](docs/RESULTS.md) and [docs/LIMITS.md](docs/LIMITS.md):

* Three complete harness runs finished without runtime stop conditions.
* S1 adaptive, S1 hard and S2 each failed in all three runs (S1 25 %/10 ms victim miss 881-904 permille against a limit of 10; S2 p99 overshoot 9.56-10.26 ms against a limit of 2 ms). Thresholds were not changed.
* Selected resource-manager and control-path tests passed in all three runs.
* SIGTERM restoration passed with zero restore failures. SIGKILL cannot restore modified priorities or stopped processes.
* S9 (IPC priority inheritance) was not implemented in the harness during the runs and was not run. It has since been added and compiled, and **has never been executed**.
* Premature governor starts and the aborted suite remain disclosed ([docs/STARTUP_REPORT.md](docs/STARTUP_REPORT.md) section 8). The guest hang from ad-hoc debugging is an unexplained historical anomaly.
* Results apply only to VirtualBox 7.2.22 (NEM/WHP), QNX 8.0.0, 1 vCPU. No native-hardware or multicore claim is supported; the 2-vCPU guest stalls timer wake-ups (BLOCKED).
* Patchset content verification (233/233 applicable pins) and aggregate QSC registration (not registered; user-only) are separate facts.
* No QNX kernel performance comparison is made or implied; only TimeFence and its own workloads were measured.

Root-cause analysis of S1/S2 (offline, evidence-based, not a proof): [results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md](results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md). Most likely cause: timer events on this guest are delivered on a grid of about 10.4 ms while the vCPU is busy. No governor logic defect was found. Native behaviour is unknown.

| Part | State |
|---|---|
| Pure-C core (`src/core`: accounting, parser, governor) | **[V]** host: 7 suites under ASan/UBSan, governor 979 checks; deterministic simulation self-test; static check (strict gcc + `-fanalyzer`) PASS; governor mutation check 42/44 killed, 2 argued-equivalent (not proven), 0 survived |
| Governor `timefenced`, resmgr `/dev/timefence/{ctl,partitions,events}`, CLI `tf`, workloads `tf_hog`/`tf_periodic` | **[M]** built with qcc `-Werror`; ran on a QNX 8.0 guest in 3 complete runs (1 vCPU, VirtualBox NEM/WHP) |
| `tf_ipc` workload and S9 scenario | built with qcc (0 warnings); evaluator host-tested and mutation-checked; **NOT RUN on QNX** |
| Feasibility gate (spikes A-D) | PASS 3/3 on 1 vCPU ([docs/GATE_RESULT.md](docs/GATE_RESULT.md)); 2-vCPU guest stalls timers: **BLOCKED**, no multi-core claim |
| Product scenarios (3 runs) | harness clean (no stop condition, restore failures 0). Control path, enforcement, restore, MODIFY, leak detection **PASS x3**. **S1 FAIL x3; S2 FAIL x3.** S9 NOT RUN |
| Release readiness | **NOT READY.** Short windows are not enforced within budget on this guest; native hardware and multi-core untested |
| Governor start | only for the authorised test runs on the disposable guest. No boot entry, no service, no production use, nothing starts it automatically. **No new authorisation exists**; a new target test needs separate explicit approval. Scope: [docs/STARTUP_REPORT.md](docs/STARTUP_REPORT.md) |
| SDP patchset | 233/233 applicable `patchset806` pins verified; the aggregate is **not registered** (needs the user's own credentialed CLT `-installPackage`) |

## How it is meant to work

The design below was implemented; its measured behaviour and limits are in [docs/RESULTS.md](docs/RESULTS.md) and [docs/LIMITS.md](docs/LIMITS.md).

1. **Accounting.** TimeFence reads each member's process CPU-time clock (`clock_getcpuclockid`) [A: cross-process read, Spike A].
2. **Event-driven detection.** It arms one CPU-time timer per member at `remaining / members`, delivered as a pulse to the governor's channel [A: cross-process timer, Spike B]. If that is refused, the pre-decided fallback is polling.
3. **Enforcement.**
   - **Adaptive mode** (default): when a partition's remaining budget drops below ε, its threads are demoted with `SchedSet` and restored at the next window [A: Spike C].
   - **Hard mode**: `SIGSTOP`/`SIGCONT`, only for workloads explicitly configured `mode=hard`.
4. **Membership.**
   - `tf run` launches a workload held (`SPAWN_HOLD`), registers it, arms its timer, then releases it.
   - Children of an enrolled process are **not** enrolled (S6, limit L3). The product subscribes to process-death notifications only; process-creation notifications work (Spike D) but are not used.

Documented constraints that bound what TimeFence can claim, from [docs/QNX_API_MATRIX.md](docs/QNX_API_MATRIX.md):
- Only one timer per CPU-time clock may exist system-wide.
- Timer accuracy is +1 tick.
- At most 50 timer events fire per tick.

## Architecture

`timefenced` is a single-threaded daemon. The portable accounting and governor logic in `src/core` never calls QNX. Everything QNX-specific sits behind the `tf_platform_t` function table in `src/qnx/platform_qnx.c`, so the same governor code also runs against a simulated platform on the host. Full detail: [docs/DESIGN.md](docs/DESIGN.md).

```mermaid
flowchart TB
    op(["Operator"]) --> tf["tf CLI<br/>status, show, events, create,<br/>modify, mode, join, remove, run"]
    tf -->|"control text, max 255 bytes"| rm

    subgraph daemon["timefenced: single thread, SCHED_RR prio 40, FIXED_PRIORITY channel"]
        direction TB
        rm["Resource manager<br/>/dev/timefence/ctl (0600 root)<br/>/dev/timefence/partitions (0444)<br/>/dev/timefence/events (0444)"]
        loop["Event loop<br/>one channel"]
        subgraph core["src/core: pure C, no QNX calls"]
            direction TB
            cfg["config.c<br/>strict control-text parser"]
            gov["governor.c<br/>evaluate, enforce, restore, roll window<br/>leak scan, 512-entry event ring"]
            acct["acct.c<br/>partitions, members, windows,<br/>admission rules"]
            bud["budget.c<br/>integer ns budget arithmetic"]
        end
        plat["src/qnx/platform_qnx.c<br/>implements tf_platform_t"]
    end

    rm --> cfg --> gov
    gov --> acct --> bud
    loop -->|"budget, process-death,<br/>window-deadline pulses"| gov
    gov -->|"tf_platform_t function table"| plat

    subgraph os["QNX 8.0 kernel and process manager"]
        direction TB
        clk["Per-process CPU-time clocks<br/>clock_getcpuclockid"]
        tmr["Timers with SIGEV_PULSE<br/>one CPU-budget timer per member<br/>one monotonic window-deadline timer"]
        proc["/proc/pid/ctl<br/>thread enumeration"]
        sched["SchedSet<br/>priority demotion"]
        sig["SIGSTOP / SIGCONT"]
    end

    plat -->|"read CPU time"| clk
    plat -->|"arm timers"| tmr
    plat -->|"list threads"| proc
    plat -->|"adaptive mode: demote to priority 1"| sched
    plat -->|"hard mode: stop and continue"| sig
    tmr -.->|"pulses"| loop

    subgraph apps["Enrolled workloads (a partition)"]
        direction TB
        m1["member process"]
        m2["member process"]
    end

    sched --> apps
    sig --> apps
    apps -.->|"CPU time consumed"| clk
```

Measured status: the design was exercised only on a 1-vCPU VirtualBox (NEM/WHP) QNX 8.0 guest, where short-window budget detection missed its S1 and S2 limits. See [docs/RESULTS.md](docs/RESULTS.md) and [docs/LIMITS.md](docs/LIMITS.md).

## Build and test

Host unit tests (Linux or WSL, any C11 compiler):

```sh
make test                      # or: scripts/build_host.sh
tests/host/mutation_check.sh   # checks that the tests catch real bugs (18 mutants)
scripts/validate_host.sh       # everything above + long property run + coverage; writes results/host/
python3 tools/environment_check.py   # what is installed; exit 0 = qcc built a test program (not: QNX runs)
```

QNX target (requires QNX SDP 8.0; see [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md)):

```sh
source ~/qnx800/qnxsdp-env.sh
scripts/build_qnx.sh           # builds the spikes with qcc -Vgcc_ntox86_64
scripts/run_qemu.sh start      # QNX 8.0 x86_64 image via mkqnximage
TF_TARGET=root@<ip> scripts/deploy_qemu.sh build/qnx/x86_64/spike_*
```

## Layout

```
include/timefence/   core headers (types, budget, acct, config)
src/core/            pure-C accounting engine and control-protocol parser (no QNX calls)
src/common/          shared helpers
tests/host/          host unit tests + mutation check
tests/spike/         feasibility-gate programs (QNX target only)
scripts/             host/QNX build, QEMU run, deploy
tools/               environment probe
docs/                environment, gate, risks, API matrix, limitations, test plan, log
results/             raw evidence only (see results/README.md)
```

## Documentation

- [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md): what is installed (verified)
- [docs/GATE.md](docs/GATE.md): feasibility gate, criteria fixed in advance, decision rules
- [docs/QNX_API_MATRIX.md](docs/QNX_API_MATRIX.md): every QNX API used, with doc links and verification state
- [docs/TECHNICAL_RISKS.md](docs/TECHNICAL_RISKS.md), [docs/LIMITATIONS.md](docs/LIMITATIONS.md)
- [docs/TEST_PLAN.md](docs/TEST_PLAN.md): host tests, plus target scenarios S1–S10 with pass criteria
- [docs/DEVELOPMENT_LOG.md](docs/DEVELOPMENT_LOG.md)
- Release documents: [docs/DESIGN.md](docs/DESIGN.md) (implemented vs planned), [docs/TRACEABILITY.md](docs/TRACEABILITY.md) (requirement to test to evidence), [docs/APS_MIGRATION.md](docs/APS_MIGRATION.md) (TimeFence is not an APS replacement), [docs/RESULTS.md](docs/RESULTS.md), [docs/LIMITS.md](docs/LIMITS.md), [docs/GATE_RESULT.md](docs/GATE_RESULT.md), [docs/STARTUP_REPORT.md](docs/STARTUP_REPORT.md)
- Phase-2 audit: [REPOSITORY_AUDIT](docs/REPOSITORY_AUDIT.md), [PARSER_SECURITY_AUDIT](docs/PARSER_SECURITY_AUDIT.md),
  [ENVIRONMENT_AUDIT](docs/ENVIRONMENT_AUDIT.md), [SCRIPT_AUDIT](docs/SCRIPT_AUDIT.md), [GATE_RESULT](docs/GATE_RESULT.md),
  [COMPETITIVE_AUDIT](docs/COMPETITIVE_AUDIT.md), [READINESS_DECISION](docs/READINESS_DECISION.md)

No uniqueness claim is made. QNX 8.0 has no Adaptive Partitioning, but it does have `SCHED_SPORADIC`
(per-thread CPU cap) and per-thread CPU-time clocks, and TTTech Auto sells MotionWise Schedule (certified, time-triggered)
for QNX 8.0. What TimeFence adds beyond those is a design intent until measured; see [docs/COMPETITIVE_AUDIT.md](docs/COMPETITIVE_AUDIT.md).

## License

Apache-2.0. See [LICENSE](LICENSE).
