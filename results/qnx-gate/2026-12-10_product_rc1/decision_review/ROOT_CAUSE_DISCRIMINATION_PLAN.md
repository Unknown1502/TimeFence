# ROOT_CAUSE_DISCRIMINATION_PLAN: six questions, minimum experiments, exact packets

Written for: the TimeFence owner / engineering lead.

Nothing in this plan has been executed. Every target-side step needs its own explicit approval. Predictions below are **hypotheses**, labelled as such; none is a finding.

## 0. Summary

| # | Question | Minimum discriminating experiment | Packet | Ready to request? |
|---|---|---|---|---|
| Q1 | Does re-arming an expired/pending CPU-time timer cancel or preserve a pending pulse? | Standalone re-arm semantics probe (new), with a control cell | XP-2 | **No: the program does not exist yet** |
| Q2 | Why do 66 to 70% of S1 windows have no pulse and no enforcement? | Host analysis (done) plus Q1 and Q3 results | host done; XP-2, AR-3 | host part done |
| Q3 | Is the ~10 ms delay from the guest kernel, the host scheduler, or the hypervisor? | Matched plain-timer probe, idle vs spin, then clock variants | AR-3 R1 to R4 | **Yes: R1 first** |
| Q4 | Does a plain monotonic timer show the same delay? | AR-3 R1 versus R2 (`mono` idle versus spin) | AR-3 R1, R2 | **Yes** |
| Q5 | Can kernel tracing establish interrupt/dispatch behaviour? | CI-1 query then CI-2 matched traced/untraced | CI-1, CI-2 | **No: prerequisites unverified** (`CI_APPROVAL_MATRIX.md` section 3) |
| Q6 | Can native hardware or an alternative hypervisor falsify the virtualisation hypothesis? | Same probe pair on native; on a second hypervisor as a weak control | platform decision | **Depends on owner decision P1** |

Minimum path to a first discrimination: **XP-1, then AR-1-min, then AR-3 R1 and R2.** That is four target-side steps, none of which starts `timefenced`.

## 1. New evidence from the frozen logs (host-only, this task)

Scripts and outputs are in `evidence/` (`seq_regime.awk`, `winlen.awk`, `pulse2roll.awk`, `s1_*_output.txt`). All numbers are from the six S1 logs.

- 30 to 34% of windows contain a PULSE; pulse windows are long (mean 17 to 18 ms, p50 about 19.2 to 19.3 ms); no-pulse windows are about 11.0 ms and the hog consumes about 9.9 ms in them.
- Arm to PULSE p50 about 9.2 to 9.3 ms (p10 to p90 about 8.5 to 10.1 ms).
- CPU lateness at pulse p50 about 6.3 ms.
- PULSE to window roll p50 about 10.0 to 10.2 ms.
- A window following a pulse window has a lower chance of a pulse (0.13 to 0.22) than one following a no-pulse window (0.36 to 0.41).

Interpretation (**unproven**): the delivery looks **arm-relative** with a floor near 9 to 10 ms, not clock-grid-aligned. Two candidate mechanisms fit:

- **H-A:** the governor's own re-arm of the absolute deadline timer after each governor entry postpones that timer's delivery by about one period.
- **H-B:** timers on a busy single vCPU have an arm-relative delivery floor of about 9 to 11 ms regardless of what the governor does.

H-A would be a governor-side effect; H-B a platform effect. Q1 and Q4 separate them.

## 2. Q1: re-arm semantics of a pending timer

**Question.** When `timer_settime` is called on a timer that is armed and pending, with the same or a later expiry, is delivery postponed, preserved or cancelled?

**Minimum experiment (XP-2, to be written).** A standalone probe, same style as `timer_probe2` (so its ssh/deploy wrappers apply), with these cells:

| Cell | Setup | Measures |
|---|---|---|
| X0 control | arm an absolute `CLOCK_MONOTONIC` timer at T; do nothing | delivery time minus T |
| X1 re-arm, same expiry | arm at T; re-arm with the same T at T minus 5 ms | delivery time minus T |
| X2 re-arm, later expiry | arm at T; re-arm at T plus 5 ms | delivery minus new T |
| X3 CPU-time timer | same as X0/X1 with a per-process CPU-time timer | lateness at pulse |
| X4 expired timer | re-arm after it has already fired and the pulse is queued | pulse preserved or lost |

Each cell run idle and with a spinning load, `N_PER_SERIES` repeats.

**Predictions (hypotheses).** H-A: X1 delivery is later than X0 by up to one period. H-B: X0 and X1 equal under load, both late by about 9 to 11 ms.

**Status.** The probe program does not exist. It must be written under AQG (production-path change rules apply to a new target-run binary), built, host-tested, hashed and presented as a packet. **No exact command can be given honestly until then.** Placeholder packet shape: deploy with the AR-1-min pattern (two files, hash-checked), run once with a 120 s limit, `probe_remote.sh` watchdog, cleanup of `/tmp/tf-blocker`.

**Extra check this adds:** if the F1b `ovalue` read-back is ever used, XP-2 must show reading the old value does not change X1 behaviour (F1 audit C7).

## 3. Q2: why 66 to 70% of windows have no pulse

**Host answer so far.** Those windows are short (about 11 ms), the hog consumes about 9.9 ms in them, and the roll happens on the deadline timer rather than the budget pulse. So the window ends before a CPU-time pulse is delivered. That is a description, not a cause.

**What decides the cause.** If Q1 says re-arming postpones delivery (H-A), the no-pulse windows are the deadline timer winning because the budget timer was postponed. If Q4 says a plain timer shows the floor (H-B), the budget pulse arrives at its natural late time regardless. No separate target experiment is needed beyond Q1 and Q4.

## 4. Q3 and Q4: guest kernel, host scheduler or hypervisor; does a plain timer show it?

**Minimum experiment: AR-3 R1 and R2** (`AR3_APPROVAL_PACKETS.md`).

| Row | Probe | Load | Tells us |
|---|---|---|---|
| R1 `p2a_mono_idle` | plain `CLOCK_MONOTONIC` timer | idle | baseline timer accuracy on this guest |
| R2 `p2a_mono_spin` | same | one busy vCPU | whether load alone produces the ~10 ms floor |
| R3 `p1_cpu_xproc_spin` | CPU-time timer across processes | spin | whether the CPU-time clock adds delay beyond the plain timer |
| R4 `p2a_mono_spin_exits` | plain timer, load with guest exits | spin | whether VM exits are involved (exit-free hypothesis) |

**Reading the matrix (hypotheses):**

| R1 | R2 | R3 | Reading |
|---|---|---|---|
| accurate | accurate | accurate | the floor is not in timers; look at the governor path (H-A) |
| accurate | ~10 ms late | any | load-induced timer floor; platform candidate (H-B) |
| late | late | any | timer path late even idle; guest/host timer source |
| accurate | accurate | late | CPU-time clock path specifically |

**Separating guest kernel, host scheduler and hypervisor** cannot be done from inside one guest: R1 to R4 can show *that* the floor exists and under which load, not *where*. Locating it needs a different platform (Q6) or tracing (Q5). This limitation is stated, not hidden.

## 5. Q5: can kernel tracing establish it?

**Possibly, not yet.** Prerequisites are unverified (`CI_APPROVAL_MATRIX.md` section 3): CI-1 never run, `tracelogger` presence unknown, no trace reader, perturbation unquantified. CI-2 stays blocked. Order: XP-1, then CI-1 (only if XP-1 shows an instrumented kernel), then reconsider. Corrected, matched CI-2 rows are prepared (`tr_mono_idle`, `tr_mono_spin`, `tr_cpu_spin`) and dry-run only.

## 6. Q6: native or alternative hypervisor

- **Native:** run the same R1/R2 pair and, later, the frozen acceptance build. A native plain timer without the floor, with the VirtualBox guest showing it, supports the virtualisation hypothesis; a native floor falsifies it. Confounds: OS version (8.0.6 BSP versus 8.0.0 guest), hardware.
- **Alternative hypervisor:** reachable options (QEMU/KVM in WSL2, VMware Workstation) sit on the Windows hypervisor, so a difference is informative but not independent. WSL2 KVM is nested; the earlier plan's XP-6 "independent control" description is corrected here.
- Depends on `PLATFORM_ACCEPTANCE_DECISION.md` P1.

## 7. Sequence and decision points

1. **XP-1** (read-only). Decision: guest facts, tooling present, whether an instrumented kernel is plausible.
2. **AR-1-min execute.** Decision: files in place and hash-verified.
3. **AR-3 R1, then R2.** Decision point: if R2 shows no floor, H-B is weakened and the governor path (H-A, Q1) moves to the front; if R2 shows the floor, continue with R3, R4 and consider native.
4. **Write XP-2** (host work, no approval needed to write; approval needed to run).
5. **Native run** if hardware exists.

## 8. What would count as root cause established

- **Platform:** a plain timer reproduces the floor under load in R2, **and** a native run of the same probe does not.
- **Governor re-arm:** XP-2 shows re-arm postpones delivery, **and** a plain-timer control without re-arm does not show the floor.
- Anything less is reported as "candidate, not established".
