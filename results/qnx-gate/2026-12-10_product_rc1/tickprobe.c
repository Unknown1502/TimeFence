/* Diagnostic: timer granularity seen by the guest. (1) actual duration of nanosleep(1 ms) x300, (2) delay between a
 * process-CPU-clock timer's nominal expiry and the pulse, with the process spinning alone, for several budgets. */
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sched.h>
#include <sys/neutrino.h>
#include <time.h>
static int64_t now(clockid_t c) { struct timespec t; clock_gettime(c, &t); return (int64_t)t.tv_sec * 1000000000LL + t.tv_nsec; }
static int cmp(const void *a, const void *b) { int64_t x = *(const int64_t *)a, y = *(const int64_t *)b; return (x > y) - (x < y); }
static void dist(const char *n, int64_t *v, int k)
{
    qsort(v, (size_t)k, sizeof v[0], cmp);
    printf("%-34s n=%d min=%lld p50=%lld p90=%lld p99=%lld max=%lld (ns)\n", n, k, (long long)v[0], (long long)v[k / 2],
           (long long)v[k * 9 / 10], (long long)v[k * 99 / 100], (long long)v[k - 1]);
}
static volatile int g_run = 1;
static void *spin(void *a) { volatile unsigned long x = 0; (void)a; while (g_run) { x++; } return NULL; }
int main(void)
{
    struct sched_param sp = { .sched_priority = 20 };
    pthread_setschedparam(pthread_self(), SCHED_RR, &sp);
    pthread_t th;
    pthread_attr_t at;
    pthread_attr_init(&at);
    struct sched_param lo = { .sched_priority = 5 }; /* below sshd (10): the guest stays reachable */
    pthread_attr_setinheritsched(&at, PTHREAD_EXPLICIT_SCHED);
    pthread_attr_setschedpolicy(&at, SCHED_RR);
    pthread_attr_setschedparam(&at, &lo);
    pthread_create(&th, &at, spin, NULL);
    static int64_t v[400];
    for (int i = 0; i < 300; i++) { struct timespec s = {0, 1000000}; int64_t t0 = now(CLOCK_MONOTONIC); nanosleep(&s, NULL); v[i] = now(CLOCK_MONOTONIC) - t0; }
    dist("nanosleep(1ms) actual", v, 300);
    for (int i = 0; i < 100; i++) { struct timespec s = {0, 10000000}; int64_t t0 = now(CLOCK_MONOTONIC); nanosleep(&s, NULL); v[i] = now(CLOCK_MONOTONIC) - t0; }
    dist("nanosleep(10ms) actual", v, 100);
    int chid = ChannelCreate(_NTO_CHF_PRIVATE), coid = ConnectAttach(0, 0, chid, _NTO_SIDE_CHANNEL, 0);
    clockid_t cid; clock_getcpuclockid(0, &cid);
    int64_t budgets[] = { 2500000, 5000000, 10000000, 25000000, 50000000 };
    for (int b = 0; b < 5; b++) {
        timer_t t; struct sigevent ev; SIGEV_PULSE_INIT(&ev, coid, 20, _PULSE_CODE_MINAVAIL + 1, 0);
        timer_create(cid, &ev, &t);
        int k = 0;
        for (int i = 0; i < 40; i++) {
            struct itimerspec it; memset(&it, 0, sizeof it);
            it.it_value.tv_sec = budgets[b] / 1000000000LL; it.it_value.tv_nsec = budgets[b] % 1000000000LL;
            int64_t c0 = now(cid);
            timer_settime(t, 0, &it, NULL);
            struct _pulse p;
            MsgReceivePulse(chid, &p, sizeof p, NULL);
            v[k++] = (now(cid) - c0) - budgets[b];
            (void)p;
        }
        char name[64]; snprintf(name, sizeof name, "cpu-timer overshoot budget=%lldms", (long long)(budgets[b] / 1000000));
        dist(name, v, k);
        timer_delete(t);
    }
    g_run = 0;
    pthread_join(th, NULL);
    return 0;
}
