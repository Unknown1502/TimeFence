/* DIAGNOSTIC ONLY (not a gate spike): does the guest deliver timer wakeups while a CPU is spun? */
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <sys/neutrino.h>
static int64_t now(clockid_t c) { struct timespec t; clock_gettime(c, &t); return (int64_t)t.tv_sec * 1000000000LL + t.tv_nsec; }
static volatile int stop;
static void *sleeper(void *a)
{
    (void)a;
    for (int i = 0; i < 8 && !stop; i++) {
        int64_t s = now(CLOCK_MONOTONIC);
        struct timespec d = { 0, 100000000 };
        nanosleep(&d, 0);
        int64_t e = now(CLOCK_MONOTONIC);
        printf("sleep100ms #%d actual=%lld ns (mono %lld)\n", i, (long long)(e - s), (long long)e);
        fflush(stdout);
    }
    return 0;
}
int main(int c, char **v)
{
    int spin_s = c > 1 ? atoi(v[1]) : 3;
    int with_sleeper = c > 2 ? atoi(v[2]) : 1;
    pthread_t t;
    printf("start mono=%lld cycles=%llu\n", (long long)now(CLOCK_MONOTONIC), (unsigned long long)ClockCycles());
    fflush(stdout);
    if (with_sleeper) pthread_create(&t, 0, sleeper, 0);
    int64_t s = now(CLOCK_MONOTONIC);
    uint64_t c0 = ClockCycles();
    unsigned long n = 0;
    int64_t maxgap = 0, last = s;
    while (now(CLOCK_MONOTONIC) - s < (int64_t)spin_s * 1000000000LL) {
        n++;
        int64_t x = now(CLOCK_MONOTONIC);
        if (x - last > maxgap) maxgap = x - last;
        last = x;
    }
    printf("spin done: mono_elapsed=%lld cycles_elapsed=%llu iters=%lu max_gap_ns=%lld\n", (long long)(now(CLOCK_MONOTONIC) - s), (unsigned long long)(ClockCycles() - c0), n, (long long)maxgap);
    stop = 1;
    if (with_sleeper) pthread_join(t, 0);
    return 0;
}
