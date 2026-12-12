# Repository audit (Phase A)

Audit date 2026-12-08. Built from the files that exist on disk now (`find`, `wc -l`, and the host runs below),
not from earlier notes. Where an earlier note disagreed with the disk, the disk wins and the difference is listed.

Tags: **[V]** verified by execution on this machine, **[S]** verified by reading the source, **[A]** assumption,
**[N]** not tested, **[D]** from QNX documentation.

## 1. State in one table

| Question | Answer |
|---|---|
| Git state | `git init` done, branch `main`, **no commits**. Nothing has been pushed anywhere. |
| Did any QNX code ever compile? | **No.** No `qcc` exists on this machine [V] (`results/environment/..._run3.txt`). |
| Did any QNX code ever run? | **No.** No QNX image exists, no QEMU installed [V]. |
| Which code compiles and runs on the host? | `src/core/*.c`, `src/common/utils.c`, all `tests/host/*.c` [V]. |
| Host test result | 5 suites, 58,902,020 checks, 0 failures; ASan + UBSan; 18/18 mutants killed [V] (`results/host/validation_summary.md`). |
| Feasibility gate | **BLOCKED** (see [GATE_RESULT.md](GATE_RESULT.md)). |
| QNX-specific numbers or claims | **None.** There are no [M] results. |

## 2. File inventory

At the time of writing: 52 files on disk (excluding `build/`, `.git/`, `.aqg/`). 41 of them, 5,245 lines, are
source/scripts/docs outside `results/` (this file excluded); the rest are `LICENSE`, this file and recorded evidence.
Line counts below come from `wc -l`.

### Pure-C core, compiled and tested on the host [V]
| File | Lines | Role |
|---|---|---|
| `include/timefence/types.h` | 26 | status codes (`TF_OK`, `TF_EINVAL`, `TF_ERANGE`, `TF_ENOENT`, `TF_EEXIST`, `TF_ENOSPC`, `TF_EBUSY`), `tf_ns_t` |
| `include/timefence/budget.h`, `src/core/budget.c` | 40 / 46 | integer-ns budget math, validation, arming share, enforce threshold |
| `include/timefence/acct.h`, `src/core/acct.c` | 103 / 371 | partitions (≤16) × members (≤64), windows, admission, pending reconfiguration, removal |
| `include/timefence/config.h`, `src/core/config.c` | 61 / 351 | control-command parser (`create/modify/remove/join`) |
| `src/common/utils.c` | 22 | `tf_status_str` |

### Host tests [V]
| File | Lines | Checks (default run) |
|---|---|---|
| `tests/host/test_budget.c` | 128 | 45 |
| `tests/host/test_acct.c` | 304 | 217 |
| `tests/host/test_config.c` | 187 | 115 |
| `tests/host/test_parser_audit.c` | 658 | 889 |
| `tests/host/test_properties.c` | 673 | 58,900,754 (seeded generator, **not** a coverage-guided fuzzer) |
| `tests/host/tf_test.h` | 55 | tiny CHECK harness |
| `tests/host/mutation_check.sh` | 36 | 18 mutants on a temp copy, all killed [V] |
| `tests/scripts/test_deploy_args.sh` | 57 | 24 checks on `deploy_qemu.sh` with **stub** ssh/scp [V] (shell logic only) |
| `tests/scripts/test_qnx_scripts_guards.sh` | 56 | 16 checks on `run_qemu.sh` / `build_qnx.sh` guards with **stub** mkqnximage/qcc [V] (shell logic only) |

### QNX target source, never compiled, never run [N]
| File | Lines | Role | Compiles on host? |
|---|---|---|---|
| `tests/spike/spike_common.h` | 87 | shared output helpers (`ENV,`/`CSV,`/`RESULT` lines), reads `clock_getres` | no (QNX headers) |
| `tests/spike/spike_hog.c` | 87 | CPU hog target, POSIX only | **yes**: `gcc -fsyntax-only -Wall -Wextra -Werror` passed in the earlier session; not re-run in this audit [V earlier] |
| `tests/spike/spike_governor.c` | 122 | Spike A: cross-process CPU clock read | no |
| `tests/spike/spike_timer.c` | 256 | Spike B: CPU-time timer + pulse | no |
| `tests/spike/spike_sched.c` | 167 | Spike C: thread enumeration + `SchedSet` | no |
| `tests/spike/spike_notify.c` | 156 | Spike D: process create/death notifications | no |

A host syntax pass over the QNX-only files is impossible without the QNX headers, and a hand-written stub header would
only prove my stub compiles. They are therefore **unverified source text**: expect compile errors on first `qcc`.

### Scripts
| File | Lines | State |
|---|---|---|
| `scripts/build_host.sh` | 6 | trivial wrapper for `make test` [V] |
| `scripts/validate_host.sh` | 155 | reproduces the whole host validation, writes `results/host/` [V] |
| `scripts/build_qnx.sh` | 68 | **hardened this audit**, guard paths tested with a stub qcc [V]; the compile path is unexecuted [N] |
| `scripts/run_qemu.sh` | 81 | **rewritten this audit**, tested with a stub mkqnximage [V]; never run against the real tool [N] |
| `scripts/deploy_qemu.sh` | 72 | **rewritten this audit**, 24 stub checks [V]; never run against a real guest [N] |
| `tools/environment_check.py` | 140 | read-only probe; run 3 times [V]; hardened this audit (private temp dir, `mkqnximage` and env-script probes) |

Details and findings for the scripts: [SCRIPT_AUDIT.md](SCRIPT_AUDIT.md).

### Documents
`README.md`, `docs/{ENVIRONMENT,GATE,QNX_API_MATRIX,TECHNICAL_RISKS,LIMITATIONS,TEST_PLAN,DEVELOPMENT_LOG}.md`
(Phase 0-2) and, from this phase, `PARSER_SECURITY_AUDIT`, `REPOSITORY_AUDIT` (this file), `SCRIPT_AUDIT`,
`ENVIRONMENT_AUDIT`, `GATE_RESULT`, `COMPETITIVE_AUDIT`, `READINESS_DECISION`.

### Empty placeholder directories
`config/`, `image/`, `workloads/`, `tests/target/`: created in Phase 0, contain nothing. They are not features.
Nothing exists for the governor, resource manager, CLI, workloads or scenarios S1-S10, **by design** (the gate decides the architecture first).

### Evidence on disk
`results/environment/` (3 probe runs, all HOST-ONLY), `results/host/` (summary + 4 raw logs). `results/qnx-gate/` is created
in this phase and holds **no measurements**.

## 3. Differences found between earlier notes and the disk

| Earlier statement | Disk |
|---|---|
| "37 files" (Phase 2 construction ledger) | 50 files now (new tests, docs, logs). The ledger count was a point-in-time number. |
| `docs/GATE.md` and `results/README.md` say raw spike logs go to `results/gate/` | Phase-2 instruction says `results/qnx-gate/`. Both READMEs now point to `results/qnx-gate/`; the criteria in GATE.md are untouched. |
| "9/9 mutants killed", "377 checks" (README, TEST_PLAN, DEVELOPMENT_LOG) | now 18/18 mutants; 1,266 hand-written checks (45 + 217 + 115 + 889) plus 58.9M property-test checks. Those docs are updated. |
| `tools/environment_check.py` docstring advertised `--markdown` | the flag never existed; removed from the docstring. |
| `results/host_mutation_run1.tmp` (stray scratch file) | deleted; the mutation run is reproduced in `results/host/mutation.log`. |

## 4. Unresolved API assumptions (none can be resolved without the SDK)

From [QNX_API_MATRIX.md](QNX_API_MATRIX.md), re-read for this audit. Status after this phase's documentation work:

| # | Assumption | Status |
|---|---|---|
| 1 | `clock_getcpuclockid(other_pid)` works cross-process | documented for POSIX ([D] `timing_execution_times.html`); permission needs are **[A]** → Spike A |
| 2 | `timer_create` on another process's CPU clock is allowed and fires | **[A]** → Spike B. Documented limits: one timer per CPU-time clock system-wide; accuracy ≥ timeout and < timeout + clock period [D] |
| 3 | `SchedSet` on another process's threads with `PROCMGR_AID_SCHEDULE`/`PRIORITY` | documented abilities [D]; real behaviour **[A]** → Spike C |
| 4 | `DCMD_PROC_TIDSTATUS` through `/proc/<pid>/ctl`, else `/as` | the path is not documented **[A]** → Spike C tries both |
| 5 | `procmgr_event_notify_add` CREATE/DEATH delivers the pid via `SIGEV_MAKE_UPDATEABLE` | documented [D]; **[A]** until Spike D |
| 6 | `mkqnximage --type=qemu --arch=x86_64 --run=-h` builds when needed, runs headless in the background, `--getip` waits for the guest | **now documented [D]** (mkqnximage reference page, updated 2026-11-05): `--run` rebuilds when options differ, `-h` is background headless with console in `output/qemu.out`. Not executed [N]. |
| 7 | the guest can be reached by `ssh`/`scp` as root | documented [D]: users root, qnxuser, user1..6, password = user name; scp/sftp usable. Not executed [N]. |
| 8 | `/tmp` is writable on the mkqnximage image (deploy default) | **[A]** unverified |
| 9 | `qcc -Vgcc_ntox86_64` is the right variant name for 8.0 | **[A]** (7.x name); `build_qnx.sh` now checks `qcc -V` lists it before building |
| 10 | CPU count / RAM options of `mkqnximage` | not in the documented option list on the reference page. Third-party sources use `--cpu=` and `--ram=` [A]. Verify with `mkqnximage --help=brief`; the scripts do not hardcode them. |
| 11 | a security policy may be enforced on the image and block `SchedSet`/timers | **[A]** from a third-party submission that needed `secpol` work; the default policy state of a plain `mkqnximage` image is unknown |
| 12 | `clock_getres` / tick | QNX 8 is tickless with per-core timers; default timers are tick-aligned (1 ms), settable only at boot with `procnto -C` [D, QNX staff forum post]. The spikes only *read* the resolution (`spike_common.h:79`), checked by grep. |

## 5. Risks to the project that this audit found

1. The entire QNX half of the project is unverified source text, with 7 days to the deadline (2026-12-15 14:00 ET).
2. The competitive position is weaker than the Phase-0/1 notes assumed; see [COMPETITIVE_AUDIT.md](COMPETITIVE_AUDIT.md).
3. Trust-boundary code (parser) has had only a same-author audit; an independent `/audit` needs the user's authorisation.
