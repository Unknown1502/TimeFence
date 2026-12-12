# CI-0 approval gate: three separate approval requests

**CI-0 is finished and stops here.** Nothing below has been executed. No guest, VM or target was accessed. `timefenced` was never started. Each packet below needs its **own, explicit** "approved" from you; approval of one does not cover another, and broad access is not approval. Until you say so, the assistant will not run, deploy or connect to anything.

Status line, unchanged: *NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.* None of these packets can by itself resolve a blocker; the outcome of any of them is evidence, not an acceptance criterion, and a guest-side trace cannot prove a root cause (it cannot see the hypervisor or host).

How a packet is "armed": the host driver refuses `--execute` unless the environment variable names the approved packet for that one invocation (`CI0_APPROVED=CI-1` or `CI-2`). The assistant will set it only after the corresponding approval and only on the commands listed here. `<ts>` below is the run date-time chosen at execution; every destination directory is new (existing destinations are refused), and nothing is retried.

Shorthand: `CI0=results/qnx-gate/2026-12-10_product_rc1/codelab_investigation/ci0` and `BR=results/qnx-gate/2026-12-10_product_rc1/blocker_resolution`, both relative to the `timefence` directory; commands run from Git Bash in that directory. The guest is the existing running VM `timefence-qnx` (ssh alias `tf-qnx`, key file `C:/tf-qnx/keys/ssh_config`, as in the earlier packets); it is not rebooted, reset, cloned or snapshotted by any of these.

Recommended order if you approve several: **AR-1 → CI-1 → AR-3 → CI-2** (CI-2 needs AR-1's deployed `timer_probe2` and a CI-1 result of INSTRUMENTED; AR-3 gives untraced plain-timer data first). You may approve any subset, in any order, as long as each packet's stated prerequisites hold.

---

## Packet 1: CI-1: guest instrumentation query (read-only)

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | Establish, on the **running** guest and not from the build recipe: (a) does the running kernel report kernel-event instrumentation (`TraceEvent(_NTO_TRACE_QUERYSUPPORT)`); (b) are `tracelogger` and `libtracelog.so.1` present; (c) do the guest utilities the wrapper uses exist; (d) what does `pidin ar` look like (the wrapper assumes pid in column 1, program path in column 2); (e) how much RAM-backed space `/dev/shmem` has. No hypothesis about S1/S2. It is the prerequisite of CI-2. |
| 2 | Exact commands | See below (3 steps). |
| 3 | Expected side effects | **On the guest:** a new directory `/tmp/tf-blocker/ci0/` (with `out/`) holding two small files (the 19 968-byte probe and the wrapper script), then `/tmp/tf-blocker/ci0/out/ci1_query/` with four small text files. One ssh login session per command (login records as usual). The probe makes one read-only system call. No trace is started, no kernel or timer setting is touched, no daemon is started, nothing is installed. **On the host:** a new evidence directory `results/qnx-gate/<ts>_trace_introspection/` (never overwritten). |
| 4 | Required permissions | The ssh access that already exists (key in `C:/tf-qnx/keys/ssh_config`). The query is documented as needing no `PROCMGR_AID_TRACE` ability and no root, but the **login user** matters for CI-2 (tracelogger is documented root-only); step 3 prints `id` so you can see which user ssh lands in. No password, token or key is asked for or stored. |
| 5 | Runtime / resources | Seconds. About 25 kB copied. The probe sets `alarm(10)`; the host timeout is 60 s. |
| 6 | Watchdog / recovery | `alarm(10)` in the probe; host `timeout 60` on the ssh; no process is left running by design. Not retried. |
| 7 | Snapshot / backup | None needed: no persistent system change. The `timefence-qnx-baseline-1vcpu` snapshot is untouched. |
| 8 | Evidence output | `results/qnx-gate/<ts>_trace_introspection/ci1_query/` (`ci1_query.meta.txt`, `.stdout.txt`, `.stderr.txt`, `.status`, `host_driver.txt`, `SHA256SUMS`) and `…/ci1_readonly.txt` (step 3). |
| 9 | Stop conditions | Any host exit other than 0, 10, 11, 12; ssh/scp error; checksum mismatch at deploy; an unexpected process already present. The first anomaly stops the packet; **no retry**, no second attempt without your decision. |
| 10 | Cleanup | Optional, only if you want the guest directory gone: `ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'rm -r /tmp/tf-blocker/ci0'`. Not needed (files only in `/tmp`, which does not persist across a guest reboot), and recommended to keep until CI-2 is decided. |
| 11 | Risks | **Low.** What is *unknown*: the probe has been compiled against the SDK and tested on the host with a fake `TraceEvent`, never on QNX; the real return on this guest has not been seen. The two outcomes that matter are kept distinct on purpose: exit 10 `NOT_INSTRUMENTED` (the kernel said no) versus exit 11 `QUERY_FAILED` (the call itself failed; says nothing about instrumentation). |

**Step 1: deploy the two files (host command; the dry-run is shown in `CI0_DRY_RUN_OUTPUT.md`):**
```
CI0_APPROVED=CI-1 bash $CI0/ci0_host.sh --execute deploy --set query --build-dir $CI0/build
```
It runs `ssh … 'mkdir -p /tmp/tf-blocker/ci0/out'`, one `scp` of `instr_query` (sha256 `616d0be0…cb68`, cksum shown by the dry-run) and `instrumentation_query.sh`, then `chmod 755` and `cksum` on the guest, and compares each cksum with the host's. Ends with `DEPLOY OK` or `DEPLOY FAILED`.

**Step 2: run the query once:**
```
CI0_APPROVED=CI-1 bash $CI0/ci0_host.sh --execute query --label ci1_query --dest results/qnx-gate/<ts>_trace_introspection
```
which runs on the guest `sh /tmp/tf-blocker/ci0/instrumentation_query.sh --execute --label ci1_query --outdir /tmp/tf-blocker/ci0/out/ci1_query --binary /tmp/tf-blocker/ci0/instr_query` and copies the result directory back. Host exit status: **0 INSTRUMENTED, 10 NOT_INSTRUMENTED, 11 QUERY_FAILED, 12 UNEXPECTED_RETURN**, 40 ssh failed or unexpected remote status, 41 scp failed.

**Step 3: read-only look at the guest (one ssh, output saved to a new file):**
```
[ ! -e results/qnx-gate/<ts>_trace_introspection/ci1_readonly.txt ] && ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx 'uname -a; id; ls -l /system/bin/tracelogger /system/lib/libtracelog.so.1 /bin/tracelogger /usr/sbin/tracelogger /proc/boot/tracelogger 2>&1; cksum /system/bin/tracelogger /system/lib/libtracelog.so.1 2>&1; for c in id uname date cksum wc head sed awk cat cp rm mkdir touch sleep tr on pidin; do command -v $c >/dev/null 2>&1 && echo "present $c" || echo "MISSING $c"; done; echo "--- pidin ar"; pidin ar; echo "--- df"; df -h /dev/shmem /tmp 2>&1; echo "--- pidin info"; pidin info 2>&1' > results/qnx-gate/<ts>_trace_introspection/ci1_readonly.txt 2>&1
```
For comparison, the SDK copies have: `tracelogger` cksum `3620529654 24760`, `libtracelog.so.1` cksum `519158771 37208` (a different guest copy is not an error, only a fact to record).

**How to read the answer (nothing is concluded automatically):**

| Result | What it means | What it does not mean |
|---|---|---|
| exit 0 `INSTRUMENTED` | the running kernel reports tracing support | that a trace will be useful or cheap |
| exit 10 `NOT_INSTRUMENTED` | the kernel answered "no instrumentation"; CI-2 cannot work on this guest without a different kernel in the image, which is a separate decision and **not** part of any packet here | |
| exit 11 `QUERY_FAILED` | the call failed (`IQ_ERRNO` shows why) | anything about instrumentation either way |
| exit 12 `UNEXPECTED_RETURN` | the raw value is printed; stop and ask | |
| `ci1_readonly.txt` shows a missing tool, the wrong `pidin ar` layout, or `id` not root | CI-2 as designed cannot run; the wrapper's checks would refuse. Report, decide together | |

---

## Packet 2: CI-2: kernel-traced timer probe (1 vCPU)

**Prerequisites (all must hold, otherwise do not run):** CI-1 was run and returned exit 0 `INSTRUMENTED`; its read-only output shows `tracelogger` and `libtracelog.so.1` present, root as the ssh user, no missing utility, and a `pidin ar` layout compatible with the wrapper; AR-1 has deployed `timer_probe2` and `probe_remote.sh` to `/tmp/tf-blocker` (Packet 3). The `tracelogger` path below (`/system/bin/tracelogger`) is the one the image recipe suggests; CI-1 will show the real one, and the commands will be adjusted to it **before** you approve.

| # | Item | |
|---|---|---|
| 1 | Purpose / hypothesis | Does the late timer fire arise *before the guest kernel takes the timer interrupt* or *in guest dispatch*? The traced run records interrupt, thread, communication and system events of the existing TimeFence-free probe `timer_probe2 --probe cpu-xproc` idle and under a spinner, next to untraced controls in the same session. It supports or weakens the guest-side hypotheses (H2/H4) against the host-side one (H1). **It cannot prove a root cause**: a guest trace cannot see the hypervisor. Tracing perturbs timing, so the untraced controls are part of the packet, not optional. |
| 2 | Exact commands | Below: 1 deploy, 2 untraced controls, 2 traced runs, then offline analysis (not part of this approval, see note). |
| 3 | Expected side effects | **On the guest:** `trace_wrapper.sh` copied into `/tmp/tf-blocker/ci0/`; per traced run a new directory `/tmp/tf-blocker/ci0/out/<label>/` (about ten small text files plus the `.kev` copy, at most the `-S` cap of 8 MB), and a temporary RAM file `/dev/shmem/ci0_<label>.kev` (removed after a verified copy). One `tracelogger` process for 30 s per traced run; one extra kernel-buffer set (`-k 16`, about 16 kB each, per CPU = 1) and tracelogger's dynamic buffers (up to 64 of about 11 kB). The spin runs keep the **single vCPU busy at SCHED_RR 5** for the probe's 10-20 s (the same condition as AR-3; whether `sshd` runs above that priority was **not checked**, so an ssh session may feel slow during the run). **On the host:** new directories under `results/qnx-gate/<ts>_kernel_trace_probe/` (never overwritten) with `SHA256SUMS`. |
| 4 | Required permissions | The ssh login must be **root** (tracelogger is documented root-only; the wrapper refuses to start otherwise, exit 21). Capturing events needs `PROCMGR_AID_TRACE`, which root has (documented). No new ability, user, file mode or system setting is requested or changed. |
| 5 | Runtime / resources | Per traced run about 35-45 s of wall time (1 s start-up observation, up to 30 s of trace, the probe's 10-20 s inside it); each control about 15-25 s. The whole sequence is about 3 minutes plus ssh overhead. |
| 6 | Watchdog / recovery | In depth: the probe's own `alarm()`/deadline (`--limit 120`); the wrapper's priority-55, PID-only watchdogs (the probe is killed after 130 s; tracelogger is sent SIGINT then SIGKILL after 40 s); `pidin ar` leftover check; host `timeout` (probe-limit + duration + 90 = 240 s). If the guest freezes it cannot run its own watchdog; the host timeout then ends the ssh session, and **recovery is your decision** (the assistant does not reset or reboot the VM). |
| 7 | Snapshot / backup | None persistent. The baseline snapshot is untouched. |
| 8 | Evidence output | `results/qnx-gate/<ts>_kernel_trace_probe/<label>/` for `u_idle`, `u_spin` (run_one.sh layout) and `tr_idle`, `tr_spin` (wrapper layout: `<label>.meta.txt`, `.procs_before.txt`, `.procs_after.txt`, `.pids.txt`, `.tracelogger.out`, `.probe.stdout.txt`, `.probe.stderr.txt`, `.kev`, `.status`, `host_driver.txt`, `SHA256SUMS`). |
| 9 | Stop conditions | Any non-zero wrapper/host status; a watchdog fired; cleanup failure (exit 26); a TimeFence process seen; tracelogger exited early; a missing `.kev` or status file; trace data loss reported by tracelogger; ssh/scp failure. **The first anomaly stops the whole sequence; nothing is retried.** An anomaly is an honest result, not a reason to run again. |
| 10 | Cleanup | Wrapper's own steps (verified copy-out, RAM file removed, leftover check). If anything fails: `ssh … 'sh /tmp/tf-blocker/ci0/trace_wrapper.sh --execute --cleanup --label <label> --outdir /tmp/tf-blocker/ci0/out/<label>'` (kills only the recorded PIDs whose names still match, removes the RAM file, leaves the evidence). Optional full removal afterwards: `ssh … 'rm -r /tmp/tf-blocker/ci0'`. |
| 11 | Risks | **Moderate for perturbation** (a trace changes timing; its overhead is not quantified in the documentation); **low for safety**: one extra process, bounded memory, no persistent change, no timer or kernel setting changed. Unverified on this guest: that tracelogger's `-s` ends the run without `-n` (the watchdog then ends it after 40 s and the run is reported as exit 25), how it handles `/dev/shmem` pressure, and how the guest's `ksh` runs the wrapper (host-tested under dash and bash only). A busy single vCPU can delay ssh; that is the same exposure as AR-3. |

**Step 1: deploy the wrapper (host):**
```
CI0_APPROVED=CI-2 bash $CI0/ci0_host.sh --execute deploy --set trace --build-dir $CI0/build
```
**Step 2: untraced controls, same session (existing driver, existing tool, AR-1's files):**
```
TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 u_idle 120 results/qnx-gate/<ts>_kernel_trace_probe --probe cpu-xproc --load idle
TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 u_spin 120 results/qnx-gate/<ts>_kernel_trace_probe --probe cpu-xproc --load spin
```
**Step 3: traced runs:**
```
CI0_APPROVED=CI-2 bash $CI0/ci0_host.sh --execute trace --label tr_idle --dest results/qnx-gate/<ts>_kernel_trace_probe --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=idle -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_idle --limit 120 --load idle
CI0_APPROVED=CI-2 bash $CI0/ci0_host.sh --execute trace --label tr_spin --dest results/qnx-gate/<ts>_kernel_trace_probe --duration 30 --probe-limit 120 --tracelogger /system/bin/tracelogger --filter 1 --buffers 16 --max-size 8M --attr scenario=spin -- /tmp/tf-blocker/timer_probe2 --probe cpu-xproc --label tr_spin --limit 120 --load spin
```
`--filter 1` **disables** only the kernel-calls class (installed usage text), keeping interrupt, thread, communication and system events. The class choice, `-k`, `-S` and the 30 s window are proposals; say if you want different values. The remote command the driver runs is `sh /tmp/tf-blocker/ci0/trace_wrapper.sh --execute …`, printed exactly by its dry run (`CI0_DRY_RUN_OUTPUT.md`, section D).

**Analysis (offline, after the files are copied; not run by CI-0, and not part of this approval's commands):** `traceprinter.exe` on the host will be used to look at the copied `.kev` files. Its option set was not discoverable (`-h` printed only `unknown option -- h`) so **no command line is proposed here and no parser will be written before a genuine trace has been looked at.** A separate short note with the exact `traceprinter.exe` invocation will accompany the first genuine file.

---

## Packet 3: AR-1 + AR-3: the original 1-vCPU plain-timer experiment

These are the packets from `$BR/APPROVAL_REQUESTS.md` (unchanged, restated so that all three requests are in one place). CI-0 did not alter them, the files they deploy, or their hashes (`c4_matrix` d6df6242…, `timer_probe2` 64c8eec2…, `s11_apply` 0db7d89d… from the earlier build; AR-1 itself copies `c4_matrix`, `timer_probe2` and `probe_remote.sh`).

| # | Item | AR-1 (deploy) | AR-3 (four timer-probe runs) |
|---|---|---|---|
| 1 | Purpose / hypothesis | Make the prepared tools available on the guest. No hypothesis; prerequisite of AR-2…AR-5 and CI-2. | Test H1 (an exit-free busy vCPU delays the timer interrupt) against H2/H4 (guest-side cause) by checking whether a **plain** monotonic timer shows the same 0-10 ms lateness as the CPU-time timer, and whether adding kernel entries changes it. The outcome is not an acceptance criterion and cannot by itself prove a root cause. |
| 2 | Exact commands | `bash $BR/prepared/target_scripts/deploy_to_guest.sh --dry-run C:/tf-qnx/build/blocker_prepared` first, then `bash $BR/prepared/target_scripts/deploy_to_guest.sh C:/tf-qnx/build/blocker_prepared` | For each row, one invocation, in this order: `TF_GUEST=tf-qnx bash $BR/prepared/target_scripts/run_one.sh timer_probe2 <label> 120 results/qnx-gate/<ts>_timer_probe2 <arguments>` with rows `p2a_mono_idle` (`--probe mono --load idle`), `p2a_mono_spin` (`--probe mono --load spin`), `p1_cpu_xproc_spin` (`--probe cpu-xproc --load spin`), `p2a_mono_spin_exits` (`--probe mono --load spin --exits`). Remote command, e.g.: `sh /tmp/tf-blocker/probe_remote.sh timer_probe2 p1_cpu_xproc_spin 120 /tmp/tf-blocker/out/p1_cpu_xproc_spin --probe cpu-xproc --load spin` |
| 3 | Expected side effects | `/tmp/tf-blocker/` and `/tmp/tf-blocker/out` created on the guest; three files copied (about 100 kB), `chmod 755`; nothing is run. Evidence `results/qnx-gate/<ts>_deploy/deploy.txt`. | Per row: `/tmp/tf-blocker/out/<label>/` on the guest; one `timer_probe2` process, one spinner child (SCHED_RR 5) and up to two helper threads; the single vCPU is busy at a low priority during the `spin` rows, so interactive latency of that guest may rise; each row needs about 10-20 s of its 120 s limit. Host evidence `results/qnx-gate/<ts>_timer_probe2/<label>/`. |
| 4 | Required permissions | Existing ssh access. | Existing ssh access, as **root** (the programs set scheduling policy of their own children; they create no user and change no account). |
| 5 | Cleanup | `ssh … 'rm -r /tmp/tf-blocker'` if wanted. | Built in: tool `alarm`, priority-55 PID-only watchdog (limit + 10 s), host timeout (limit + 60 s), `pidin` leftover check; the guest is not rebooted or reset. |
| 6 | Risks | **Low.** `/tmp` use of about 100 kB. The guest is not rebooted or reset in any case. | **Low to moderate** for responsiveness of the 1-vCPU guest during the `spin` rows (whether `sshd` runs above SCHED_RR 5 was **not checked**); no persistent change. An anomaly (watchdog, cleanup failure, missing end marker, ssh/scp error) stops the sequence and is reported, not repeated. |

Stop conditions (both): any non-zero exit, `WATCHDOG_FIRED`, `CLEANUP_FAIL`, a TimeFence process seen, a missing end marker, an ssh/scp error or cksum mismatch. Not retried.

---

## What the assistant is waiting for
Reply per packet, e.g. "approve CI-1", "approve AR-1", "approve CI-2 with `--filter 1 --filter 6`", or "change X first". Until then nothing in these packets is executed, the guest is not contacted, and the project status stays as stated at the top. Open decisions that are yours: the trace class filter and window for CI-2; whether CI-2 should wait for AR-3's untraced data; and, if CI-1 returns `NOT_INSTRUMENTED`, whether an instrumented kernel in the image is something you want to pursue at all (it would be a separate, larger packet and is not proposed here).
