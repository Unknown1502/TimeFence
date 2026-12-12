/* Host test of the PURE decision logic that the QNX spikes use to print PASS for gate criteria A2, B2 and C1.
 * It proves nothing about QNX behaviour. It proves that the spikes cannot print PASS for a result the
 * pre-registered criteria in docs/GATE.md would reject (a stuck CPU clock, a short or interrupted sampling run,
 * a wrong thread count, too few timer trials).
 *
 * covers: A2 span and window, B2 trial count, C1 count (docs/GATE.md). Thresholds are copied from GATE.md, not tuned:
 *   A2: the measured monotonic wall span must be STRICTLY greater than 1,000,000,000 ns (no scaling, no tolerance);
 *       CPU delta >= 0.8 * wall and <= wall + 1 tick over that span.
 *   B2: the budget pulse arrives in all of at least 20 trials.
 *   C1: exactly (threads + 1) tids, enumeration ended with ESRCH.
 */
#include <stdint.h>

#include "../spike/spike_criteria.h"
#include "tf_test.h"

#define MS 1000000LL
#define W (1100 * MS) /* nominal span of the default run: 12 samples, 11 intervals of 100 ms */

/* Build a run of n samples: sample i is at wall = i * wall_step and cpu = i * cpu_step. */
static void mk_run(int64_t *wall, int64_t *cpu, int n, int64_t wall_step, int64_t cpu_step)
{
    for (int i = 0; i < n; i++) {
        wall[i] = 5000 * MS + i * wall_step; /* arbitrary non-zero start */
        cpu[i] = 7 * MS + i * cpu_step;
    }
}

/* ---- sp_a2_window_ok: the span floor and the CPU window ------------------------------------------------------ */

static void a2_span_must_be_strictly_greater_than_one_second(void)
{
    CHECK(sp_a2_window_ok(900 * MS, 900 * MS, 1 * MS) == 0);             /* 900 ms fails */
    CHECK(sp_a2_window_ok(999999999LL, 999999999LL, 1 * MS) == 0);       /* one ns short fails */
    CHECK(sp_a2_window_ok(1000 * MS, 1000 * MS, 1 * MS) == 0);           /* exactly 1,000,000,000 ns fails */
    CHECK(sp_a2_window_ok(1000000001LL, 1000000001LL, 1 * MS) == 1);     /* one ns more passes */
    CHECK(sp_a2_window_ok(W, W, 1 * MS) == 1);                           /* 1.1 s passes */
    CHECK(sp_a2_window_ok(100 * MS, 100 * MS, 1 * MS) == 0);
    CHECK(sp_a2_window_ok(0, 0, 1 * MS) == 0);
}

static void a2_accepts_the_documented_cpu_window(void)
{
    CHECK(sp_a2_window_ok(W, W, 1 * MS) == 1);               /* hog gets 100 % of one CPU */
    CHECK(sp_a2_window_ok(880 * MS, W, 1 * MS) == 1);        /* exactly 0.8 of the span */
    CHECK(sp_a2_window_ok(W + 1 * MS, W, 1 * MS) == 1);      /* wall + exactly 1 tick */
}

static void a2_rejects_a_stuck_or_slow_clock(void)
{
    CHECK(sp_a2_window_ok(0, W, 1 * MS) == 0);               /* constant clock: monotonic, but useless */
    CHECK(sp_a2_window_ok(1, W, 1 * MS) == 0);
    CHECK(sp_a2_window_ok(879999999LL, W, 1 * MS) == 0);     /* one ns under 0.8 */
    CHECK(sp_a2_window_ok(100 * MS, W, 1 * MS) == 0);
}

static void a2_rejects_a_clock_that_runs_ahead_of_wall_time(void)
{
    CHECK(sp_a2_window_ok(W + 1 * MS + 1, W, 1 * MS) == 0);  /* one ns over wall + 1 tick */
    CHECK(sp_a2_window_ok(2200 * MS, W, 1 * MS) == 0);
}

static void a2_fails_closed_on_invalid_or_extreme_input(void)
{
    CHECK(sp_a2_window_ok(-1, W, 1 * MS) == 0);              /* a failed clock read is -1 */
    CHECK(sp_a2_window_ok(W, -1, 1 * MS) == 0);
    CHECK(sp_a2_window_ok(W, W, 0) == 0);                    /* a tick of 0 is not a measurement */
    CHECK(sp_a2_window_ok(W, W, -1) == 0);
    CHECK(sp_a2_window_ok(INT64_MAX, INT64_MAX, 1 * MS) == 0); /* no signed overflow (UBSan) */
    CHECK(sp_a2_window_ok(INT64_MAX, W, 1 * MS) == 0);
    CHECK(sp_a2_window_ok(W, INT64_MAX, INT64_MAX) == 0);
    CHECK(sp_a2_window_ok(INT64_MIN, INT64_MIN, INT64_MIN) == 0);
}

/* ---- sp_a2_run_ok: a whole sampling run ---------------------------------------------------------------------- */

static void a2_run_default_twelve_samples_passes(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS); /* 11 intervals = 1.1 s */
    CHECK(wall[11] - wall[0] == 1100 * MS);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 1);
}

static void a2_run_of_ten_or_eleven_samples_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 10, 100 * MS, 100 * MS); /* the old default: 900 ms */
    CHECK(wall[9] - wall[0] == 900 * MS);
    CHECK(sp_a2_run_ok(wall, cpu, 10, 10, 1 * MS) == 0);
    mk_run(wall, cpu, 11, 100 * MS, 100 * MS); /* exactly 1,000 ms */
    CHECK(wall[10] - wall[0] == 1000 * MS);
    CHECK(sp_a2_run_ok(wall, cpu, 11, 11, 1 * MS) == 0);
}

static void a2_run_that_is_short_or_interrupted_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    CHECK(sp_a2_run_ok(wall, cpu, 0, 0, 1 * MS) == 0);  /* no samples */
    CHECK(sp_a2_run_ok(wall, cpu, 1, 1, 1 * MS) == 0);  /* one sample has no span */
    CHECK(sp_a2_run_ok(wall, cpu, 2, 2, 1 * MS) == 0);  /* two samples: 100 ms */
    CHECK(sp_a2_run_ok(wall, cpu, 6, 6, 1 * MS) == 0);  /* run cut off half way: 500 ms */
    CHECK(sp_a2_run_ok(wall, cpu, 11, 11, 1 * MS) == 0); /* one sample short of passing: exactly 1 s */
    mk_run(wall, cpu, 12, 50 * MS, 50 * MS);         /* sleeps cut short: 12 samples, only 550 ms */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    mk_run(wall, cpu, 12, 1 * MS, 1 * MS);           /* sampling interval of 1 ms: 11 ms */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
}

static void a2_run_with_a_failed_or_disordered_read_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    cpu[5] = -1; /* a failed CPU clock read in the middle */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    wall[3] = -1; /* a failed monotonic read */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    cpu[7] = cpu[6] - 1; /* the CPU clock went backwards by 1 ns */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    wall[8] = wall[7] - 1; /* the wall clock went backwards by 1 ns */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    cpu[11] = cpu[0] - 1; /* first sample ahead of last: negative delta */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
}

static void a2_run_with_a_stuck_cpu_clock_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 0); /* monotonic (constant) but frozen */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    mk_run(wall, cpu, 12, 100 * MS, 10 * MS); /* 110 ms of CPU in 1.1 s: ratio 0.1 */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
}

/* A failed read (-1) in the FIRST sample is the dangerous one: it is below every later value, so the
 * non-decreasing check cannot see it, and it would inflate the span or the CPU delta. */
static void a2_run_with_a_failed_first_read_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    /* wall[0] failed: without the read check the span would be 1,100,000,001 ns and the run would pass although
     * the three real samples cover only 100 ms. */
    wall[0] = -1; wall[1] = 1000 * MS; wall[2] = 1100 * MS;
    cpu[0] = 0;   cpu[1] = 900 * MS;   cpu[2] = 1100 * MS;
    CHECK(sp_a2_run_ok(wall, cpu, 3, 3, 1 * MS) == 0);
    /* cpu[0] failed: a frozen clock at 900 ms would look like 900 ms of progress. */
    mk_run(wall, cpu, 12, 100 * MS, 0);
    cpu[0] = -1;
    for (int i = 1; i < 12; i++) {
        cpu[i] = 900 * MS;
    }
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
}

/* The verdict must use the LAST sample, not the one before it. */
static void a2_run_uses_the_last_sample(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 0); /* CPU frozen at 7 ms ... */
    cpu[11] = 7 * MS + 1000 * MS;       /* ... then 1000 ms appear in the last sample: window [880, 1101] ms */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 1);
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    cpu[11] = 7 * MS + 2000 * MS;       /* 1000 ms up to sample 10, then a jump to 2000 ms: ahead of wall time */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
}

static void a2_run_rejects_bad_arguments(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    CHECK(sp_a2_run_ok(NULL, cpu, 12, 12, 1 * MS) == 0);
    CHECK(sp_a2_run_ok(wall, NULL, 12, 12, 1 * MS) == 0);
    CHECK(sp_a2_run_ok(wall, cpu, -1, -1, 1 * MS) == 0);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 0) == 0);
}

/* The sample cap is a bound on the read, tested with fully VALID data so that only the cap can reject it. */
static void a2_run_sample_cap_is_enforced(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES + 1], cpu[SP_A2_MAX_SAMPLES + 1];
    mk_run(wall, cpu, SP_A2_MAX_SAMPLES + 1, 100 * MS, 100 * MS);
    CHECK(sp_a2_run_ok(wall, cpu, SP_A2_MAX_SAMPLES, SP_A2_MAX_SAMPLES, 1 * MS) == 1);     /* the cap itself is allowed */
    CHECK(sp_a2_run_ok(wall, cpu, SP_A2_MAX_SAMPLES + 1, SP_A2_MAX_SAMPLES + 1, 1 * MS) == 0); /* one more is refused */
}

/* A run that recorded fewer (or more) samples than the run was configured for is incomplete, whatever it shows. */
static void a2_run_with_a_different_sample_count_than_requested_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 1);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 13, 1 * MS) == 0); /* stopped one short of the configured 13 */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 20, 1 * MS) == 0);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 11, 1 * MS) == 0); /* more readings than configured is a harness error */
    CHECK(sp_a2_run_ok(wall, cpu, 12, 0, 1 * MS) == 0);
}

/* ---- the CPU window on the measured span, with several tick sizes --------------------------------------------- */

static void a2_cpu_window_is_80_to_100_percent_of_the_span_plus_one_tick(void)
{
    const int64_t ticks[] = {1, 1000, 1 * MS, 10 * MS};
    for (unsigned k = 0; k < sizeof ticks / sizeof ticks[0]; k++) {
        int64_t tick = ticks[k];
        CHECK(sp_a2_window_ok(W * 8 / 10, W, tick) == 1);              /* exactly 80 % of the span passes */
        CHECK(sp_a2_window_ok(W * 8 / 10 - 1, W, tick) == 0);          /* one ns below 80 % fails */
        CHECK(sp_a2_window_ok(W, W, tick) == 1);                       /* 100 % passes */
        CHECK(sp_a2_window_ok(W + tick, W, tick) == 1);                /* 100 % plus exactly one tick passes */
        CHECK(sp_a2_window_ok(W + tick + 1, W, tick) == 0);            /* one ns beyond the tolerance fails */
        CHECK(sp_a2_window_ok(W + 2 * tick, W, tick) == 0);            /* two ticks fail */
        CHECK(sp_a2_window_ok(W / 2, W, tick) == 0);                   /* 50 % fails */
    }
}

/* ---- tick = resolution of the CPU-time clock ------------------------------------------------------------------ */

static void a2_tick_is_only_a_successful_positive_resolution(void)
{
    CHECK(sp_a2_tick_ns(0, 1 * MS) == 1 * MS);
    CHECK(sp_a2_tick_ns(0, 1) == 1);
    CHECK(sp_a2_tick_ns(0, 0) == -1);          /* a zero resolution is not a tick */
    CHECK(sp_a2_tick_ns(0, -5) == -1);
    CHECK(sp_a2_tick_ns(-1, 1 * MS) == -1);    /* clock_getres failed: the number beside it is not trusted */
    CHECK(sp_a2_tick_ns(1, 1 * MS) == -1);     /* any non-zero return code */
    CHECK(sp_a2_tick_ns(0, INT64_MAX) == -1);  /* absurd resolution */
}

static void a2_run_with_an_unknown_clock_resolution_cannot_pass(void)
{
    int64_t wall[SP_A2_MAX_SAMPLES], cpu[SP_A2_MAX_SAMPLES];
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    int64_t good = sp_a2_tick_ns(0, 1 * MS);
    int64_t failed = sp_a2_tick_ns(-1, 1 * MS);
    int64_t zero = sp_a2_tick_ns(0, 0);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, good) == 1);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, failed) == 0);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, zero) == 0);
    /* the tick decides the upper bound: the same run with CPU one tick ahead passes only with a coarse tick */
    mk_run(wall, cpu, 12, 100 * MS, 100 * MS);
    cpu[11] += 5 * MS;
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 1 * MS) == 0);
    CHECK(sp_a2_run_ok(wall, cpu, 12, 12, 5 * MS) == 1);
}

/* ---- integer arithmetic at the boundaries --------------------------------------------------------------------- */

static void a2_integer_arithmetic_is_exact_at_the_boundaries(void)
{
    /* Where floating point rounds: 0.8 * 1,000,000,001 = 800,000,000.8 */
    CHECK(sp_a2_window_ok(800000001LL, 1000000001LL, 1 * MS) == 1);
    CHECK(sp_a2_window_ok(800000000LL, 1000000001LL, 1 * MS) == 0);
    /* 5*C >= 4*T exactly, at a size where 5*C is large: T = 5k, C = 4k */
    const int64_t k = SP_NS_SANE_MAX / 5;
    CHECK(sp_a2_window_ok(4 * k, 5 * k, 1 * MS) == 1);
    CHECK(sp_a2_window_ok(4 * k - 1, 5 * k, 1 * MS) == 0);
    /* the sanity cap itself is a measurement-size limit, one above it is refused, nothing overflows */
    CHECK(sp_a2_window_ok(SP_NS_SANE_MAX, SP_NS_SANE_MAX, 1 * MS) == 1);
    CHECK(sp_a2_window_ok(SP_NS_SANE_MAX, SP_NS_SANE_MAX, SP_NS_SANE_MAX) == 1);
    CHECK(sp_a2_window_ok(SP_NS_SANE_MAX + 1, SP_NS_SANE_MAX, 1 * MS) == 0);
    CHECK(sp_a2_window_ok(SP_NS_SANE_MAX, SP_NS_SANE_MAX + 1, 1 * MS) == 0);
    CHECK(sp_a2_window_ok(SP_NS_SANE_MAX, SP_NS_SANE_MAX, SP_NS_SANE_MAX + 1) == 0);
    /* a run whose raw readings sit at the cap: subtracting first and last must not overflow */
    int64_t wall[2] = {SP_NS_SANE_MAX - 2 * W, SP_NS_SANE_MAX};
    int64_t cpu[2] = {0, 2 * W};
    CHECK(sp_a2_run_ok(wall, cpu, 2, 2, 1 * MS) == 1);
    int64_t wall_hi[2] = {0, INT64_MAX};
    int64_t cpu_hi[2] = {0, INT64_MAX};
    CHECK(sp_a2_run_ok(wall_hi, cpu_hi, 2, 2, 1 * MS) == 0);
}

/* ---- B2 and C1 ----------------------------------------------------------------------------------------------- */

static void b2_needs_all_of_at_least_twenty_trials(void)
{
    CHECK(sp_b2_all_arrived(20, 20) == 1); /* the documented 20/20 */
    CHECK(sp_b2_all_arrived(21, 21) == 1);
    CHECK(sp_b2_all_arrived(19, 20) == 0); /* one pulse lost */
    CHECK(sp_b2_all_arrived(0, 20) == 0);
    CHECK(sp_b2_all_arrived(3, 3) == 0);   /* 3/3 is not 20/20: --trials 3 must not print PASS */
    CHECK(sp_b2_all_arrived(19, 19) == 0);
    CHECK(sp_b2_all_arrived(0, 0) == 0);
    CHECK(sp_b2_all_arrived(-20, -20) == 0);
    CHECK(sp_b2_all_arrived(21, 20) == 0); /* more pulses than trials is a harness error, not a pass */
}

static void c1_requires_exactly_threads_plus_one(void)
{
    CHECK(sp_c1_count_ok(3, 2, 1) == 1); /* spike_hog --threads 2: main thread + 2 workers */
    CHECK(sp_c1_count_ok(2, 1, 1) == 1);
    CHECK(sp_c1_count_ok(2, 2, 1) == 0); /* one too few */
    CHECK(sp_c1_count_ok(4, 2, 1) == 0); /* one too many */
    CHECK(sp_c1_count_ok(1, 2, 1) == 0);
    CHECK(sp_c1_count_ok(257, 2, 1) == 0);
}

static void c1_requires_the_enumeration_to_end_with_esrch(void)
{
    CHECK(sp_c1_count_ok(3, 2, 0) == 0); /* right count, but the walk stopped for another reason */
}

static void c1_fails_closed_on_invalid_input(void)
{
    CHECK(sp_c1_count_ok(0, 1, 1) == 0);
    CHECK(sp_c1_count_ok(-1, 1, 1) == 0);
    CHECK(sp_c1_count_ok(3, 0, 1) == 0);  /* expected count not supplied */
    CHECK(sp_c1_count_ok(3, -2, 1) == 0);
    CHECK(sp_c1_count_ok(1, 0, 1) == 0);  /* "0 workers + main" is not a valid expectation */
    CHECK(sp_c1_count_ok(2147483647, 2147483647, 1) == 0); /* no int overflow on threads + 1 */
    CHECK(sp_c1_count_ok(2147483647, 2147483646, 1) == 1);
}

int main(void)
{
    puts("test_spike_criteria");
    RUN(a2_span_must_be_strictly_greater_than_one_second);
    RUN(a2_accepts_the_documented_cpu_window);
    RUN(a2_rejects_a_stuck_or_slow_clock);
    RUN(a2_rejects_a_clock_that_runs_ahead_of_wall_time);
    RUN(a2_fails_closed_on_invalid_or_extreme_input);
    RUN(a2_run_default_twelve_samples_passes);
    RUN(a2_run_of_ten_or_eleven_samples_cannot_pass);
    RUN(a2_run_that_is_short_or_interrupted_cannot_pass);
    RUN(a2_run_with_a_failed_or_disordered_read_cannot_pass);
    RUN(a2_run_with_a_stuck_cpu_clock_cannot_pass);
    RUN(a2_run_with_a_failed_first_read_cannot_pass);
    RUN(a2_run_uses_the_last_sample);
    RUN(a2_run_rejects_bad_arguments);
    RUN(a2_run_sample_cap_is_enforced);
    RUN(a2_run_with_a_different_sample_count_than_requested_cannot_pass);
    RUN(a2_cpu_window_is_80_to_100_percent_of_the_span_plus_one_tick);
    RUN(a2_tick_is_only_a_successful_positive_resolution);
    RUN(a2_run_with_an_unknown_clock_resolution_cannot_pass);
    RUN(a2_integer_arithmetic_is_exact_at_the_boundaries);
    RUN(b2_needs_all_of_at_least_twenty_trials);
    RUN(c1_requires_exactly_threads_plus_one);
    RUN(c1_requires_the_enumeration_to_end_with_esrch);
    RUN(c1_fails_closed_on_invalid_input);
    TF_TEST_DONE("test_spike_criteria");
}
