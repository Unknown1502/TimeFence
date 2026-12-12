/* tf_periodic: a periodic real-time-style task used as the "victim" in TimeFence scenarios.
 *
 *   tf_periodic [--period-ms P] [--work-ms W] [--seconds S] [--prio X]
 *
 * Every P ms (absolute CLOCK_MONOTONIC releases, so lateness does not accumulate) the task burns W ms of its OWN
 * CPU time, then sleeps to the next release. Per job:
 *   start_lateness = first-run time - release time
 *   response       = completion - release
 *   a job MISSES its deadline when response > P (deadline = next release).
 * Output: one summary line "tf_periodic jobs=.. misses=.. miss_permille=.. max_start_late_ns=.. p99_response_ns=..
 * max_response_ns=.." and, with --csv, one CSV line per job. Run unenrolled; it is the thing being protected. */
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define NS_PER_S 1000000000LL
#define MAX_JOBS 20000

static int64_t ts_ns(const struct timespec *t)
{
    return (int64_t)t->tv_sec * NS_PER_S + t->tv_nsec;
}

static int64_t clk(clockid_t id)
{
    struct timespec t;
    clock_gettime(id, &t);
    return ts_ns(&t);
}

static int cmp(const void *a, const void *b)
{
    int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

int main(int argc, char **argv)
{
    int period_ms = 10, work_ms = 2, seconds = 10, prio = -1, csv = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--period-ms") == 0 && i + 1 < argc) {
            period_ms = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--work-ms") == 0 && i + 1 < argc) {
            work_ms = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--seconds") == 0 && i + 1 < argc) {
            seconds = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            prio = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--csv") == 0) {
            csv = 1;
        } else {
            fprintf(stderr, "usage: %s [--period-ms P] [--work-ms W] [--seconds S] [--prio X] [--csv]\n", argv[0]);
            return 2;
        }
    }
    if (period_ms < 2 || work_ms < 1 || work_ms >= period_ms || seconds < 1 ||
        (int64_t)seconds * 1000 / period_ms > MAX_JOBS) {
        fprintf(stderr, "tf_periodic: need 2 <= period, 1 <= work < period, jobs <= %d\n", MAX_JOBS);
        return 2;
    }
    if (prio > 0) {
        struct sched_param sp = { .sched_priority = prio };
        if (pthread_setschedparam(pthread_self(), SCHED_RR, &sp) != 0) {
            fprintf(stderr, "tf_periodic: cannot set priority %d: %s\n", prio, strerror(errno));
            return 1;
        }
    }
    static int64_t resp[MAX_JOBS];
    int64_t max_late = 0, max_resp = 0;
    int jobs = (int)((int64_t)seconds * 1000 / period_ms), misses = 0;
    const int64_t period = (int64_t)period_ms * 1000000LL, work = (int64_t)work_ms * 1000000LL;
    printf("tf_periodic pid=%d period_ms=%d work_ms=%d seconds=%d prio=%d\n", (int)getpid(), period_ms, work_ms,
           seconds, prio);
    fflush(stdout);
    int64_t t0 = clk(CLOCK_MONOTONIC) + 50000000LL; /* first release in 50 ms */
    if (csv) {
        printf("CSV,tf_periodic,job,release_ns,start_late_ns,response_ns,miss\n");
    }
    for (int j = 0; j < jobs; j++) {
        int64_t rel = t0 + (int64_t)j * period;
        struct timespec at = { (time_t)(rel / NS_PER_S), (long)(rel % NS_PER_S) };
        while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &at, NULL) == EINTR) {
        }
        int64_t start = clk(CLOCK_MONOTONIC);
        int64_t cpu0 = clk(CLOCK_THREAD_CPUTIME_ID);
        while (clk(CLOCK_THREAD_CPUTIME_ID) - cpu0 < work) {
        }
        int64_t done = clk(CLOCK_MONOTONIC);
        int64_t late = start - rel, r = done - rel;
        int miss = r > period;
        misses += miss;
        resp[j] = r;
        if (late > max_late) {
            max_late = late;
        }
        if (r > max_resp) {
            max_resp = r;
        }
        if (csv) {
            printf("CSV,tf_periodic,%d,%lld,%lld,%lld,%d\n", j, (long long)rel, (long long)late, (long long)r, miss);
        }
    }
    qsort(resp, (size_t)jobs, sizeof resp[0], cmp);
    printf("tf_periodic jobs=%d misses=%d miss_permille=%d max_start_late_ns=%lld p99_response_ns=%lld "
           "max_response_ns=%lld\n",
           jobs, misses, jobs > 0 ? (int)((int64_t)misses * 1000 / jobs) : 0, (long long)max_late,
           (long long)resp[(jobs * 99) / 100 >= jobs ? jobs - 1 : (jobs * 99) / 100], (long long)max_resp);
    return 0;
}
