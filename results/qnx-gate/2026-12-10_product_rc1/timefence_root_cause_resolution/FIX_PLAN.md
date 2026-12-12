# FIX_PLAN — what may be changed, what may not, and why

Written for: the TimeFence owner / engineering lead.

**No production source file was changed in this work.** No file under `src/`, `include/`, `tests/` or `scripts/` has a modification time after 2026-12-10 18:00 local (checked). No fix is applied because **no defect has been proven**: the failure is reproduced in the host model by an external delivery delay alone, with the governor logic unchanged, and the governor passes S1 and S2 in the model with ideal timers.

Rules followed: fix only a proven defect; smallest change; in working copies; regression and mutation tests with every change; anything that cannot be validated on the host is labelled UNVALIDATED.

## Summary

| ID | Change | Status | Blast radius | Why |
|---|---|---|---|---|
| F0 | No production change now | **adopted** | none | no proven defect |
| F1 | Observability: log pulse lateness, arm counts, stale/cancelled arms, window length | proposal, **not applied** | governor and daemon logging; AQG `deep` if it touches enforcement paths | turns the open S1 questions into measurements |
| F2 | Liveness hardening around re-arm of expired timers | conditional, **not applied** | governor timer logic; `deep` | only if XP-2 shows H-REARM; it removes a loss of enforcement pulses, it does not remove delay |
| F3 | Guard band | **rejected as a pass-maker**; allowed only as a disclosed mode | governor policy; `deep` | gives budget away to hit S2 |
| F4 | Phase-locked arming (D2) | experimental, **gated on XP-4** | governor timer logic; `deep` | only candidate in the model that meets S1-hard and S2 together |
| F5 | E3 window start on nominal boundary | **rejected** | accounting; `deep` | no effect on criteria, weakens the cap under delay |
| F6 | D3 monotonic-HRT-armed detection | conditional on XP-3 | timer layer; `deep` | needs probe results |

## F0: no change now

Evidence for no defect: (1) the real governor core passes 58.9 M host checks and 44 governor mutants (42 killed, 2 equivalent, 0 surviving); (2) with ideal timers the model of the S1 and S2 scenarios gives 0 permille and 0.01 ms; (3) every failing pattern in the model arises from the delivery delay alone and the target's S2 numbers (p50 5.2 / p99 10.3 ms) are reproduced by the delay model G1 without any governor change.

What this does **not** show: that the delay is outside the governor. A defect could still be present in how the governor interacts with kernel timer semantics (see F1/F2). That is why the observability proposal comes first.

## F1: observability patch (proposal; not applied)

Purpose: replace conjecture with counts, with no change in enforcement behaviour.

Proposed additions (all read-only with respect to enforcement decisions):

| Counter / field | Where | Answers |
|---|---|---|
| per window: pulses received, pulse lateness (`now - expected expiry` from the CPU clock), enforce latency | `on_budget`, `evaluate` | stage 2-6 sums on the target; fraction of windows without a pulse (confirms the 66-70 % regime from the governor's own view) |
| per arm: arm time, requested expiry, re-arm count, `timer_settime` return value, whether the previous arm had expired undelivered | `evaluate`, `rearm_deadline` | H-REARM from inside the real governor (XP-10) |
| per window: nominal start, handled start, window length | `roll_part` | drift in the real run |

How it would be done if approved: a small struct of counters appended to the existing event log line, off by default behind the existing logging path; new unit tests in `tests/host/test_governor.c` asserting the counters under injected expiry and re-arm sequences (the existing time-injection hooks); a mutation run on the new lines. It touches the governor and the daemon; under the AQG policy that is **`deep`** (blast radius outranks size). It must pass the host suite and the governor mutation check before any target use, and it needs a perturbation check (instrumented vs uninstrumented S1/S2) as part of XP-10.

Status: **not applied.** It needs the owner's decision, and applying it starts an AQG audit-gated change.

## F2: liveness hardening (conditional)

Only meaningful if XP-2 shows that re-arming an expired but undelivered CPU timer cancels its pulse. The mitigation would be: do not re-arm a CPU-time timer whose last expiry has not yet produced a pulse; instead re-evaluate on the next event. Model result for this switch (`rearm`, `stale`): changes S1 between about 200 and about 900 permille. Honest limits: (a) it restores a lost pulse, it does not reduce the delay D, so S1 stays above 10 permille if D > 5.5 ms; (b) the kernel semantics are unverified; (c) a regression test would model the kernel behaviour, so it proves the logic given an assumption, not the assumption. **UNVALIDATED on the target. Not applied.**

## F3: guard band (rejected as a pass-maker)

A guard G brings S2 p99 to 2.29 ms only at G=8 ms with 3.07 ms mean budget under-use and 67 % windows enforced early, and to a pass at G=10.4 ms by giving away 5.2 ms of 25 ms on average (90.5 % early). Using it to meet the criterion would change what the criterion measures. Allowed only as an explicitly named, disclosed, two-sided-reported mode (reports overshoot and under-use together) **if the owner decides so**; it is not proposed.

## F4: phase-locked arming (experimental)

What it would be: learn the delivery phase from observed firings of the governor's own timers (EWMA of `(delivery time - requested time) mod period`), arm so that the next delivery point falls shortly after predicted exhaustion, enforce by a monotonic timer at the predicted time, never earlier than the existing tick-level rule permits, and fall back to the current behaviour when the phase estimate is unstable (sigma above a threshold). Model: pass at sigma <= about 500 us; degrades to baseline with no grid; never worse than the baseline in the model.

Gate: do not start before XP-4 shows a stable phase on the target. Required safeguards if ever built: (1) first-window disclosure (no phase known; outlier up to the full delay); (2) early-enforcement counter with an upper bound; (3) auto fallback; (4) hard mode only; adaptive S1 cannot be fixed by it; (5) regression tests plus mutation tests on the phase estimator; (6) full AQG `deep` audit. **UNVALIDATED.** Not implemented.

## F5: E3 (nominal window start)

Rejected. See `WINDOW_DRIFT_ANALYSIS.md`. A host mutant of the model with E3 applied survives (no metric effect), as predicted.

## F6: D3 (monotonic timer armed for the wall-clock bound)

Conditional on XP-3 giving a monotonic-timer lateness comparable to the idle row. It would live in the timer layer. Not designed in detail until then. **REQUIRES QNX TARGET VALIDATION.**

## What a fix would need to demonstrate before it can be called done

1. The host suite and the governor mutation check pass (the baseline is recorded in `HOST_VALIDATION.md`).
2. A new regression test that fails on the old code and passes on the new.
3. A new mutation that the new test kills.
4. On the target: three runs of S1 and S2 with the **unchanged** thresholds, with early-enforcement and under-use reported next to overshoot and miss rate.
5. Every claim labelled by evidence class: host model, current guest, native hardware.
