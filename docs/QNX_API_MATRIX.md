# QNX API matrix

Status columns:
- **Docs**: the signature and semantics were read from the official QNX SDP 8.0 documentation, page updated 2026-11-05. The link is in the table.
- **Header**: checked against the installed SDP header. This is still **pending** because no SDP is installed (see [ENVIRONMENT.md](ENVIRONMENT.md)).
- **Target**: behaviour observed on a running QNX 8.0 system via the spikes. This is still **pending**.

No API below is used in the governor architecture until its Target column is PASS.

| API | Signature (from docs) | Used for | Docs | Header | Target |
|---|---|---|---|---|---|
| [`clock_getcpuclockid()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clock_getcpuclockid.html) | `int clock_getcpuclockid(pid_t pid, clockid_t *clock_id)` | process CPU-time clock id | ✔ | pending | pending (Spike A) |
| [`clock_gettime()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clock_gettime.html) | `int clock_gettime(clockid_t, struct timespec *)` | read cumulative CPU time | ✔ | pending | pending (Spike A) |
| [`timer_create()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_create.html) | `int timer_create(clockid_t, struct sigevent *, timer_t *)` | CPU-time budget timer | ✔ | pending | pending (Spike B) |
| `timer_settime()` / `timer_delete()` | POSIX | arm / disarm / clean up | ✔ | pending | pending (Spike B) |
| [`SIGEV_PULSE_INIT`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/p/procmgr_event_notify_add.html) | `SIGEV_PULSE_INIT(&ev, coid, prio, code, value)` | timer / notify event | ✔ (used in official examples) | pending | pending |
| `ChannelCreate()` / `ConnectAttach()` / `MsgReceivePulse()` | `ConnectAttach(0, 0, chid, _NTO_SIDE_CHANNEL, flags)` | event loop | ✔ (official examples) | pending | pending |
| [`MsgRegisterEvent()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/m/msgregisterevent.html) | `int MsgRegisterEvent(struct sigevent *, int coid)` | register the procmgr notify event with `SYSMGR_COID` | ✔ | pending | pending (Spike D) |
| [`procmgr_event_notify_add()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/p/procmgr_event_notify_add.html) | `int procmgr_event_notify_add(unsigned flags, const struct sigevent *)` returns a handle | process create/death | ✔ | pending | pending (Spike D) |
| `procmgr_event_notify_delete()` | `(int handle)` | deregistration | ✔ (named in docs) | pending | pending (Spike D) |
| [`SchedGet()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/s/schedget.html) | `int SchedGet(pid_t, int tid, struct sched_param *)` returns the policy | capture the original policy and priority | ✔ | pending | pending (Spike C) |
| [`SchedSet()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/s/schedset.html) | `int SchedSet(pid_t, int tid, int policy, const struct sched_param *)` | demote and restore a thread | ✔ | pending | pending (Spike C) |
| [`DCMD_PROC_TIDSTATUS`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.prog/topic/process_DCMD_PROC_TIDSTATUS.html) | `devctl(fd, DCMD_PROC_TIDSTATUS, &procfs_status, sizeof, NULL)` | thread enumeration | ✔ | pending | pending (Spike C) |
| `clock_getres()` | POSIX `int clock_getres(clockid_t, struct timespec *)` | record the tick (the timer accuracy bound) | partial: the [`ClockPeriod()`](https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/c/clockperiod.html) page recommends it. Its own page was not read. | pending | pending |
| `posix_spawn()` | POSIX | Spike D child | not read: POSIX signature assumed [A] | pending | pending (Spike D) |
| `devctl()` | `int devctl(int fd, int dcmd, void *data, size_t n, int *info)`, returns an error number | thread enumeration | ✔ (DCMD_PROC_TIDSTATUS page) | pending | pending (Spike C) |

## Documented constraints that shape the design

These quotes are taken from the pages linked above.

- **One timer per CPU-time clock, system-wide.** "At any moment, only one timer *in the whole system* can be using a specific thread's or process's CPU-time clock ID. If there's already a timer … timer_create() gives an error of EAGAIN."
  - Consequence: TimeFence cannot coexist with another tool that arms timers on the same process clock.
  - The second arm must fail loudly. It must not be retried silently.
- **Timer accuracy.** The process "may exceed the requested execution time … at least the timeout you specified but less than the same amount plus the clock period."
  - Overshoot therefore has a floor of 1 tick per timer **before** pulse delivery and reaction.
- **Timer events need no registration.** The `timer_create` doc says "The event doesn't need to be registered".
  - A pulse to another user's process needs `PROCMGR_AID_CONNECTION`.
- **Timer delivery cap.** At most 50 timer events fire per clock tick; the rest slip to the next tick.
- **procmgr notify needs registration.** "The application must register the event by calling MsgRegisterEvent() with SYSMGR_COID."
  - The pid arrives in `sigev_value` only if `SIGEV_FLAG_UPDATEABLE` is set (`SIGEV_MAKE_UPDATEABLE`).
- **Permissions for SchedSet and SchedGet.**
  - `PROCMGR_AID_SCHEDULE` is required for a process with a different uid.
  - `PROCMGR_AID_PRIORITY` is required to go above the unprivileged maximum.
  - Errors: `EPERM`, `ESRCH`, `EINVAL`.
- **Thread enumeration.** The `tid` field is the input.
  - If that thread is gone, the call returns the next higher tid.
  - `ESRCH` means there is no higher tid.
  - The docs do not name the `/proc` path to open, so Spike C tries `/proc/<pid>/ctl` and then `/proc/<pid>/as` and records which works.
- **CPU-time billing.**
  - Interrupts are billed to the interrupted thread.
  - Context-switch time is split between the two threads involved.
  - So CPU-time clocks are not pure "user work".
- **Process runtime.** It is the sum of the runtimes of terminated and live threads.
  - A thread's accumulated time is updated when it stops running.
  - For a running thread it is computed on demand.

## Open questions only the target can answer

1. Can a process arm `timer_create()` on **another** process's CPU-time clock? The docs allow obtaining the clock id of any process, but do not state cross-process timers explicitly. → Spike B
2. Is a relative `timer_settime()` on a process CPU clock relative to that process's current CPU time? → Spike B (relative vs `TIMER_ABSTIME` trials)
3. Measured pulse latency and CPU overshoot distribution on QEMU. → Spike B
4. Which abilities the governor needs when running as root vs. a dedicated uid. → Spike C
