# CI-0 design: kernel-trace wrapper and one-call instrumentation query probe

Status: **CI-0 only. Offline tooling, host-tested. Nothing in this directory has been run on any QNX guest, VM or target.**
Date of work: 2026-12-10. Project status line is unchanged: *NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.* No blocker was marked resolved by CI-0.

This document says what was built, what was verified from files on the host (and how), what is only assumed, and what the tools deliberately do not do. Companion files: `CI0_HOST_TEST_RESULTS.md`, `CI0_DRY_RUN_OUTPUT.md`, `CI0_INTEGRITY_REPORT.md`, `CI0_APPROVAL_REQUESTS.md`.

## 1. What was built

| File | Runs where | Purpose |
|---|---|---|
| `iq_core.h` | linked into the probe | Pure decision logic (no QNX includes): turns the return value of the query call into one of four verdicts and an exit code. |
| `instr_query.c` | guest (never run yet) | **The one-call probe.** Calls `TraceEvent(_NTO_TRACE_QUERYSUPPORT)` once and prints what came back. Changes nothing. |
| `instrumentation_query.sh` | guest (never run yet) | POSIX-sh wrapper: dry-run by default; with `--execute` runs the probe once, keeps stdout, stderr, metadata and a status file in a new directory, passes the probe's own exit status through. |
| `trace_wrapper.sh` | guest (never run yet) | POSIX-sh wrapper for **one bounded `tracelogger` capture around one probe program**, with watchdogs, evidence files, verified copy-out of the `.kev` file, and an explicit `--cleanup` mode. Dry-run by default. |
| `ci0_host.sh` | development host (bash) | The only component that can reach a guest (deploy / query / trace over ssh+scp). Dry-run by default; `--execute` additionally needs an approval variable naming the approved packet (`CI-1` or `CI-2`). Never retries. |
| `build_ci0.ps1` | development host | qcc **compile-only** build of `instr_query.c` into a new directory (refuses an existing one). Runs nothing. |
| `tests/` | development host | `test_iq_core.c`, `test_instr_query_stub.sh`, `test_ci0_scripts.sh`, `mutation_check_ci0.sh`, fixtures (shims and fakes). |
| `run_host_tests.sh` | development host | Runs all host stages. |

Names and languages follow the existing project conventions (guest-side POSIX `sh` wrapper with refusals and a priority-55 PID-only watchdog as in `probe_remote.sh`; a host driver with `--dry-run`, "refuse an existing destination" and "never retry" as in `run_one.sh`; C for the probe, as for `c4_matrix` / `timer_probe2`; the same `qcc` compile-only flags). The deliverable list in the brief asked for `instrumentation_query.sh` "or appropriate implementation": the query itself must be a C program (it is a system call with no shell equivalent), so the `.sh` is its wrapper.

## 2. Verified facts (from files on this host; nothing was executed on a target)

| Fact | Evidence |
|---|---|
| `tracelogger` for the target is in the SDK at `C:\Users\prajw\qnx800\target\qnx\x86_64\usr\sbin\tracelogger` (24 760 bytes, sha256 `e3358eec93de171958ae08bd6738be29fb454a42a6d589f6342cb7444d974911`, POSIX cksum `3620529654 24760`). It is a PIE x86-64 ELF that **needs** `libtracelog.so.1`, `libc.so.6`, `libgcc_s.so.1` | file listing; `ntox86_64-readelf -d` (static inspection only) |
| `libtracelog.so.1`: `...\target\qnx\x86_64\lib\libtracelog.so.1`, 37 208 bytes, sha256 `dcaae2536909564b26485d6e414d51cd858f20f59ccba8367a66a2c6a5613921`, cksum `519158771 37208` | file listing |
| `traceprinter`: target `...\x86_64\usr\bin\traceprinter` (177 848 bytes) and host `C:\Users\prajw\qnx800\host\win64\x86_64\usr\bin\traceprinter.exe` (512 253 bytes, sha256 `75b8f5a59d433418c90ba56ac4e7297b7f35f5345fbe60690d8fb0a5a740539f`). **CI-0 never ran traceprinter on trace data; none exists.** (Earlier in the work for the profiling strategy `traceprinter.exe -h` was started once to look for usage text: it printed only `unknown option -- h`. No trace file was involved. It is not used by any CI-0 tool.) | file listing |
| The only `procnto*` kernel in this SDK's `target\qnx\x86_64\boot\sys` is `procnto-smp-instr` (69 979 000 bytes); there is no plain `procnto-smp` there | directory listing |
| SDK header `target\qnx\usr\include\sys\trace.h` defines `_NTO_TRACE_QUERYSUPPORT` = `(1<<28)\|41` = `0x10000029`, `_NTO_TRACE_NOINSTRSUPP` = `0`, `_NTO_TRACE_SUPPINSTR` = `1` | header read; the probe's output echoes these compile-time values; the host stub copies them |
| The probe compiles with the real SDK headers, `-Wall -Wextra -Werror`, no stub: `qcc -Vgcc_ntox86_64 -std=gnu11 -Wall -Wextra -Werror -O2 -g`. ELF64 x86-64, 19 968 bytes, sha256 `616d0be06fd23edd80cb27f6185c49024f2087c04741c8bd64326aa5fcb5cb68` (this particular build; `-g` embeds the staging path, so a rebuild from another stage directory will hash differently). Imported symbols: `TraceEvent alarm printf fprintf snprintf setvbuf strcmp puts exit atexit` plus libc start-up. No file, process or network call | `build/` + `nm -u` (static inspection; **not run**) |
| The installed 8.0.0 `tracelogger` option set (from the strings of the binary): `[-acrw] [-n num] [-k num] [-b num] [-F [0-7]] [-s seconds] [-f file] [-d1] [-P] [-R] [-M -S max_filesize] [-A key=value] [-v]`, also `-D`, `-E`, `-p`. **There is no `-u`.** `-F N` is described as *disabling* class N: 1 kernel calls, 2 interrupt, 3 process, 4 thread, 5 unused, 6 communication, 7 system, 8 hypervisor. `-k` kernel buffers per CPU (default 8 of ~16 k), `-s` timed mode ("also accepts fractions"), `-S` max file size, `-r` ring mode, `-w` wide events, `-f` output file (default `/dev/shmem/tracebuffer.kev`), `-v` verbosity. `-M` = "direct mapping mode (-S required)"; an existing output file is **unlinked** ("`Warning - %s already existed, unlinked it!`"). The environment variable `TRACELOGGER_ARGS` is read | strings recorded in the earlier step (`tracelogger_strings.txt`) |
| The guest image **recipe** (not the running system) lists the trace tools: `C:\tf-qnx\vbox\output\build\system.build` line 50 `lib/libtracelog.so.1`, line 74 `bin/tracelogger=usr/sbin/tracelogger`, line 227 `bin/qconn=usr/sbin/qconn`; `startup.sh` line 69 starts `qconn`; `ifs.build` line 22 names `procnto-smp-instr`. All of this is build-recipe evidence only | files read; **nothing was queried on the guest** |

### Correction of an earlier statement (historical file left untouched)
`../CODELAB_RESEARCH.md` (row after "The SDK ships `tracelogger`...") says `tracelogger`/`traceprinter`/`qconn` are not named in the guest image's `ifs.build`/`data.build` and that the guest therefore "may not contain `tracelogger`". The grep covered only those two recipe files. `system.build` **does** name `tracelogger`, `libtracelog.so.1` and `qconn`, and `startup.sh` starts `qconn`. The corrected position: the recipe suggests the trace tools are in the image, probably under `/system/bin` and `/system/lib` (the `system.build` paths; not confirmed), but that is still a recipe, not a fact about the running guest. CI-1 verifies it with a read-only `ls`. This also means CI-2 probably does **not** need to copy `tracelogger` from the SDK, so CI-0's `ci0_host.sh deploy --set trace` copies only the wrapper.

## 3. Answers to the technical-verification questions in the brief

| Question | Answer |
|---|---|
| Tracelogger availability and paths | Host SDK path and hashes above. Guest: recipe says yes, runtime unverified (CI-1). |
| `traceprinter.exe` | Present on the host (path above). Used only offline, on trace data that does not exist yet (CI-2 or later). |
| Documentation | Consulted online in the earlier codelab step and **not re-fetched during CI-0** (all rely on those notes): `tracelogger` utilities page, `TraceEvent()` library page, "How kernel event tracing works" and the command-line measurement page under `https://www.qnx.com/developers/docs/8.0/`. The exact URLs are in `../CODELAB_RESEARCH.md`. Where the online page and the installed binary differ (`-u`, the meaning of `-M`), **the installed binary wins** and the wrapper avoids both options. |
| Supported options for this QNX version | The set above (installed binary). The wrapper uses only `-f -s -F -k -S -r -w -A -v`. It never uses `-M`, `-u`, `-d1`, `-c`, `-n`, `-D`, `-E`, `-P`, `-R`, `-p`, `-a`, `-b`. |
| Does the guest need `procnto-smp-instr`? | Kernel event tracing needs an instrumented kernel (documented). This SDK ships only the instrumented variant for x86_64, and the guest recipe names it. **That is not evidence about the running kernel**; the one-call query (CI-1) is. |
| Can instrumentation be queried at runtime? | Yes, according to the header and the `TraceEvent()` page: `TraceEvent(_NTO_TRACE_QUERYSUPPORT)` needs no ability and returns `_NTO_TRACE_SUPPINSTR` (instrumented), `_NTO_TRACE_NOINSTRSUPP` (not), or `-1` with `errno`. The probe implements exactly that. **Its behaviour on the real guest has never been observed**; a kernel that lacks the call could answer with an error rather than `NOINSTRSUPP`, which the probe reports as `QUERY_FAILED`, never as `NOT_INSTRUMENTED`. |
| Permissions | `tracelogger`: documented as root-only (QNX utilities page; **the installed binary's strings do not contain a root message, so enforcement is not verified**). Capturing events needs `PROCMGR_AID_TRACE` (documented); root has it. The query needs none (documented). The wrapper refuses to start unless `id -u` is 0 and `on` (priority-55 watchdog) exists. |
| Expected trace-file format | A QNX kernel event file (`.kev`), "logs events into an event file" (usage text). Its internal format was not inspected; there is no sample. |
| Parser | **None written.** No genuine trace output exists and none was authorised in CI-0. The wrapper only copies, checksums and sizes the file. A test fixture writes the literal text `FAKE_KEV_FIXTURE_NOT_A_TRACE`, which is not a trace and is not parsed by anything. |

## 4. The probe: `instr_query.c` + `iq_core.h`

Verdict table (the call's raw result `rc`, `errno` taken right after the call):

| `rc` | Verdict (`IQ_RESULT=`) | Exit status | Meaning |
|---|---|---|---|
| has the support bit (`rc & 1`, i.e. `1`, or `1` plus other bits) | `INSTRUMENTED` | 0 | The running kernel says tracing support is present. Other bits are printed as `IQ_EXTRA_BITS` and not interpreted. |
| `0` (exactly `_NTO_TRACE_NOINSTRSUPP`) | `NOT_INSTRUMENTED` | 10 | The kernel answered "no". **Unavailable instrumentation.** |
| `-1` | `QUERY_FAILED` | 11 | The call itself failed. `IQ_ERRNO` / `IQ_ERRNO_NAME` are the evidence. **Says nothing** about instrumentation. |
| anything else (negative but not `-1`, nonzero without the support bit) | `UNEXPECTED_RETURN` | 12 | Outside the documented contract. Raw value printed. |
| bad command line | (none) | 2 | `instr_query` takes no argument or exactly `--dry-run`. |

* "Unavailable instrumentation" (10) and "query failure" (11) are different exit codes and different `IQ_RESULT` words, are separately tested (core, stub-main and wrapper level), and have a mutation check that fails if they are swapped.
* It prints the raw `IQ_RC` in decimal and hex; it never prints an interpretation without the raw value next to it.
* `--dry-run` prints `DRY_RUN=1 (TraceEvent() NOT called)` and exits 0; the stub test proves the fake `TraceEvent` is not called.
* `alarm(10)` bounds the program. It reads no recipe file, no image, no `uname`, and does not infer anything from names.
* The program does not start tracing, allocate a trace buffer, write a file, or contact another process.

`instrumentation_query.sh` adds: default dry-run; `--execute`; `--label` (A-Za-z0-9_-, at most 47), `--outdir` (absolute, `A-Za-z0-9_./-` only, no `..`, **must not exist**), `--binary` (absolute); exit 20 usage, 21 binary missing or not executable, 22 outdir problem, 23 abnormal (killed by a signal, unknown status, or the probe's status and its `IQ_RESULT` line disagree). The probe's 0/10/11/12 pass through unchanged. Files: `<label>.meta.txt` (label, binary + cksum, start, uname, id), `.stdout.txt`, `.stderr.txt`, `.status` (raw exit code, parsed result, `consistent=`, `wrapper_exit=`, end). The probe's own output is echoed to the caller unchanged.

## 5. The trace wrapper: `trace_wrapper.sh`

### 5.1 Command line
```
trace_wrapper.sh [--dry-run | --execute] --label L --outdir DIR --duration S --probe-limit S --tracelogger PATH
                 [--filter N]... [--buffers K] [--max-size SIZE] [--wide] [--ring] [--attr KEY=VALUE]...  -- PROBE [ARGS...]
trace_wrapper.sh [--dry-run | --execute] --cleanup --label L --outdir DIR
```
Nothing is guessed: `--tracelogger` has **no default** and the tracelogger option set is closed (above). Every value is validated before anything else happens (exit 20, nothing created): label `[A-Za-z0-9_-]{1,47}`; `--outdir`, `--tracelogger`, probe: absolute, `A-Za-z0-9_./-` only, no `..`; `--duration` 5..120; `--probe-limit` 20..600; `--filter` in `0 1 2 3 4 6 7`, at most 6 (class 5 is "unused" and class 8 exists only in the installed binary, so neither is offered); `--buffers` 1..64; `--max-size` digits with an optional trailing `K`/`M`; at most 8 `--attr`, none with `=` inside the value, `::` or `TRACE_` (the binary itself rejects "invalid use of characters" in attributes; this refuses earlier); probe arguments only `A-Za-z0-9_./=,-` (no spaces, no shell characters). Every option except `--filter` and `--attr` may be given once only; `--dry-run` and `--execute` are mutually exclusive.

**Filter semantics (installed usage text):** `-F N` **disables** event class N. For a timer-lateness question the classes to keep are interrupt (2), thread (4) and system (7); the earlier strategy note proposes disabling only kernel calls first, i.e. `--filter 1`. Disabling `--filter 2` would remove the timer interrupts, so the examples in this directory use `--filter 1` only. The choice of classes for a real run belongs to the CI-2 approval.

### 5.2 The tracelogger command it builds
```
TRACELOGGER -f /dev/shmem/ci0_<label>.kev -s <duration> [-F N]... [-k K] [-S SIZE] [-r] [-w] -A CI0_LABEL=<label> [-A key=value]... -v
```
* A regular file (`-f`), **not** `-M`: the installed binary defines `-M` as direct mapping and the online page as shared memory, and either way it unlinks an existing file. The earlier strategy note (`../QNX_PROFILING_STRATEGY.md`, "`-M -S size`") proposed `-M`; CI-0 deliberately deviates for that reason. The file lives in RAM (`/dev/shmem`), keeping disk I/O out of the measurement, and the size cap is `-S`.
* `-s` bounds the capture. **Not verified:** the installed usage text says the default mode is "iterations mode" with 32 iterations and `-s` selects "timed base mode"; whether `-s` alone overrides the iteration count is exactly what a real run (CI-2) has to show. If tracelogger runs longer than `duration + 10 s` the watchdog ends it and the run is reported as exit 25, not silently accepted.
* Not daemon mode (`-d1`), so tracelogger is a child that the wrapper can wait for and whose exit status is recorded.
* `TRACELOGGER_ARGS` in the environment is refused (the binary reads it and it would inject options).
* The destination environment variable `CI0_SHMEM_DIR` (default `/dev/shmem`) and `CI0_DEVTF` (default `/dev/timefence`) exist **for the host tests only**.

### 5.3 What `--execute` does, in order
1. Preconditions, all **before** anything is created (exit 21): `id -u` is 0; `TRACELOGGER_ARGS` is unset; tracelogger and the probe exist and are executable; `on` and `pidin` exist and `pidin ar` works; no process named `tracelogger`, `timefenced`, `tf_hog`, `tf_periodic`, `tf_ipc` (judged from `pidin ar`: the first column is the pid, the second the program path whose basename is compared; **that column layout is an assumption, see 8**); `/dev/timefence` does not exist; the RAM file does not exist. Then the evidence directory (exit 22): the parent exists and `--outdir` does **not** exist; it is created with `mkdir` (never overwritten).
2. Writes `<label>.meta.txt` (label, start, wrapper arguments, tracelogger and probe paths + cksums + full command lines, durations, the environment check, `uname`, `id`), `.procs_before.txt` (`pidin ar`), and `.pids.txt`.
3. Starts tracelogger in the background through a small subshell that records tracelogger's own PID, its exit status and a "stand down" marker for its watchdog. If it has already ended after about 1 s of observation (or never started), the **probe is not started**; exit 23.
4. Starts a priority-55 watchdog (`on -p 55 sh -c ...`) for tracelogger, then the probe (own stdout/stderr files), then a priority-55 watchdog for the probe. A watchdog only ever signals the **PID it was given** (tracelogger: `SIGINT`, then `SIGKILL` 5 s later; probe: `SIGKILL`), only after `duration + 10 s` (tracelogger) or `probe-limit + 10 s` (probe), checks every 5 s for a "stop" marker, and never kills by name.
5. After the probe ends it stops the probe's watchdog, waits for tracelogger's own `-s` window to end, stops its watchdog, copies the RAM file to `<label>.kev`, verifies the copy with `cksum`, and **removes the RAM file only after the verification**. A copy that does not verify is kept in RAM and reported (exit 26) so evidence is never destroyed on a doubt.
6. Writes `<label>.procs_after.txt` and checks with `pidin ar` that no tracelogger, probe or TimeFence process remains.
7. Writes `<label>.status` (tracelogger exit, probe exit, whether each watchdog fired, kev state/bytes/cksum, cleanup result, the failure list, wrapper exit, end time) and exits with the precedence **25 (a watchdog fired) > 23 (tracelogger failed) > 24 (probe exited non-zero) > 26 (collection or cleanup failure) > 0**. All individual results are in the status file; the first anomaly is a result, not a reason to run again.

### 5.4 Cleanup procedure (explicit)
`trace_wrapper.sh --execute --cleanup --label L --outdir DIR` reads `DIR/L.pids.txt`; for each recorded PID that is still alive **and whose current program name (from `pidin ar`) still equals the recorded name** it sends `SIGKILL` to that PID (so a recycled PID is never killed); removes `…/ci0_L.kev` (only a file whose name matches `$SHMEM/ci0_*.kev`); checks that no `tracelogger` process remains (a tracelogger it did not record is **reported, exit 26, and left running**: nothing is ever killed by name). The evidence directory is never deleted. Cleanup is idempotent. It does not stop or restart anything else, and it is the only thing to run after a failed run.

### 5.5 Dry run
`--dry-run` (the default) prints the exact tracelogger command, the probe command, the privileges, the checks that `--execute` would perform, every file it would create, the temporary RAM file, the cleanup and the exit map, then exits 0. It creates nothing, starts nothing and **does not look at the disk or the privileges**; the tests prove this with a non-root user, nonexistent paths and fakes that record any call. The output ends with `NOTE: a dry run shows the commands only; it does not prove that tracelogger, the probe or these options work on any target.` A dry run is documentation, not a compatibility test.

## 6. The host driver: `ci0_host.sh`
* `deploy --set query|trace --build-dir DIR`: copies `instr_query` + `instrumentation_query.sh` (set `query`, packet CI-1) or `trace_wrapper.sh` (set `trace`, packet CI-2) into `/tmp/tf-blocker/ci0/` on the guest and verifies every file by `cksum`.
* `query --label L --dest DIR`: one `ssh` that runs `instrumentation_query.sh --execute …`, one `scp` of the result directory into `DIR/L/` (**must not exist**), `SHA256SUMS`, `host_driver.txt`. The probe's 0/10/11/12 is the host exit status; anything else is 40 (ssh failed or unexpected remote status), 41 (scp failed).
* `trace --label L --dest DIR --duration … -- PROBE …`: one `ssh` running `trace_wrapper.sh --execute …` with host timeout `probe-limit + duration + 90 s`, one `scp`, `SHA256SUMS`; exit 0 only if the wrapper exited 0 and the status file arrived; otherwise 1 (anomaly).
* **Without `--execute` it prints the exact ssh/scp lines and contacts nothing.** `--execute` additionally requires `CI0_APPROVED=CI-1` (deploy query, query) or `CI0_APPROVED=CI-2` (deploy trace, trace); another value, even `CI-2` for a query, exits 30 before any network use. The approval variable is how an approved packet is recorded for one invocation; CI-0 never sets it.
* Same conventions as `run_one.sh`: ssh config `C:/tf-qnx/keys/ssh_config` (override `CI0_SSH_CONFIG`), alias `tf-qnx` (override `TF_GUEST`), no retry, no reboot, no reset. A frozen guest cannot run its own watchdog; the host timeout then ends the ssh session and **recovery is the user's decision**.

## 7. Safety properties that are enforced (and tested)
No `reboot`, `shutdown`, `slay`, `pkill`, `killall` or recursive `rm` in any script (static test). No `traceprinter`, `timefenced` start or `-M` anywhere in an executable line. No kill by name; every kill targets a recorded PID after an identity check (cleanup) or is issued by a watchdog that was handed exactly that PID. Existing evidence is never overwritten or deleted. Default mode is a dry run everywhere. The scripts write only under the given `--outdir` and the single RAM file `…/ci0_<label>.kev`.

## 8. Limitations and unknowns (all must be read before approving CI-1/CI-2)
1. **No code here has run on QNX.** The shell scripts were tested under dash and bash `--posix` on Ubuntu (WSL) with fakes. The guest shell is ksh-compatible; `ksh`, `mksh`, `busybox` and `shellcheck` are **not installed here, so QNX ksh compatibility is untested.** The scripts avoid arrays, `[[ ]]`, `local`, `echo -e`, process substitution and fractional sleeps, and a static test checks for these.
2. **`pidin ar` output format is assumed** (pid in column 1, program path in column 2, as `probe_remote.sh` relies on). The fake `pidin` in the tests copies that assumption. If the real layout differs, the process-name checks would fail closed in the safe direction for refusals (they may refuse or fail to find a leftover), but this is **unverified** until CI-1's read-only `pidin ar` capture.
3. Guest utilities the scripts use (`id uname date cksum wc head sed awk cat cp rm mkdir touch sleep tr kill on pidin`) are assumed present; CI-1 checks this read-only.
4. `tracelogger`: whether `-s` alone ends the run (section 5.2), whether it handles `SIGINT`, how it behaves when `/dev/shmem` is full, and whether `-S` limits a regular file as the usage text suggests, are unobserved.
5. `tracelogger` needs `libtracelog.so.1` (and libc, libgcc_s) on the guest; the recipe names the library, the running system is unchecked.
6. `/dev/shmem` capacity and guest RAM were not checked (CI-1 reads them). The cap `-S` bounds the file, not the dynamic buffers (`-b`, default up to 64 of ~11 k) nor the kernel buffers (`-k` × ~16 k per CPU).
7. Tracing perturbs timing, the overhead is not quantified in the documentation, and a guest-side trace cannot see the hypervisor/host. It can narrow where lateness arises relative to the guest kernel; it **cannot prove a root cause**. Traced and untraced controls are mandatory in CI-2.
8. The `qcc` build proves the probe compiles against the SDK headers and imports only the intended symbols. It does not prove the program works on the guest; the hash is for that build only.
9. `watchdog` timing relies on `sleep 5` granularity; the "fired" marker is written by the watchdog, so a watchdog that was never scheduled (a frozen guest) cannot report anything. The host timeout is the backstop.
10. The mutation check proves the tests detect wrong rules in these scripts (including the timing-sensitive tracelogger watchdog regression). Two mutants are documented as equivalent or untestable on the host (W64 empty-checksum guard, W90 settle-sleep timing); the final run killed 135 of 137 with 0 survivors (see `CI0_HOST_TEST_RESULTS.md`).

## 9. What CI-0 did **not** do
Did not start `timefenced`; did not connect to, start, stop, clone or modify any VM or guest; did not run `tracelogger` or `traceprinter` on anything; did not install anything; did not change production source or headers, thresholds, frozen evidence, QNX timer configuration, or Windows/Hyper-V/WSL/VirtualBox/BCD configuration; did not commit or push. The only writes outside this directory were the scratch/stage areas used by the build and the test runs (`C:\tf-qnx\build\ci0_<timestamp>` for the compile-only build, `/tmp` in WSL for the tests, both temporary or build-staging) and the scratchpad snapshots listed in `CI0_INTEGRITY_REPORT.md`.
