# CI-0 dry-run output (real output of the real scripts, nothing executed)

Captured 2026-12-10 by running each script in its **default dry-run mode** (or with `--dry-run`) under Ubuntu/WSL (`dash` for the guest-side scripts, `bash` for the host driver). A dry run prints the command, arguments, output paths, expected privileges, expected files created and expected cleanup, and **executes nothing, creates nothing and contacts nothing**. The tests prove that property (`dry_w`, `iq`, `host` groups in `CI0_HOST_TEST_RESULTS.md`).

**A dry run does not prove that any command works on a target.** It does not check that the binaries exist, that the caller is root, or that the guest is reachable. Those checks happen only with `--execute` (guest scripts) or with `--execute` plus the approval variable (host driver).

Conventions in this file: `<ts>` is the run date-time that will be chosen at execution; `<ci0>` is the `ci0` directory of this repository (which contains spaces, hence the placeholder); guest paths are literal. Sections A-C are what runs **on the guest**; D is what runs **on the host**. The parameters are exactly those proposed in `CI0_APPROVAL_REQUESTS.md` (CI-1 and CI-2). In sections A-C the tracelogger path `/system/bin/tracelogger` is the one the guest image recipe suggests; CI-1 will show whether it is right.

`-F 1` **disables** only the kernel-calls class (installed usage text). The wrapper prints that reminder whenever `--filter` is used.

### A. Guest side: instrumentation_query.sh (packet CI-1, step 2; this is what the host driver runs on the guest)

```text
$ sh /tmp/tf-blocker/ci0/instrumentation_query.sh --label ci1_query --outdir /tmp/tf-blocker/ci0/out/ci1_query --binary /tmp/tf-blocker/ci0/instr_query
DRY RUN (nothing executed, nothing created, nothing checked on disk)
tool:        instrumentation_query.sh (guest side)
would run:   /tmp/tf-blocker/ci0/instr_query
arguments:   (none)
privileges:  none documented as required (TraceEvent() 'query' commands do not need PROCMGR_AID_TRACE); not verified on any guest
api called:  TraceEvent(_NTO_TRACE_QUERYSUPPORT) once; no tracing started, no buffer allocated, no kernel setting touched
bounds:      the probe sets alarm(10); it is not retried
files that would be created (all under /tmp/tf-blocker/ci0/out/ci1_query):
  /tmp/tf-blocker/ci0/out/ci1_query/ci1_query.meta.txt  /tmp/tf-blocker/ci0/out/ci1_query/ci1_query.stdout.txt  /tmp/tf-blocker/ci0/out/ci1_query/ci1_query.stderr.txt  /tmp/tf-blocker/ci0/out/ci1_query/ci1_query.status
checks done only with --execute: binary exists and is executable; /tmp/tf-blocker/ci0/out/ci1_query does not exist (it is created, never overwritten)
cleanup:     none needed; nothing outside /tmp/tf-blocker/ci0/out/ci1_query is written; the directory is evidence and stays
result map:  exit 0 INSTRUMENTED | 10 NOT_INSTRUMENTED | 11 QUERY_FAILED | 12 UNEXPECTED_RETURN | 21 binary missing | 22 outdir problem | 23 abnormal
NOTE: a dry run shows the command only; it does not prove the binary or the call work on any target.
[exit status: 0]
```

### B. Guest side: trace_wrapper.sh (packet CI-2, step 3: traced idle and spin runs)

```text
$ sh /tmp/tf-blocker/ci0/trace_wrapper.sh --label tr_idle --outdir /tmp/tf-blocker/ci0/out/tr_idle --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=idle -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_idle --limit 120 --load idle
DRY RUN (nothing executed, nothing created, nothing checked on disk)
tool:        trace_wrapper.sh (guest side); tracelogger and the probe run on the guest, nothing runs on the host
privileges:  root REQUIRED (QNX documents tracelogger as root-only; enforcement not verified on any guest); `on` with priority 55 for the watchdog
preconditions checked at --execute (exit 21 if any fails): id -u = 0; TRACELOGGER_ARGS unset; /system/bin/tracelogger and /tmp/tf-blocker/timer_probe2 executable; `on` and `pidin` present;
             no tracelogger / timefenced / tf_hog / tf_periodic / tf_ipc process; /dev/timefence absent; /dev/shmem/ci0_tr_idle.kev absent; /tmp/tf-blocker/ci0/out/tr_idle absent (exit 22)
step 1 (tracelogger, background, output a regular file in RAM):
  /system/bin/tracelogger -f /dev/shmem/ci0_tr_idle.kev -s 30 -F 1 -k 16 -S 8M -A CI0_LABEL=tr_idle -A scenario=idle -v
  (note: -F N DISABLES event class N per the installed usage text: 1 kernel calls, 2 interrupt, 3 process, 4 thread, 6 communication, 7 system)
step 2 (probe, background, own stdout/stderr files):
  /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_idle --limit 120 --load idle
step 3 watchdogs (priority 55, record-PID-only): probe killed after 130 s; tracelogger sent SIGINT then SIGKILL after 40 s (+5 s)
step 4 wait for both; copy /dev/shmem/ci0_tr_idle.kev to /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.kev and verify by cksum; remove /dev/shmem/ci0_tr_idle.kev only after verification
step 5 verify with pidin ar that no tracelogger or probe process remains
files that would be created under /tmp/tf-blocker/ci0/out/tr_idle:
  /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.meta.txt /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.procs_before.txt /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.procs_after.txt /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.pids.txt /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.tracelogger.out /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.probe.stdout.txt
  /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.probe.stderr.txt /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.kev /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.status (+ helper files /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.tl.pid /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.tl.rc, stop/fired markers)
temporary file that would exist during the run: /dev/shmem/ci0_tr_idle.kev (RAM)
cleanup:     step 4/5 above; on any failure run:  trace_wrapper.sh --execute --cleanup --label tr_idle --outdir /tmp/tf-blocker/ci0/out/tr_idle
exit map:    0 ok | 20 usage | 21 refused | 22 outdir | 23 tracelogger failed | 24 probe nonzero | 25 watchdog fired | 26 collect/cleanup failure
NOTE: a dry run shows the commands only; it does not prove that tracelogger, the probe or these options work on any target.
[exit status: 0]
```

```text
$ sh /tmp/tf-blocker/ci0/trace_wrapper.sh --label tr_spin --outdir /tmp/tf-blocker/ci0/out/tr_spin --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=spin -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_spin --limit 120 --load spin
DRY RUN (nothing executed, nothing created, nothing checked on disk)
tool:        trace_wrapper.sh (guest side); tracelogger and the probe run on the guest, nothing runs on the host
privileges:  root REQUIRED (QNX documents tracelogger as root-only; enforcement not verified on any guest); `on` with priority 55 for the watchdog
preconditions checked at --execute (exit 21 if any fails): id -u = 0; TRACELOGGER_ARGS unset; /system/bin/tracelogger and /tmp/tf-blocker/timer_probe2 executable; `on` and `pidin` present;
             no tracelogger / timefenced / tf_hog / tf_periodic / tf_ipc process; /dev/timefence absent; /dev/shmem/ci0_tr_spin.kev absent; /tmp/tf-blocker/ci0/out/tr_spin absent (exit 22)
step 1 (tracelogger, background, output a regular file in RAM):
  /system/bin/tracelogger -f /dev/shmem/ci0_tr_spin.kev -s 30 -F 1 -k 16 -S 8M -A CI0_LABEL=tr_spin -A scenario=spin -v
  (note: -F N DISABLES event class N per the installed usage text: 1 kernel calls, 2 interrupt, 3 process, 4 thread, 6 communication, 7 system)
step 2 (probe, background, own stdout/stderr files):
  /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_spin --limit 120 --load spin
step 3 watchdogs (priority 55, record-PID-only): probe killed after 130 s; tracelogger sent SIGINT then SIGKILL after 40 s (+5 s)
step 4 wait for both; copy /dev/shmem/ci0_tr_spin.kev to /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.kev and verify by cksum; remove /dev/shmem/ci0_tr_spin.kev only after verification
step 5 verify with pidin ar that no tracelogger or probe process remains
files that would be created under /tmp/tf-blocker/ci0/out/tr_spin:
  /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.meta.txt /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.procs_before.txt /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.procs_after.txt /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.pids.txt /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.tracelogger.out /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.probe.stdout.txt
  /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.probe.stderr.txt /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.kev /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.status (+ helper files /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.tl.pid /tmp/tf-blocker/ci0/out/tr_spin/tr_spin.tl.rc, stop/fired markers)
temporary file that would exist during the run: /dev/shmem/ci0_tr_spin.kev (RAM)
cleanup:     step 4/5 above; on any failure run:  trace_wrapper.sh --execute --cleanup --label tr_spin --outdir /tmp/tf-blocker/ci0/out/tr_spin
exit map:    0 ok | 20 usage | 21 refused | 22 outdir | 23 tracelogger failed | 24 probe nonzero | 25 watchdog fired | 26 collect/cleanup failure
NOTE: a dry run shows the commands only; it does not prove that tracelogger, the probe or these options work on any target.
[exit status: 0]
```

### C. Guest side: trace_wrapper.sh explicit cleanup procedure (dry run)

```text
$ sh /tmp/tf-blocker/ci0/trace_wrapper.sh --cleanup --label tr_idle --outdir /tmp/tf-blocker/ci0/out/tr_idle
DRY RUN (nothing executed, nothing created, nothing checked on disk)
action:      explicit cleanup for label tr_idle
would read:  /tmp/tf-blocker/ci0/out/tr_idle/tr_idle.pids.txt (recorded PIDs)
would do:    for each recorded PID that is still alive AND whose process name (pidin ar, argv0 basename) still equals the recorded name: kill -9 that PID only
             remove the recorded RAM copy /dev/shmem/ci0_tr_idle.kev (only if it is a file named /dev/shmem/ci0_*.kev)
             verify with pidin ar that no tracelogger process remains
never:       kill by name, delete /tmp/tf-blocker/ci0/out/tr_idle or anything in it, touch any other file
privileges:  root (kill of a root-owned tracelogger; documented: tracelogger must be run as root)
exit:        0 clean | 22 outdir missing | 26 a process or the RAM copy could not be cleaned
NOTE: a dry run shows the commands only; it does not prove that tracelogger, the probe or these options work on any target.
[exit status: 0]
```

### D. Host side: ci0_host.sh (the only component that can reach a guest; nothing is contacted without --execute and the approval variable)

```text
$ bash ci0_host.sh deploy --set query --build-dir <ci0>/build
files to copy (host cksum):
  2407534798 19968 instr_query
  2466264358 6085 instrumentation_query.sh
DRY RUN (nothing executed, nothing contacted). Would run (approval packet CI-1 required):
  ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'mkdir -p /tmp/tf-blocker/ci0/out'
  scp -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes <the files above> tf-qnx:/tmp/tf-blocker/ci0/
  ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'chmod 755 /tmp/tf-blocker/ci0/instr_query /tmp/tf-blocker/ci0/instrumentation_query.sh; cksum /tmp/tf-blocker/ci0/instr_query /tmp/tf-blocker/ci0/instrumentation_query.sh'
NOTE: a dry run does not prove that the guest is reachable or compatible.
[exit status: 0]
```

```text
$ bash ci0_host.sh deploy --set trace --build-dir <ci0>/build
files to copy (host cksum):
  3601870494 21363 trace_wrapper.sh
DRY RUN (nothing executed, nothing contacted). Would run (approval packet CI-2 required):
  ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'mkdir -p /tmp/tf-blocker/ci0/out'
  scp -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes <the files above> tf-qnx:/tmp/tf-blocker/ci0/
  ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'chmod 755 /tmp/tf-blocker/ci0/trace_wrapper.sh; cksum /tmp/tf-blocker/ci0/trace_wrapper.sh'
NOTE: a dry run does not prove that the guest is reachable or compatible.
[exit status: 0]
```

```text
$ bash ci0_host.sh query --label ci1_query --dest results/qnx-gate/<ts>_trace_introspection
DRY RUN (nothing executed, nothing contacted, nothing created). Would run (approval packet CI-1 required):
mkdir "results/qnx-gate/<ts>_trace_introspection/ci1_query"   # refused if it already exists
timeout 60 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx "sh /tmp/tf-blocker/ci0/instrumentation_query.sh --execute --label ci1_query --outdir /tmp/tf-blocker/ci0/out/ci1_query --binary /tmp/tf-blocker/ci0/instr_query"
scp -r -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes "tf-qnx:/tmp/tf-blocker/ci0/out/ci1_query/*" "results/qnx-gate/<ts>_trace_introspection/ci1_query/"
sha256sum of the collected files -> results/qnx-gate/<ts>_trace_introspection/ci1_query/SHA256SUMS ; host_driver.txt records start/end and the return codes
NOTE: a dry run does not prove that the guest is reachable or that the tools work on it.
[exit status: 0]
```

```text
$ bash ci0_host.sh trace --label tr_idle --dest results/qnx-gate/<ts>_kernel_trace_probe --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=idle -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_idle --limit 120 --load idle
DRY RUN (nothing executed, nothing contacted, nothing created). Would run (approval packet CI-2 required):
mkdir "results/qnx-gate/<ts>_kernel_trace_probe/tr_idle"   # refused if it already exists
timeout 240 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx "sh /tmp/tf-blocker/ci0/trace_wrapper.sh --execute --label tr_idle --outdir /tmp/tf-blocker/ci0/out/tr_idle --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=idle -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_idle --limit 120 --load idle"
scp -r -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes "tf-qnx:/tmp/tf-blocker/ci0/out/tr_idle/*" "results/qnx-gate/<ts>_kernel_trace_probe/tr_idle/"
sha256sum of the collected files -> results/qnx-gate/<ts>_kernel_trace_probe/tr_idle/SHA256SUMS ; host_driver.txt records start/end and the return codes
NOTE: a dry run does not prove that the guest is reachable or that the tools work on it.
[exit status: 0]
```

```text
$ bash ci0_host.sh trace --label tr_spin --dest results/qnx-gate/<ts>_kernel_trace_probe --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=spin -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_spin --limit 120 --load spin
DRY RUN (nothing executed, nothing contacted, nothing created). Would run (approval packet CI-2 required):
mkdir "results/qnx-gate/<ts>_kernel_trace_probe/tr_spin"   # refused if it already exists
timeout 240 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx "sh /tmp/tf-blocker/ci0/trace_wrapper.sh --execute --label tr_spin --outdir /tmp/tf-blocker/ci0/out/tr_spin --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=spin -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_spin --limit 120 --load spin"
scp -r -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes "tf-qnx:/tmp/tf-blocker/ci0/out/tr_spin/*" "results/qnx-gate/<ts>_kernel_trace_probe/tr_spin/"
sha256sum of the collected files -> results/qnx-gate/<ts>_kernel_trace_probe/tr_spin/SHA256SUMS ; host_driver.txt records start/end and the return codes
NOTE: a dry run does not prove that the guest is reachable or that the tools work on it.
[exit status: 0]
```

### E. Refusals (neither reaches a guest)

```text
$ bash ci0_host.sh --execute query --label ci1_query --dest results/qnx-gate/<ts>_trace_introspection     # CI0_APPROVED not set
REFUSED: --execute needs the explicit user approval of packet CI-1 (set CI0_APPROVED=CI-1 for this one invocation); nothing was contacted
[exit status: 30]
```

```text
$ bash ci0_host.sh --execute query --label ci1_query --dest results/qnx-gate/<ts>_trace_introspection     # CI0_APPROVED=CI-2 (wrong packet)
REFUSED: --execute needs the explicit user approval of packet CI-1 (set CI0_APPROVED=CI-1 for this one invocation); nothing was contacted
[exit status: 30]
```

```text
$ sh trace_wrapper.sh --execute ...     # run here on the development host, not on a guest: refused before anything is created
REFUSED: must run as root (tracelogger requires root)
[exit status: 21]
```

```text
$ ls -d /tmp/ci0_dryrun_never_created      # proves the refused run created nothing
ls: cannot access '/tmp/ci0_dryrun_never_created': No such file or directory
```
