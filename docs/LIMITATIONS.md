# Limitations

These are limitations of the design, known from the QNX 8.0 documentation before any target run.
Each will be confirmed, refined or corrected by measurement (see [TEST_PLAN.md](TEST_PLAN.md)).
Classification:
- **prevented**: the mechanism stops it.
- **detected**: it happens, and is noticed and corrected afterwards.
- **out of scope**: not handled.

| Limitation | Class | Why |
|---|---|---|
| **Not a reservation.** A configured percentage is a CPU-time *limit* for enrolled workloads. It never guarantees the partition can obtain that CPU. | out of scope | TimeFence only demotes or stops over-budget work. It never boosts anything. |
| **Adaptive mode is not a cap.** A demoted thread still runs whenever no higher-priority thread is ready, so an idle system lets it exceed its budget. | by design | This is "idle sharing". A hard cap needs hard mode (SIGSTOP), which is opt-in only (S3). |
| **Overshoot is never zero.** CPU-time timers fire between the budget and budget + 1 tick. Pulse delivery and enforcement add more, on every CPU the workload occupies. | detected | Bounded by measurement (S2, S10), not by a claim. |
| **Message-passing priority inheritance.** A demoted client's request runs in a server at the server's priority and is billed to the server. | out of scope | Unless the server itself is enrolled (S9). |
| **Self-escalation.** A workload can `SchedSet` itself or create threads with explicit scheduling attributes after demotion. | detected | Thread re-scan on each enforcement period (S5, S7). Not prevented. |
| **Fork/spawn race.** A child of a member runs before the creation notification is handled. Its CPU until it joins is unaccounted. | detected (best-effort) | `tf run` (SPAWN_HOLD) closes the race for the process it launches only (S6). |
| **CPU after the last observation of a dying process is lost.** | detected | The window is flagged `incomplete`, never reported as exact. |
| **One timer per CPU-time clock system-wide.** Another tool arming the same process clock blocks TimeFence for that process, and vice versa. | detected | `timer_create` fails with `EAGAIN`, which is reported. |
| **Governor crash (SIGKILL) leaves threads demoted.** | out of scope (for now) | Graceful shutdown restores. Crash recovery is not claimed until implemented and tested (S8). |
| **Accounting includes interrupt and part of context-switch time** billed to the running thread. | out of scope | QNX's CPU-time billing model. |
| **Not certified.** No ISO 26262 or other safety certification. Not a replacement for QNX Adaptive Partitioning (which QNX 8.0 does not include) and not an alternative to commercial products such as MotionWise Schedule. | n/a | Hackathon prototype. |
| **Budgets below one clock tick are accepted but always overshoot.** The arming share is floored at the tick (default 1 ms on QNX 8.0, set only at boot). | detected | Pinned by `characterise_sub_tick_budget_is_accepted`. A budget that rounds to 0 ns is rejected. |
| **Partition ids are reused immediately after `remove`.** | out of scope for the core | The governor must disarm timers before removal. Pinned by `characterise_partition_id_reuse` (finding I-1). |
| **A partition with members cannot be removed** (`TF_EBUSY`). | by design | Prevents stranding demoted threads (finding F5). Members must leave first. |
| **Control commands are ASCII only**, at most 255 bytes, one command per write; NUL, control and non-ASCII bytes are rejected. | by design | Findings F1/F2. Unicode names are not supported. |
| **The engine is single-threaded by contract.** No locking; the parser has no shared state. | out of scope | The governor serialises calls on one event thread. Not race-tested (no TSan on this host). |
| **(Superseded)** QNX results now exist for 1 vCPU on a VirtualBox NEM guest (VirtualBox 7.2.22, NEM/WHP, QNX 8.0.0). The product is **NOT RELEASE-READY: BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** | n/a | See [RESULTS.md](RESULTS.md), [LIMITS.md](LIMITS.md), [TRACEABILITY.md](TRACEABILITY.md). |
| **Children are not enrolled** (the product subscribes to process-death notifications only). The "detected (best-effort)" class given to the fork/spawn race above describes the design intent; as built, children are **out of scope** (measured: 0 members after 10 forks). | out of scope | S6, limit L3 in [LIMITS.md](LIMITS.md). |
