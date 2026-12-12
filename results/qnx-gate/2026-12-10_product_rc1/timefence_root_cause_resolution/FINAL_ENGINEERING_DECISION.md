# FINAL_ENGINEERING_DECISION

Written for: the TimeFence owner / engineering lead.

## Status line

**NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.**

S1 and S2 failed three times on the current guest (S1 881-904 permille against a limit of 10; S2 p99 9.56-10.26 ms against 2 ms). Nothing in this work changed that. Nothing was run on the target, nothing was deployed, `timefenced` was not started, thresholds were not changed, evidence was not changed, nothing was committed.

## 1. What was concluded

1. **No governor defect is proven.** The real governor core passes 58.9 M host checks and 44 mutants (42 killed, 2 equivalent, 0 surviving). With ideal timers the model of S1 and S2 passes both criteria; with an injected delivery delay it fails like the target.
2. **The criteria demand a small delivery delay.** S2 requires q99(D) + L <= 2 ms. S1 hard mode requires D <= 5.5 ms in every window. The target shows about 5 ms median and 10 ms tail for the S2 case. Delay D is therefore the quantity that matters, and *no reactive design that waits for a delayed event* can pass S2.
3. **The cause of D is unproven.** The candidate is the hypervisor (a busy exit-free vCPU is not interrupted for about 10 ms: VirtualBox issue 1003), the guest kernel's timer handling is the alternative. The packets that separate them are cheap and TimeFence-free (XP-3).
4. **A new fact about S1.** In the frozen S1 logs, 66-70 % of windows have no pulse and no enforcement: S1 fails mostly because enforcement is *absent*, not because it is late. This is consistent with the delay exceeding the window plus a re-arm that cancels the pending pulse. **The kernel semantics of re-arming an expired but undelivered CPU timer are unverified** and decide the S1 regime (XP-2). Only one family of delay models reproduces S1 at about 900 permille, and it was chosen after seeing the data; it does not reproduce every statistic.
5. **Adaptive-mode S1 has its own floor** (the victim must wake while the hog stays runnable at low priority): 107 permille in the real core simulation, 0 in hard mode. Under the delay models, adaptive S1 <= 10 permille looks unreachable on this platform.
6. **Window drift (`acct.c:374`) is not a cause** and the E3 change is rejected.

## 2. Classification of every candidate

| Candidate | Classification |
|---|---|
| A existing pulse design | baseline: **proven failing on the current guest**; elsewhere **REQUIRES NATIVE HARDWARE** |
| A' nominal windows (E3) | **REJECTED** |
| B high-resolution timers | **REQUIRES QNX TARGET VALIDATION** |
| C-poll | **REJECTED** |
| C-spin | **UNSUPPORTED** on 1 vCPU; **REQUIRES QNX TARGET VALIDATION** on 2 vCPUs; not a general product design |
| D1 guard band | **REJECTED** as a way to pass |
| D2 phase-locked arming | **PROMISING BUT UNVALIDATED** |
| D3 monotonic-HRT-armed detection | **REQUIRES QNX TARGET VALIDATION** |
| E scheduling-aware (`SCHED_SPORADIC`) | **REQUIRES QNX TARGET VALIDATION** (owner must set the criteria) |
| F kernel-assisted | **UNSUPPORTED** |
| G native hardware | **REQUIRES NATIVE HARDWARE** |
| H other hypervisor | **REQUIRES QNX TARGET VALIDATION** (a control, not a product fix) |

**No candidate is PROVEN VIABLE.** That label requires a passing target run; none exists.

## 3. One primary and one fallback

**Primary: candidate G with design A unchanged (native hardware, or any platform proven to deliver timers within about 1-2 ms).** It needs no code change, and is the one outcome the model says passes S2 and S1-hard with the code that already has the strongest host evidence. It is blocked: no native hardware is available, and no install is approved. Before it, the cheap controls XP-3 and (if approved) XP-6 tell whether the *current* guest or a different hypervisor could be that platform.

**Fallback: D2 phase-locked hard-mode arming, on the current platform**, built only if XP-4 shows a stable delivery phase (sigma about 500 us or better) and XP-2 clarifies the re-arm semantics. It would pass S1-hard and S2 in the model, with disclosed limitations (first-window outlier; adaptive S1 not fixable; early enforcement counter). It is experimental and unvalidated.

**Not recommended, with reasons:** C-poll (worse than a pulse); C-spin (needs a whole core); D1 as a pass (gives away 3-5 ms of the 25 ms budget, enforces early in 67-90 % of windows); E3 (no effect, weakens the cap); F (unsupported).

**If the requirement is a pass on the current 1-vCPU VirtualBox guest including adaptive-mode S1:** the model says that is likely unattainable. The right engineering outcome would then be to say so, record the measured platform limit, and either change the platform or the acceptance basis by an explicit owner decision. I have not changed or proposed changing any threshold.

## 4. What is established, by evidence class

| Statement | Mathematically feasible | Supported by QNX | Proven by host simulation | Proven on the current guest | Proven on native hardware |
|---|---|---|---|---|---|
| S2 can pass only if q99(D) + L <= 2 ms | yes (derived) | n/a | yes | n/a | n/a |
| S1 hard can pass only if D <= 5.5 ms | yes (derived) | n/a | yes (cliff 5 to 6 ms) | n/a | n/a |
| Existing governor logic is correct | n/a | n/a | **yes** (58.9 M checks, 44 mutants) | not an issue the logs show | n/a |
| Existing design passes S1 and S2 | if D is small | yes | with D <= bounds | **no, failed x3** | **not tested** |
| Delay is a hypervisor effect | possible | n/a | consistent, not proven | **unproven** | n/a |
| High-resolution timers reduce D | only if guest-kernel tolerance | monotonic only | no under G1 | **not tested** | not tested |
| Guard band passes S2 | yes, with loss | yes | yes, G >= 8-10 ms, 3-5 ms mean under-use | not tested | not tested |
| Phase-locked arming passes S1-hard and S2 | yes if the phase is stable | yes | yes, sigma <= about 500 us | **not tested** | not tested |
| Re-arm cancels a pending CPU-timer pulse | possible | **unverified** | the switch is live in the model | **not tested** | not tested |
| Adaptive S1 <= 10 permille | doubtful | n/a | not reachable under any delay model tried | failed | not tested |

## 5. Next decisions (yours)

1. Approve or decline the first packets in `APPROVAL_REQUESTS.md` (AR-1-min actual deployment, XP-1, then the timer probe rows). They are TimeFence-free and cheap.
2. Decide whether the acceptance platform is the VirtualBox guest or must be native / another hypervisor. This decides whether the primary or the fallback is the working line.
3. Decide whether the observability patch F1 may be implemented in a working copy (governor change, `deep` under AQG; not applied).
4. Decide whether adaptive-mode S1 stays in the acceptance set for a delayed platform.

## 6. Limits of this work, stated plainly

The model embodies assumptions about delay and kernel semantics. It reproduces the S2 numbers and the S1 level in one family of assumptions, not all S1 statistics; the family was selected after seeing the data. It proves arithmetic and logic under those assumptions, and nothing about QNX or VirtualBox. Every target-side statement above is either from earlier frozen evidence or marked unproven.
