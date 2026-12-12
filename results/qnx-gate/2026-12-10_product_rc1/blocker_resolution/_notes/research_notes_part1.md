# Research notes, part 1 (scratch, read 2026-12-10, QNX SDP 8.0 docs page-updated stamp "November 05, 2026")
Sources fetched read-only (public pages). Quotes are verbatim from the fetched pages.

## timer_create() https://www.qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/t/timer_create.html
- "CLOCK_PROCESS_CPUTIME_ID, which refers to the calling process, or a process CPU-time clock ID return by clock_getcpuclockid() or ClockId(). The timeout that you set for this type of timer represents the process's execution time."
- Note on CPU-time timers: "The accuracy of this timer depends on the clock period. The thread may exceed the requested execution time, and the actual amount of time it uses is at least the timeout you specified but less than the same amount plus the clock period."
- "At any moment, only one timer in the whole system can be using a specific thread's or process's CPU-time clock ID. If there's already a timer for the given CPU-time clock ID, timer_create() gives an error of EAGAIN."
- "At most 50 timer events are generated per clock tick (or system tick) ... the rest will be handled on the next clock tick".
- PROCMGR_AID_CONNECTION is needed to send a pulse to a process of a different user. EPERM: permission, see procmgr_ability.
- Recommended event types: SIGEV_SIGNAL, SIGEV_SIGNAL_CODE, SIGEV_SIGNAL_THREAD, SIGEV_PULSE.

## timer_settime() .../t/timer_settime.html
- TIMER_TOLERANCE: "If it_value is less than the current tick size, the kernel configures a high-resolution timer (HRT). If it_value is greater than or equal to the current tick size, the kernel sets a tolerance ... However, for this release, the tolerance for low-power situations feature is not supported."
- TIMER_PRECISE: "In this release, this flag has no effect because the kernel ignores the default tolerance."
- "To set the tolerance to a value between 0 and the clock period, you need to have the PROCMGR_AID_HIGH_RESOLUTION_TIMER ability enabled."
- "you can set the tolerance for only an inactive timer ... If you attempt to set the tolerance after such a call, this function fails with EBUSY."
- EINVAL: "The timer specified by id was for a CPU-time clock and TIMER_TOLERANCE was passed in flags."
- "the timer might actually expire after the specified time"; "rounds up time values ... to the larger multiple of the resolution".
- TIMER_TOLERANCE: TIMER_ABSTIME ignored if passed in same call.

## Programmer's Guide: Monitoring execution times .../com.qnx.doc.neutrino.prog/topic/timing_execution_times.html
- "A process has permission to get the CPU-time clock ID of any process." (clock_getcpuclockid, no ability needed)
- Accuracy note repeated: "at least the amount you specified but less than the same amount plus the clock period."
- "A thread updates its accumulated execution time when it stops running for any reason ... If you call clock_gettime() ... for any thread that is running, its runtime is computed by taking the accumulated time and adding the time elapsed since the OS last put that thread into execution."
- Process runtime = sum of past (terminated) and present threads.
- CPU time billing: "Interrupts are billed to the thread that gets interrupted. This includes normal hardware interrupts and system interrupts such as the system timer tick."

## Programmer's Guide: High-resolution timers .../timing_tolerance.html
- "In this release, the kernel ignores any tolerance setting for a timer that's not high-resolution ... TIMER_PRECISE ... has no effect."
- HRT = create timer, timer_settime(TIMER_TOLERANCE, value between zero and current tick size), THEN timer_settime again (without the flag) to arm. "the timer hardware gets programmed to generate an interrupt as close to the elapse of the specified delay time as the hardware and OS can support. As this may cause extra hardware interrupts, you need to have the PROCMGR_AID_HIGH_RESOLUTION_TIMER ability enabled."
- The documented example uses CLOCK_MONOTONIC.

## ClockPeriod() .../c/clockperiod.html
- "new: This argument is not used. Set to NULL." ENOTSUP if new != NULL. (8.0 does not let user code change the tick through this call.) Use clock_getres() to read the period. Valid clock ids listed: CLOCK_REALTIME, CLOCK_SOFTTIME, CLOCK_MONOTONIC.

## SchedSet() .../s/schedset.html
- "In order to set the scheduling policy and parameters for a process whose user ID is different from the calling process's real or effective user ID, your process must have the PROCMGR_AID_SCHEDULE ability enabled. In order to set the priority above the maximum allowed for unprivileged processes, your process must have the PROCMGR_AID_PRIORITY ability enabled."
- Errors: EINVAL invalid policy; EPERM "calling process doesn't have the required permission"; ESRCH "process indicated by pid or thread indicated by tid doesn't exist".
- SchedSet() sets errno and returns -1; SchedSet_r() returns the error and does NOT set errno.
- "If pid is zero, the current process is used to look up a nonzero tid. If tid is zero, then the calling thread is used and pid is ignored."  (NOTE: tid==0 means the CALLER's thread and pid is ignored. A test that passes tid=0 with a foreign pid does NOT test cross-process permission.)

## procmgr_ability() .../p/procmgr_ability.html
- Abilities have domains PROCMGR_ADN_ROOT / PROCMGR_ADN_NONROOT; ops ALLOW / DENY / SUBRANGE / LOCK; "A process that does not have PROCMGR_AID_ABLE_PRIV tried to give itself a privileged ability" => EPERM. Changing another process's abilities needs PROCMGR_AID_XPROCESS_ABLE.
- "Using a security policy is more secure and less error-prone than calling procmgr_ability()."
