/* DIAGNOSTIC ONLY: do two spinning threads both make progress (is the 2nd vCPU executing)? */
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <sys/neutrino.h>
static int64_t now(clockid_t c) { struct timespec t; clock_gettime(c, &t); return (int64_t)t.tv_sec * 1000000000LL + t.tv_nsec; }
struct r { unsigned long n; int64_t cpu; int cpu_at_end; };
static void *spin(void *a)
{
    struct r *r = a;
    int64_t s = now(CLOCK_MONOTONIC);
    while (now(CLOCK_MONOTONIC) - s < 3000000000LL) r->n++;
    r->cpu = now(CLOCK_THREAD_CPUTIME_ID);
    return 0;
}
int main(void)
{
    pthread_t t[2]; struct r r[2] = {{0},{0}};
    for (int i = 0; i < 2; i++) pthread_create(&t[i], 0, spin, &r[i]);
    for (int i = 0; i < 2; i++) pthread_join(t[i], 0);
    for (int i = 0; i < 2; i++) printf("thread %d iters=%lu thread_cpu_ns=%lld\n", i, r[i].n, (long long)r[i].cpu);
    return 0;
}
