# TimeFence feasibility gate - run 2026-12-09_win_vbox_run1

First real QNX target execution of spikes A-D. Criteria and thresholds are those frozen in `docs/GATE.md` (A2 freeze 2026-12-09); nothing was changed.
Raw logs are in this directory; `results.json` is generated from the `spike-results-*.tsv` files, which are parsed from the logs.

## Environment (what these results are valid for)

| Item | Value |
|---|---|
| Host | Windows 11 Home build 26300, i5-1135G7, 20 GB RAM |
| Hypervisor | VirtualBox 7.2.22, **NEM / Windows Hypervisor Platform** (`VBox.log`: "Attempting fall back to NEM: VT-x is not available"). Native VT-x was not used and was not forced. |
| Guest | `QNX timefence-qnx 8.0.0 2026/10/30-09:10:05EDT x86pc x86_64`, mkqnximage image, 1 GB RAM, **1 vCPU** for all formal runs, paravirt `kvm`, NAT with SSH forward 127.0.0.1:2222 |
| Kernel package | `procnto-smp-instr` from `com.qnx.qnx800.target.microkernel.core 2.8.0.00047T202610300907L` (a pinned 8.0.6 package; `package-verification/package-table.md`) |
| SDP | QSC 2.0.4, baseline `com.qnx.qnx800 8.0.0.00141T202311271501L`. **233/233 applicable `patchset806` pins installed at the exact version, every asset SHA-512 verified.** The `patchset806` aggregate is NOT registered in the QSC profile (see `docs/QNX_SDP_SETUP_CHECKLIST.md`). So: 8.0.6 package content verified; "patchset registered" is not claimed. |
| Binaries | built on Windows with `scripts/windows/build_qnx.ps1`, deployed with `deploy_qnx.ps1` (guest-side SHA-256 match), re-checked by `verify_qnx.ps1` |

## Result per criterion (3 complete runs: `1vcpu-run1..3`, all kept)

| Criterion | run1 | run2 | run3 | Evidence |
|---|---|---|---|---|
| A1 | PASS | PASS | PASS | `spike-a-1vcpu-run*.log` |
| A2 | PASS (959 permille, span 1.151 s) | PASS (968, 1.163 s) | PASS (964, 1.168 s) | CPU clock tick = 1,000,000 ns, `clock_getres` rc=0 |
| A3 | PASS (rc=3, ESRCH) | PASS | PASS | |
| A4 | PASS (errno 22 EINVAL after exit) | PASS | PASS | |
| B1 | PASS | PASS | PASS | `spike-b-1vcpu-run*.log` |
| B2 | PASS 20/20 | PASS 20/20 | PASS 20/20 | TIMER_ABSTIME also 20/20 (INFO) |
| B3 | PASS (EAGAIN) | PASS | PASS | |
| B4 | PASS | PASS | PASS | |
| B5 | PASS | PASS | PASS | |
| B6 (recorded) | rel p50 9.36 ms, max 18.7 ms | p50 9.53, max 10.1 | p50 9.47, max 10.4 | 20 ms budget; 1 vCPU, NEM |
| C1 | PASS (3/3 tids) | PASS | PASS | `spike-c-1vcpu-run*.log` (root) |
| C2 | PASS (3/3, both verifications) | PASS | PASS | |
| C3 | PASS | PASS | PASS | |
| C4 (recorded) | EPERM (errno 1) at `open(/proc/<pid>/ctl|as)` | same | same | `spike-c-nonroot-*.log`; the spike prints C1 FAIL in that run and never reaches `SchedSet`, so the `SchedSet` error code itself was NOT observed |
| D1 | PASS | PASS | PASS | `spike-d-1vcpu-run*.log` |
| D2 | PASS | PASS | PASS | |
| D3 | PASS | PASS | PASS | |

By the GATE.md decision rules: A, B and C pass and D passes, so the "planned architecture" row applies **for the evaluated environment**.

## Caveats that limit how far this result reaches

1. **2 vCPU did not work.** With the image's default 2 vCPUs, a thread blocked in `nanosleep`/`sleep` is not woken while another CPU runs a CPU-bound thread (`spike-a_2vcpu_attempt1_timeout.log`: Spike A timed out with no output; `diag_2vcpu_timer_wakeup_stall.txt`: a 100 ms sleep took 3.0 s; two spinning threads do run in parallel, so SMP itself works). With 1 vCPU timers behave normally. The cause is not identified (suspected: wake-up of a halted vCPU under NEM). This run therefore says nothing about multi-CPU behaviour, and the governor's own timers on SMP are untested.
2. **Environment, not hardware.** NEM adds latency. B6 overshoot (p50 about 9 ms, max up to 18.7 ms for a 20 ms budget) is for this VM only; do not quote it as QNX performance.
3. **C4 not fully observed** (see table).
4. **Single guest image / single host**, three runs on one boot of the VM (the VM was rebooted once, for the 1 vCPU change, before the formal runs).
5. The `patchset806` aggregate is not registered in QSC (content verified instead).
6. Other attempts kept as evidence: `paravirt none` fails to boot (`experiment_paravirt-none_boot-failure.png`); host-only NIC failed with `VERR_INTNET_FLT_IF_NOT_FOUND` (`vbox_attempt1_hostonly_error.txt`) so NAT was used; the first build used the default VM name `noname` and was wiped with `mkqnximage --wipe` (`wipe_noname.log`).

## Files

`environment.txt`, `environment_sdp_shell.txt`, `qsc-package-inventory.txt`, `package-verification/` (+ two earlier verifier passes kept), `build.log` (+ attempt 1), `vm-configuration*.txt`, `VBox.log` (+ failed host-only attempt), `vm-start.log`, `qnx-boot.log`, `qnx-version.txt` (2 vCPU boot), console screenshots, `deployment.log`, `verify_qnx.log`, `spike-*.log`, `spike-results-*.tsv`, `results.json`, image hashes.

## Addendum 2026-12-09 — C4 isolation (supplemental)
`SchedGet`/`SchedSet` called directly as uid 1000 against a controlled hog: **ESRCH (errno 3)** for both a root-owned and a same-uid hog
(root control succeeds). Expected value in docs/GATE.md (EPERM) is unchanged; this is recorded as an observed deviation, not a PASS of a
changed criterion. Evidence: `../2026-12-10_c4_isolation/` (NOTES.txt, spike-c4-isolation-run{1,2}.log).
