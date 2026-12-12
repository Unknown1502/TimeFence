/* Pure pass/fail decisions for gate criteria that count or compare numbers (docs/GATE.md).
 *
 * No QNX headers on purpose: tests/host/test_spike_criteria.c compiles this on the host so the decision logic
 * is tested even though the spikes themselves can only run on QNX. The numbers below are copied from
 * docs/GATE.md and must not be tuned to fit measurements.
 */
#ifndef TF_SPIKE_CRITERIA_H
#define TF_SPIKE_CRITERIA_H

#include <stddef.h>
#include <stdint.h>

/* Inputs above this (about 36 years of nanoseconds) are not measurements; rejecting them keeps every
 * multiplication below overflow-free. */
#define SP_NS_SANE_MAX (INT64_MAX / 8)

/* A2 (frozen 2026-12-09, before any QNX execution; see docs/GATE.md). With a 1-thread hog on an otherwise idle
 * target, let T = measured CLOCK_MONOTONIC span first-to-last sample (ns), C = CPU-clock delta over the same two
 * samples, tick = resolution of the target's CPU-time clock. PASS needs ALL of:
 *   T > 1,000,000,000   (strict: exactly 1,000,000,000 fails; nothing is scaled or tolerated)
 *   5 * C >= 4 * T      (C >= 0.8 T, integer arithmetic, no floating point)
 *   C <= T + tick
 * i.e. 80-100 % utilisation of the measured span with one CPU-clock tick of upper tolerance. The default run takes
 * 12 samples 100 ms apart (11 intervals, about 1.1 s) so it clears the floor with margin. Monotonicity alone is NOT
 * enough (a stuck clock is monotonic). Invalid input returns 0. Inputs above SP_NS_SANE_MAX are refused, which
 * keeps every product and sum below INT64_MAX. */
#define SP_A2_WALL_FLOOR_NS 1000000000LL
#define SP_A2_MAX_SAMPLES 1000

static inline int sp_a2_window_ok(int64_t dcpu_ns, int64_t dwall_ns, int64_t tick_ns)
{
    if (dcpu_ns < 0 || dwall_ns <= SP_A2_WALL_FLOOR_NS || tick_ns <= 0) {
        return 0;
    }
    if (dcpu_ns > SP_NS_SANE_MAX || dwall_ns > SP_NS_SANE_MAX || tick_ns > SP_NS_SANE_MAX) {
        return 0;
    }
    return dcpu_ns * 5 >= dwall_ns * 4 && dcpu_ns <= dwall_ns + tick_ns;
}

/* The "tick" of the A2 upper bound is the resolution of the TARGET'S CPU-TIME CLOCK, i.e. clock_getres(cid, ...)
 * with the clock id from clock_getcpuclockid, not that of CLOCK_MONOTONIC. Pass clock_getres's return code and the
 * resolution in nanoseconds; a failed call, a zero or negative resolution, or an absurd one is not a tick and
 * yields -1, which makes every A2 verdict fail. */
static inline int64_t sp_a2_tick_ns(int getres_rc, int64_t res_ns)
{
    if (getres_rc != 0 || res_ns <= 0 || res_ns > SP_NS_SANE_MAX) {
        return -1;
    }
    return res_ns;
}

/* A2 verdict for a whole sampling run: n paired readings of CLOCK_MONOTONIC and of the target's CPU clock, from a
 * run that was configured for expected_n samples. T = last wall - first wall, C = last cpu - first cpu.
 * Returns 1 only if the run is complete (n == expected_n, at least 2 samples), every read succeeded (a failed read
 * is -1), both series are non-decreasing, and sp_a2_window_ok(C, T, tick) holds (T > 1e9 ns, 5C >= 4T,
 * C <= T + tick). So a short run, an interrupted run (sleeps cut short, truncated sampling, a failed read), an
 * unknown tick or a stuck clock cannot report PASS. */
static inline int sp_a2_run_ok(const int64_t *wall_ns, const int64_t *cpu_ns, int n, int expected_n, int64_t tick_ns)
{
    if (wall_ns == NULL || cpu_ns == NULL || n < 2 || n > SP_A2_MAX_SAMPLES || n != expected_n) {
        return 0;
    }
    for (int i = 0; i < n; i++) {
        if (wall_ns[i] < 0 || cpu_ns[i] < 0) {
            return 0;
        }
        if (i > 0 && (wall_ns[i] < wall_ns[i - 1] || cpu_ns[i] < cpu_ns[i - 1])) {
            return 0;
        }
    }
    return sp_a2_window_ok(cpu_ns[n - 1] - cpu_ns[0], wall_ns[n - 1] - wall_ns[0], tick_ns);
}

/* C1: enumerating the threads of `spike_hog --threads N` must find exactly N + 1 tids (the main thread plus
 * N workers), and the walk must have ended with ESRCH (no more threads), not for some other reason. */
static inline int sp_c1_count_ok(int found, int expected_workers, int ended_with_esrch)
{
    return found >= 1 && expected_workers >= 1 && ended_with_esrch != 0 && found - 1 == expected_workers;
}

/* B2: the budget pulse must arrive in ALL of at least 20 trials ("20/20"). `--trials 3` with 3/3 must not
 * print PASS, and more arrivals than trials is a harness error, not a pass. */
#define SP_B2_MIN_TRIALS 20

static inline int sp_b2_all_arrived(int arrived, int trials)
{
    return trials >= SP_B2_MIN_TRIALS && arrived == trials;
}

#endif /* TF_SPIKE_CRITERIA_H */
