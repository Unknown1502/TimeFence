/* Spike A: read ANOTHER process's CPU-time clock.
 *
 * Usage: spike_governor <pid> [--samples N] [--interval-ms M] [--follow-s S]
 *   A1 clock_getcpuclockid(pid) from a different process
 *   A2 N readings M ms apart (default 12 x 100 ms = 11 intervals, about 1.1 s). With T = measured
 *      CLOCK_MONOTONIC span first-to-last sample, C = CPU-clock delta over the same samples and tick = the
 *      resolution of the target's CPU-time clock (clock_getres on its clock id): PASS needs every read to
 *      succeed, both clocks non-decreasing, T > 1,000,000,000 ns (strict), 5*C >= 4*T and C <= T + tick
 *      (docs/GATE.md, frozen 2026-12-09; the whole verdict is sp_a2_run_ok in spike_criteria.h, host-tested).
 *      A shorter span, e.g. --samples 11 (exactly 1.0 s) or a run whose sleeps were cut short, cannot print
 *      PASS. Valid only for a 1-thread hog on an otherwise idle target.
 *   A3 invalid pid -> error code recorded
 *   A4 keep reading every 100 ms for up to S s until the target exits; record the error
 *
 * Run with `spike_hog --threads 1 --seconds 5` as target for the A2 ratio criterion.
 * STATUS: written against QNX 8.0 docs. NOT YET COMPILED OR RUN on QNX.
 */
#include <limits.h>
#include <stdlib.h>

#include "spike_common.h"
#include "spike_criteria.h"

/* POSIX says clock_getcpuclockid returns an error number; QNX's example tests != 0.
 * Record both the return value and errno so the real convention is observed, not assumed. */
static int get_clock(pid_t pid, clockid_t *cid, int *err_out)
{
    errno = 0;
    int rc = clock_getcpuclockid(pid, cid);
    *err_out = errno;
    return rc;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s <pid> [--samples N] [--interval-ms M] [--follow-s S]\n", argv[0]);
        return 2;
    }
    pid_t pid = (pid_t)atoi(argv[1]);
    int samples = 12, interval_ms = 100, follow_s = 30;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--samples") == 0 && i + 1 < argc) {
            samples = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--interval-ms") == 0 && i + 1 < argc) {
            interval_ms = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--follow-s") == 0 && i + 1 < argc) {
            follow_s = atoi(argv[++i]);
        } else {
            fprintf(stderr, "unknown argument: %s\n", argv[i]);
            return 2;
        }
    }
    if (pid <= 0 || samples < 2 || samples > SP_A2_MAX_SAMPLES || interval_ms < 1 || follow_s < 0) {
        fprintf(stderr, "invalid arguments (samples must be 2..%d)\n", SP_A2_MAX_SAMPLES);
        return 2;
    }
    sp_print_env("spike_governor");

    /* A1 */
    clockid_t cid;
    int err = 0;
    int rc = get_clock(pid, &cid, &err);
    SP_RESULT("A1", rc == 0, "clock_getcpuclockid(%d) rc=%d errno=%d (%s) clockid=%ld",
              (int)pid, rc, err, strerror(err), rc == 0 ? (long)cid : -1L);
    if (rc != 0) {
        return 1;
    }

    /* A2 */
    int64_t wall_s[SP_A2_MAX_SAMPLES], cpu_s[SP_A2_MAX_SAMPLES];
    printf("CSV,spike_governor,sample,wall_ns,cpu_ns,cpu_delta_ns\n");
    for (int s = 0; s < samples; s++) {
        int64_t wall = sp_clock_ns(CLOCK_MONOTONIC);
        int wall_errno = errno;
        int64_t cpu = sp_clock_ns(cid);
        int cpu_errno = errno;
        if (wall < 0 || cpu < 0) {
            SP_RESULT("A2", 0, "clock read failed at sample %d: monotonic=%lld cpu=%lld errno=%d (%s)", s,
                      (long long)wall, (long long)cpu, wall < 0 ? wall_errno : cpu_errno,
                      strerror(wall < 0 ? wall_errno : cpu_errno));
            return 1;
        }
        wall_s[s] = wall;
        cpu_s[s] = cpu;
        printf("CSV,spike_governor,%d,%lld,%lld,%lld\n", s, (long long)wall, (long long)cpu,
               (long long)(s == 0 ? 0 : cpu - cpu_s[s - 1]));
        if (s + 1 < samples) { /* no sleep after the last sample: it would not count toward the span */
            sp_sleep_ns((int64_t)interval_ms * 1000000LL);
        }
    }
    int64_t dcpu = cpu_s[samples - 1] - cpu_s[0], dwall = wall_s[samples - 1] - wall_s[0];
    /* tick = resolution of the target's CPU-time clock (not CLOCK_MONOTONIC). A failed or zero answer is recorded
     * and makes A2 FAIL; it is never replaced by another clock's resolution. */
    struct timespec tick_res = {0, 0};
    errno = 0;
    int res_rc = clock_getres(cid, &tick_res);
    int res_errno = errno;
    int64_t tick_ns = sp_a2_tick_ns(res_rc, res_rc == 0 ? sp_ts_ns(&tick_res) : -1);
    int a2_ok = sp_a2_run_ok(wall_s, cpu_s, samples, samples, tick_ns);
    SP_RESULT("A2", a2_ok,
              "samples=%d wall_span_ns=%lld (must be > %lld) cpu_delta_ns=%lld cpu_clock_tick_ns=%lld "
              "(clock_getres rc=%d errno=%d) ratio_permille=%lld (needs 800..1000 + 1 tick)",
              samples, (long long)dwall, (long long)SP_A2_WALL_FLOOR_NS, (long long)dcpu, (long long)tick_ns,
              res_rc, res_rc == 0 ? 0 : res_errno, (long long)(dwall > 0 ? dcpu * 1000 / dwall : -1));

    /* A3: a pid that should not exist. Record where the failure surfaces. */
    clockid_t bad;
    int bad_err = 0;
    int bad_rc = get_clock((pid_t)(INT_MAX - 1), &bad, &bad_err);
    if (bad_rc == 0) {
        int64_t v = sp_clock_ns(bad);
        int gerr = errno;
        SP_RESULT("A3", v < 0, "getcpuclockid accepted invalid pid; clock_gettime=%lld errno=%d (%s)",
                  (long long)v, v < 0 ? gerr : 0, v < 0 ? strerror(gerr) : "none");
    } else {
        SP_RESULT("A3", 1, "invalid pid rejected rc=%d errno=%d (%s)", bad_rc, bad_err, strerror(bad_err));
    }

    /* A4: follow until the target exits. */
    int64_t deadline = sp_clock_ns(CLOCK_MONOTONIC) + (int64_t)follow_s * NS_PER_S;
    int64_t last_good = cpu_s[samples - 1];
    while (sp_clock_ns(CLOCK_MONOTONIC) < deadline) {
        int64_t v = sp_clock_ns(cid);
        if (v < 0) {
            int e = errno;
            SP_RESULT("A4", 1, "read after target exit fails errno=%d (%s) last_good_cpu_ns=%lld",
                      e, strerror(e), (long long)last_good);
            return 0;
        }
        last_good = v;
        sp_sleep_ns(100000000LL);
    }
    SP_INFO("A4", "target still alive after %d s; exit not observed (last_cpu_ns=%lld)", follow_s,
            (long long)last_good);
    return 0;
}
