# CI-0 host test results

All tests ran on the development host (Ubuntu 24.04.5 on WSL2, kernel 6.6.87.2; gcc 13.3.0; bash 5.2.21; dash 0.5.12-6ubuntu5; perl 5.38.2; GNU awk 5.2.1) on 2026-12-10. **No guest, VM, real `tracelogger`, real `traceprinter` or network was used.** Every external program the scripts call is a shim or fake from `tests/fixtures/` (`id pidin on sleep cp ssh scp`; fake `tracelogger`, `probe`, `instr_query`). The only trace-like content is the literal text `FAKE_KEV_FIXTURE_NOT_A_TRACE`. Each test run works in one `mktemp` directory under `/tmp` and removes it on exit; every run printed `TEMP_DIR_REMOVED=yes`.

## Result summary

| Stage | Command | Result |
|---|---|---|
| `iq_core.h` unit tests (gcc `-Wall -Wextra -Werror`, ASan + UBSan) | `tests/test_iq_core.c` | **66 checks, 0 failed** |
| Real `main()` of `instr_query.c` against a fake `TraceEvent()` (same flags) | `tests/test_instr_query_stub.sh` | **129 checks, 0 failed** |
| Shell suite under **dash** | `tests/test_ci0_scripts.sh dash` | **993 checks, 0 failed** (3 consecutive full runs, identical) |
| Shell suite under **bash --posix** | `tests/test_ci0_scripts.sh "bash --posix"` | **993 checks, 0 failed** (2 runs) |
| All of the above in one command | `RUN_MUTATION=0 bash run_host_tests.sh` | `OVERALL rc=0` |
| Mutation check (137 mutants: 123 in the shell scripts, 14 in `iq_core.h`) | `bash tests/mutation_check_ci0.sh all` | **135 KILLED, 0 SURVIVED, 0 INVALID, 0 NOT APPLIED, 2 EQUIVALENT (documented), 0 EQUIV-KILLED. PASS** |
| qcc compile-only build of `instr_query.c` against the real SDK headers | `build_ci0.ps1 -OutDir …\ci0\build` | **BUILD OK**, ELF64 x86-64, 19 968 bytes, sha256 `616d0be06fd23edd80cb27f6185c49024f2087c04741c8bd64326aa5fcb5cb68`, `-Wall -Wextra -Werror` clean, **not run, not copied anywhere**. Imports (`nm -u`): `TraceEvent alarm printf fprintf snprintf setvbuf strcmp puts exit atexit` + libc start-up |

Checks of the 993 per group (`TEST_GROUPS=<g>`): `usage_w` 267, `dry_w` 60, `pre_w` 104, `ok_w` 59, `err_w` 88, `cleanup_w` 20, `iq` 185, `host` 191, `static` 19.

## Coverage of the requirements in the brief

| Requirement | Where it is tested |
|---|---|
| dry-run (prints command, args, paths, privileges, files, cleanup) | `dry_w` (wrapper, with and without options, cleanup mode), `iq/dry`, `host/dry`: exact command lines are compared against the command the fake tracelogger really receives in `ok_w` |
| **no execution in dry-run** | `dry_w`, `iq/dry`, `host/dry`: run as a non-root user with nonexistent paths; assert the fakes were never called (no `tl.cmdline`, `probe.cmdline`, `iq.ran`, `on.log`, `procs`, `ssh.log`, `scp.log`), no outdir, no RAM file, a live recorded process and the RAM copy survive a dry-run cleanup |
| missing executable | `pre_w` (tracelogger missing, not executable, probe missing, not executable, `on` missing, `pidin` missing/failing), `iq/pre` (binary missing / not executable), `host/usage` (missing deploy file) |
| invalid arguments | `usage_w` (267 checks: label, paths, `..`, shell characters, every numeric bound, filters 5/8/9/x, 7 filters, attrs with `::` `TRACE_` `=`, 9 attrs, buffers, max-size, duplicates, dry-run+execute, missing probe, cleanup with probe), `iq/usage` (`iq` group, 185 checks in total), `host/usage` (`host` group, 191 checks in total) |
| output paths | outdir absolute-only, no `..`, must not exist (existing evidence untouched), parent must exist; destination of the host driver must not exist |
| exit-code propagation | wrapper 0/20/21/22/23/24/25/26 incl. precedence (`prec_23_24`, `prec_25_23`); probe 0/10/11/12 pass-through and 23 for abnormal (exit 99, killed by signal, no result line, status/result mismatch); host driver 0/10/11/12/40/41/30/9/1 |
| error handling | tracelogger fails early (probe not started, original error preserved), exits early, never creates its file, fails late; probe fails; either watchdog fires; leftover tracelogger/probe process; corrupted copy (RAM copy kept, explicit cleanup removes it); scp failure; cksum mismatch |
| cleanup | `cleanup_w`: kills only recorded PIDs whose name still matches (a recycled-PID case is **not** killed), removes only the RAM copy, keeps evidence, idempotent, malformed PIDs ignored, a foreign tracelogger is reported (exit 26) and left running, missing outdir exit 22 |
| metadata generation | `ok_w`/`iq/meta`: label, start/end UTC format, full tracelogger and probe command lines, cksums, wrapper arguments, `uname`, `id`, environment check, pids, status keys |
| preservation of original output and errors | tracelogger `.out`, probe stdout/stderr files, probe stdout echoed first by the query wrapper, probe stderr echoed |
| temp directory cleaned | every run ends with `TEMP_DIR_REMOVED=yes` |
| static safety | no `reboot shutdown slay pkill killall` or recursive `rm`; no `traceprinter`, `timefenced` start or `-M` on any executable line; no obvious bashisms in the guest scripts |

## Defects the tests and the mutation check found (all fixed before this report)
1. **Tracelogger watchdog kept counting after tracelogger had exited** (found by the `probe_hang` case): on a probe longer than `duration + 10 s` the watchdog would later signal a PID that no longer belonged to tracelogger and report "watchdog fired" for a normal run. Fixed: tracelogger's own subshell raises the stand-down marker the moment tracelogger exits, the watchdog's second kill is skipped once the marker exists; regression test `slow_probe`; mutant W83 reverts the fix and is killed.
2. The host driver accepted `--attr a=b=c`, which the guest wrapper rejects. Fixed: the host validation is now identical.
3. A race in the early-failure detection (tracelogger that dies right after opening its file) was closed with a 1 s settle and longer polling. The mutant that removes the settle (W90) is documented as equivalent on the host because the fake clock is scaled; the settle matters on a real, slower start.
4. Reading the installed usage text showed that `-F N` **disables** class N. The first dry-run example (`--filter 1 --filter 2 --filter 3`) would have switched off the interrupt events a timer-lateness trace needs. Corrected to `--filter 1` and the wrapper now prints a reminder; documented in `CI0_DESIGN.md` and the approval packets.
5. Mutation rounds exposed test gaps (a second check masking the `pidin`-missing refusal, refusal reasons not asserted, a tracelogger-leftover branch and an unknown-status/no-result branch never exercised); tests were added for each. The first mutation baseline also caught the `--attr` inconsistency in item 2.

## Mutants that are not killed, and why
* **W64** `[ -n "$A" ] && [ "$A" = "$B" ]` → `[ "$A" = "$B" ]`: it would matter only if `cksum` failed on both the RAM file and the copy, which requires a missing source that cannot occur at that point. Documented equivalent.
* **W90** removal of the 1 s settle: the host fakes use a scaled clock, so a timing race that exists only with a real, slower tracelogger cannot be reproduced. Documented as untestable on the host.

## What these tests do not show
* Nothing here ran on QNX; **QNX ksh compatibility is untested** (no `ksh`/`mksh`/`busybox`/`shellcheck` installed here). The guest scripts avoid the usual bashisms, and a static test checks for them.
* The fake `pidin ar` copies the **assumed** column layout (pid, then program path); a real layout that differs would not be noticed here.
* The fakes cannot show how the real `tracelogger` treats `-s`, `SIGINT`, a full `/dev/shmem` or a missing `libtracelog.so.1`.
* Passing tests prove the scripts do what this document says against the fakes; they do not prove a trace is useful or cheap, and no trace was parsed.

## Full mutation listing (final run)
```text
== baseline ==
BASELINE PASS: TEMP_DIR_REMOVED=yes | CI0_STUB_TESTS checks=129 failed=0 | test_iq_core: 66 checks, 0 failed
== mutants ==
KILLED       W01         duration upper bound 120 -> 999
KILLED       W02         duration lower bound 5 -> 0
KILLED       W03         probe-limit upper bound 600 -> 9999
KILLED       W04         probe-limit lower bound 20 -> 1
KILLED       W05         filter 5 (unused class) allowed
KILLED       W06         filter 8 allowed
KILLED       W07         max filters 6 -> 7
KILLED       W08         max attrs 8 -> 9
KILLED       W09         attr TRACE_ names allowed
KILLED       W10         label length 47 -> 48
KILLED       W11         '..' in paths allowed
KILLED       W12         invalid characters in probe arguments accepted
KILLED       W13         relative path allowed (abs check dropped)
KILLED       W14         duplicate --label allowed
KILLED       W15         dry-run+execute together allowed
KILLED       W16         max-size 12G allowed
KILLED       W17         buffers upper bound 64 -> 640
KILLED       W18         cleanup accepts a probe command
KILLED       W19         missing probe accepted
KILLED       W20         default mode becomes execute
KILLED       W21         dry branch never taken
KILLED       W22         -M added to the tracelogger command
KILLED       W23         duration not passed (-s 1)
KILLED       W24         label attribute renamed
KILLED       W25         -v dropped
KILLED       W26         buffers option letter -k -> -b
KILLED       W27         ring option letter -r -> -R
KILLED       W28         wide option letter -w -> -W
KILLED       W29         probe watchdog bound printed wrongly
KILLED       W30         dry-run does not state the root requirement
KILLED       W40         root check dropped
KILLED       W41         TRACELOGGER_ARGS set-but-empty slips through
KILLED       W42         tracelogger exec bit not checked
KILLED       W43         probe exec bit not checked
KILLED       W44         missing on not refused
KILLED       W45         missing pidin not refused
KILLED       W46         failing pidin not refused
KILLED       W47         timefenced not in the refusal list
KILLED       W48         tracelogger not in the refusal list
KILLED       W49         tf_ipc not in the refusal list
KILLED       W50         /dev/timefence check dropped
KILLED       W51         existing RAM file not refused
KILLED       W52         existing outdir not refused
KILLED       W53         missing parent not refused
KILLED       W60         probe is run even if tracelogger died early
KILLED       W61         tracelogger exit status ignored
KILLED       W62         probe exit status ignored
KILLED       W63         RAM copy removed without verification
EQUIVALENT   W64         empty checksum accepted -- a failed cp with a failed cksum of both files would need a missing source; the cp-corruption test covers the unequal case only
KILLED       W65         kev never copied
KILLED       W66         RAM copy kept after verified copy
KILLED       W67         precedence: watchdog reported as 24
KILLED       W68         precedence: tracelogger failure reported as 24
KILLED       W69         probe failure reported as 23
KILLED       W70         cleanup/collect failure reported as 25
KILLED       W71         exit status always 0
KILLED       W72         status file records the wrong exit
KILLED       W73         start_utc not recorded
KILLED       W74         tracelogger command not recorded
KILLED       W75         env check not recorded
KILLED       W76         probe pid not recorded
KILLED       W77         probe stderr merged into stdout
KILLED       W78         tracelogger output not preserved
KILLED       W79         probe watchdog bound: ticks +8
KILLED       W80         tracelogger watchdog bound: ticks +8
KILLED       W81         probe watchdog signal TERM instead of KILL
KILLED       W82         tracelogger watchdog first signal HUP instead of INT
KILLED       W83         tracelogger watchdog never told to stand down (regression: fired after a normal exit)
KILLED       W84         watchdog marker for the probe not read
KILLED       W85         watchdog marker for tracelogger not read
KILLED       W86         leftover probe not detected
KILLED       W87         leftover tracelogger not detected
KILLED       W88         kev missing not reported
KILLED       W89         pids file lacks tracelogger name
EQUIVALENT   W90         sleep settle removed (race against early exit) -- timing-only: with the scaled fake sleep the early-exit fake still wins the race (settle matters on a real, slower tracelogger start)
KILLED       W100        identity check dropped (kills any PID)
KILLED       W101        RAM copy not removed
KILLED       W102        leftover tracelogger not reported
KILLED       W103        missing outdir reported as 21
KILLED       W104        probe not cleaned
KILLED       W105        dry-run of cleanup falls through to execution
KILLED       Q01         exit 0 mapped to NOT_INSTRUMENTED
KILLED       Q02         exit 10 mapped to QUERY_FAILED
KILLED       Q03         exit 11 mapped to NOT_INSTRUMENTED
KILLED       Q04         exit 12 mapped to QUERY_FAILED
KILLED       Q05         probe status not passed through
KILLED       Q06         abnormal status reported as 21
KILLED       Q07         IQ_RESULT/status disagreement accepted
KILLED       Q08         empty result with unknown status accepted
KILLED       Q09         binary exec bit not checked
KILLED       Q10         existing outdir not refused
KILLED       Q11         missing parent not refused
KILLED       Q12         default mode becomes execute
KILLED       Q13         label length 47 -> 48
KILLED       Q14         '..' allowed
KILLED       Q15         probe stderr not echoed
KILLED       Q16         probe stderr merged into stdout file
KILLED       Q17         probe stdout not echoed
KILLED       Q18         binary run twice
KILLED       Q19         dry-run executes the binary
KILLED       Q20         dry-run creates the outdir
KILLED       Q21         binary checksum not recorded
KILLED       Q22         end time not recorded
KILLED       H01         deploy query approval packet CI-1 -> CI-2
KILLED       H02         deploy trace approval packet CI-2 -> CI-1
KILLED       H03         query approval packet CI-1 -> CI-2
KILLED       H04         trace approval packet CI-2 -> CI-1
KILLED       H05         approval check disabled
KILLED       H06         default mode becomes execute
KILLED       H07         existing dest not refused
KILLED       H08         ssh status 255 passed through for query
KILLED       H09         scp failure reported as 40
KILLED       H10         trace anomaly reported as success
KILLED       H11         missing status file reported as success
KILLED       H12         filter 8 allowed
KILLED       H13         TRACE_ attr allowed
KILLED       H14         host timeout shortened
KILLED       H15         relative tracelogger allowed
KILLED       H16         cksum mismatch ignored
KILLED       H17         query deploy set also copies the trace wrapper
KILLED       H18         dry-run still contacts the guest
KILLED       H19         query dry-run creates dest
KILLED       H20         retry: ssh run twice
KILLED       C01         rc == -1 -> rc == -2 (core:1 stub:1)
KILLED       C02         negative values below -1 not rejected (core:0 stub:1)
KILLED       C03         noinstr comparison inverted (core:1 stub:1)
KILLED       C04         support flag test inverted (core:1 stub:1)
KILLED       C05         extra bits not masked (core:1 stub:1)
KILLED       C06         NOT_INSTRUMENTED exit code 10 -> 11 (core:1 stub:1)
KILLED       C07         QUERY_FAILED exit code 11 -> 10 (core:1 stub:1)
KILLED       C08         UNEXPECTED exit code 12 -> 11 (core:1 stub:1)
KILLED       C09         usage exit code 2 -> 0 (core:1 stub:1)
KILLED       C10         verdict name typo (core:1 stub:1)
KILLED       C11         EPERM name wrong (core:1 stub:1)
KILLED       C12         double --dry-run accepted (core:1 stub:1)
KILLED       C13         unknown argument accepted (core:1 stub:1)
KILLED       C14         INSTRUMENTED exit code 0 -> 1 (core:1 stub:1)
== summary ==
mutants listed: 137  killed: 135  survived: 0  invalid: 0  not-applied: 0  equivalent(documented): 2  equiv-killed(stale): 0
MUTATION CHECK: PASS
exit=0
```
