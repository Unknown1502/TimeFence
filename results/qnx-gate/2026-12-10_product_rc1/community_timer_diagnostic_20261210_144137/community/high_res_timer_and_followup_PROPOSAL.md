# Follow-up proposals (NOT EXECUTED; each needs separate explicit authorisation)

## 1. High-resolution timer comparison (documented mechanism)

From the QNX 8.0 docs (TimerSettime, read 2026-12-10) and the staff replies in the community thread on `ClockPeriod()`:
- Default timers are tick-aligned (tick 1 ms by default, set at boot with the `procnto -C` option; not changeable at run time in QNX 8).
- `TIMER_TOLERANCE` with a value below the tick makes the kernel set up a high-resolution timer. Setting a tolerance between 0 and the clock period needs the `PROCMGR_AID_HIGH_RESOLUTION_TIMER` ability (call form used in the community thread: `procmgr_ability(0, PROCMGR_AID_HIGH_RESOLUTION_TIMER | PROCMGR_AOP_ALLOW | PROCMGR_AID_EOL)`; the staff reply says the list must end with `PROCMGR_AID_EOL` and that this call cannot grant an ability the process does not already hold. Confirm against the `procmgr_ability()` page before use).
- `TIMER_TOLERANCE` on a **CPU-time clock timer fails with EINVAL**. So this comparison can only cover monotonic-clock timers and `nanosleep`-type waits, not the process CPU-clock timers TimeFence uses.
- The docs also say `TIMER_PRECISE` currently has no effect because the kernel ignores the default tolerance.
- Cost: extra interrupts.

Proposed comparison (monotonic timers only): the same idle/busy probe with a second timer variant using `TIMER_TOLERANCE` (nsec = 1) on an inactive timer before arming. Expected value: it measures the 1 ms tick-alignment contribution (A3), which the idle data already bound at about 1 ms; it cannot affect the ~10 ms busy delay if that delay is outside the guest. Not run.

## 2. Busy-with-exits condition (discriminates the exit-free hypothesis)

Same probe, spinner replaced by a priority-5 loop that executes an instruction that always exits to the hypervisor (for example `cpuid`) every few microseconds. Prediction if the exit-free-vCPU mechanism (issue #1003 candidate) is right: lateness falls toward the idle values. Prediction if the cause is inside the QNX guest under load: unchanged. Not run.

## 3. Host-side kick (the workaround described in issue #1003)

During the busy condition, issue `VBoxManage debugvm getregisters --cpu=0 rip` (or the COM debugger call) every 2 ms from the host. It does not change the VM configuration. Same prediction as 2. Not run. (This is a host-side action on a running VM and was not authorised.)

## 4. Native hardware

The same probe on a native x86_64 QNX 8.0 target would settle whether any busy-CPU delay exists without a hypervisor. Not available here.
