/* timer_diag.c - TimeFence-free timer-delivery diagnostic: idle versus busy guest CPU.
 *
 * Derived from the earlier tickprobe.c (same scheduling set-up: main thread SCHED_RR 20, optional spinner thread
 * SCHED_RR 5 with explicit scheduling, pulses at priority 20, same nanosleep and process-CPU-clock-timer tests).
 * It contains no TimeFence code, never opens /dev/timefence and never starts a daemon.
 *
 * usage: timer_diag <idle|busy> <canary|full> <label> <limit_seconds>
 *
 * Clock domains are kept apart in the raw output:
 *   target_mono   scheduled expiry on CLOCK_MONOTONIC (absolute for the monotonic timers; nominal t0+budget for the CPU timer)
 *   receipt_mono  CLOCK_MONOTONIC read immediately after nanosleep()/MsgReceivePulse() returned
 *   mono_elapsed  receipt_mono - t0 (CLOCK_MONOTONIC)
 *   cpu_elapsed   process CPU-clock advance over the same sample (CPU-clock tests only, else -1)
 * Raw sample line:  S <test> <idx> <requested_ns> <target_mono_ns> <receipt_mono_ns> <mono_elapsed_ns> <cpu_elapsed_ns> <status>
 * Summary line:     D <test> n=<> min= p50= p95= p99= max= missed=<> (ns; the metric is named in the test name)
 *
 * Finite lifetime: SIGALRM (alarm) terminates the process after <limit_seconds>; the spinner also stops by itself at a
 * monotonic deadline; the test loops stop at the same deadline and report what they have.
 * The process CPU-clock timer test is skipped in idle mode: a sleeping process does not accumulate CPU time, so such a
 * timer would never fire (by construction, not a finding).
 */
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/neutrino.h>
#include <time.h>
#include <unistd.h>

#define PULSE_CODE (_PULSE_CODE_MINAVAIL + 1)
#define PULSE_PRIO 20
#define MAXN 512

static volatile int g_run = 1;
static int64_t g_deadline_mono;
static int g_aborted;
static int g_chid, g_coid;

static int64_t now_ns(clockid_t c)
{
    struct timespec t;
    clock_gettime(c, &t);
    return (int64_t)t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void iso_now(char *buf, size_t n)
{
    struct timespec t;
    struct tm tmv;
    clock_gettime(CLOCK_REALTIME, &t);
    gmtime_r(&t.tv_sec, &tmv);
    snprintf(buf, n, "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ", tmv.tm_year + 1900, tmv.tm_mon + 1, tmv.tm_mday, tmv.tm_hour,
             tmv.tm_min, tmv.tm_sec, (int)((t.tv_nsec / 1000000L) % 1000));
}

static int cmp64(const void *a, const void *b)
{
    int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

static void summarize(const char *name, const int64_t *v, int n, int missed)
{
    static int64_t tmp[MAXN * 4];
    if (n <= 0) {
        printf("D %s n=0 missed=%d\n", name, missed);
        return;
    }
    memcpy(tmp, v, (size_t)n * sizeof tmp[0]);
    qsort(tmp, (size_t)n, sizeof tmp[0], cmp64);
    printf("D %s n=%d min=%lld p50=%lld p95=%lld p99=%lld max=%lld missed=%d\n", name, n, (long long)tmp[0],
           (long long)tmp[n / 2], (long long)tmp[n * 95 / 100], (long long)tmp[n * 99 / 100], (long long)tmp[n - 1], missed);
}

static void *spin(void *a)
{
    volatile unsigned long x = 0;
    unsigned long n = 0;
    (void)a;
    while (g_run) {
        x++;
        /* finite lifetime even if the main thread is lost: look at the clock about every few ms (a syscall; no VM exit) */
        if ((++n & 0x3FFFFFUL) == 0 && now_ns(CLOCK_MONOTONIC) > g_deadline_mono) {
            break;
        }
    }
    return NULL;
}

static int past_deadline(void)
{
    if (now_ns(CLOCK_MONOTONIC) > g_deadline_mono) {
        if (!g_aborted) {
            printf("# ABORT_DEADLINE reached: remaining tests are skipped\n");
        }
        g_aborted = 1;
    }
    return g_aborted;
}

/* 0 = pulse received, -1 = timeout (or other error) */
static int recv_pulse(int64_t timeout_ns)
{
    struct _pulse p;
    uint64_t to = (uint64_t)timeout_ns;
    TimerTimeout(CLOCK_MONOTONIC, _NTO_TIMEOUT_RECEIVE, NULL, &to, NULL);
    if (MsgReceivePulse(g_chid, &p, sizeof p, NULL) != 0) {
        return -1;
    }
    return (p.code == PULSE_CODE) ? 0 : -1;
}

static void to_ts(int64_t ns, struct timespec *ts)
{
    ts->tv_sec = (time_t)(ns / 1000000000LL);
    ts->tv_nsec = (long)(ns % 1000000000LL);
}

static void test_nanosleep(const char *name, int64_t req_ns, int n)
{
    static int64_t v[MAXN];
    int k = 0;
    for (int i = 0; i < n && !past_deadline(); i++) {
        struct timespec s;
        to_ts(req_ns, &s);
        int64_t t0 = now_ns(CLOCK_MONOTONIC);
        int rc = nanosleep(&s, NULL);
        int64_t t1 = now_ns(CLOCK_MONOTONIC);
        printf("S %s %d %lld %lld %lld %lld -1 %s\n", name, i, (long long)req_ns, (long long)(t0 + req_ns), (long long)t1,
               (long long)(t1 - t0), rc == 0 ? "OK" : "INTR");
        v[k++] = t1 - t0;
    }
    char nm[192];
    snprintf(nm, sizeof nm, "%s_mono_elapsed", name);
    summarize(nm, v, k, 0);
}

static void test_mono_pulse(int64_t interval_ns, int n)
{
    static int64_t lat[MAXN];
    char name[64];
    snprintf(name, sizeof name, "mono_pulse_%lldus", (long long)(interval_ns / 1000));
    struct sigevent ev;
    timer_t t;
    SIGEV_PULSE_INIT(&ev, g_coid, PULSE_PRIO, PULSE_CODE, 0);
    if (timer_create(CLOCK_MONOTONIC, &ev, &t) != 0) {
        printf("# %s timer_create failed errno=%d\n", name, errno);
        return;
    }
    int k = 0, missed = 0;
    for (int i = 0; i < n && !past_deadline(); i++) {
        struct itimerspec it;
        memset(&it, 0, sizeof it);
        int64_t t0 = now_ns(CLOCK_MONOTONIC);
        int64_t target = t0 + interval_ns;
        to_ts(target, &it.it_value);
        if (timer_settime(t, TIMER_ABSTIME, &it, NULL) != 0) {
            printf("# %s timer_settime failed errno=%d\n", name, errno);
            break;
        }
        int rc = recv_pulse(4 * interval_ns + 200000000LL);
        int64_t rx = now_ns(CLOCK_MONOTONIC);
        if (rc != 0) {
            missed++;
            printf("S %s %d %lld %lld %lld %lld -1 MISSED\n", name, i, (long long)interval_ns, (long long)target, (long long)rx,
                   (long long)(rx - t0));
            memset(&it, 0, sizeof it);
            timer_settime(t, 0, &it, NULL); /* disarm; do not continue this test (a stale pulse could be mistaken) */
            break;
        }
        printf("S %s %d %lld %lld %lld %lld -1 OK\n", name, i, (long long)interval_ns, (long long)target, (long long)rx,
               (long long)(rx - t0));
        lat[k++] = rx - target;
    }
    timer_delete(t);
    char nm[192];
    snprintf(nm, sizeof nm, "%s_lateness_receipt_minus_target", name);
    summarize(nm, lat, k, missed);
}

static void test_cpu_pulse(clockid_t cid, int64_t budget_ns, int n)
{
    static int64_t ov[MAXN];
    char name[64];
    snprintf(name, sizeof name, "cpu_pulse_%lldus", (long long)(budget_ns / 1000));
    struct sigevent ev;
    timer_t t;
    SIGEV_PULSE_INIT(&ev, g_coid, PULSE_PRIO, PULSE_CODE, 0);
    if (timer_create(cid, &ev, &t) != 0) {
        printf("# %s timer_create failed errno=%d\n", name, errno);
        return;
    }
    int k = 0, missed = 0;
    for (int i = 0; i < n && !past_deadline(); i++) {
        struct itimerspec it;
        memset(&it, 0, sizeof it);
        to_ts(budget_ns, &it.it_value);
        int64_t c0 = now_ns(cid), m0 = now_ns(CLOCK_MONOTONIC);
        if (timer_settime(t, 0, &it, NULL) != 0) {
            printf("# %s timer_settime failed errno=%d\n", name, errno);
            break;
        }
        int rc = recv_pulse(4 * budget_ns + 200000000LL);
        int64_t m1 = now_ns(CLOCK_MONOTONIC), c1 = now_ns(cid);
        if (rc != 0) {
            missed++;
            printf("S %s %d %lld %lld %lld %lld %lld MISSED\n", name, i, (long long)budget_ns, (long long)(m0 + budget_ns),
                   (long long)m1, (long long)(m1 - m0), (long long)(c1 - c0));
            memset(&it, 0, sizeof it);
            timer_settime(t, 0, &it, NULL);
            break;
        }
        printf("S %s %d %lld %lld %lld %lld %lld OK\n", name, i, (long long)budget_ns, (long long)(m0 + budget_ns), (long long)m1,
               (long long)(m1 - m0), (long long)(c1 - c0));
        ov[k++] = (c1 - c0) - budget_ns; /* CPU-clock domain, as in tickprobe.c */
    }
    timer_delete(t);
    char nm[192];
    snprintf(nm, sizeof nm, "%s_cpu_overshoot_cpuelapsed_minus_budget", name);
    summarize(nm, ov, k, missed);
}

static void test_overhead(clockid_t cid, const char *name, int n)
{
    static int64_t v[MAXN * 2];
    if (n > MAXN * 2) {
        n = MAXN * 2;
    }
    for (int i = 0; i < n; i++) {
        int64_t a = now_ns(cid);
        int64_t b = now_ns(cid);
        v[i] = b - a;
    }
    summarize(name, v, n, 0);
}

int main(int argc, char **argv)
{
    if (argc != 5) {
        fprintf(stderr, "usage: timer_diag <idle|busy> <canary|full> <label> <limit_seconds>\n");
        return 2;
    }
    int busy = strcmp(argv[1], "busy") == 0;
    if (!busy && strcmp(argv[1], "idle") != 0) {
        fprintf(stderr, "mode must be idle or busy\n");
        return 2;
    }
    int full = strcmp(argv[2], "full") == 0;
    if (!full && strcmp(argv[2], "canary") != 0) {
        fprintf(stderr, "profile must be canary or full\n");
        return 2;
    }
    const char *label = argv[3];
    int limit = atoi(argv[4]);
    if (limit < 10 || limit > 600) {
        fprintf(stderr, "limit_seconds must be 10..600\n");
        return 2;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm((unsigned)limit); /* hard stop: SIGALRM terminates the whole process (default action) */
    int64_t start_mono = now_ns(CLOCK_MONOTONIC);
    g_deadline_mono = start_mono + (int64_t)(limit - 5) * 1000000000LL;

    struct sched_param sp = { .sched_priority = 20 };
    int src = pthread_setschedparam(pthread_self(), SCHED_RR, &sp);
    if (src != 0) {
        fprintf(stderr, "cannot set main thread SCHED_RR 20 (rc=%d): refusing to run\n", src);
        return 2;
    }

    char ts[96];
    iso_now(ts, sizeof ts);
    struct _clockperiod cp;
    memset(&cp, 0, sizeof cp);
    int cprc = ClockPeriod(CLOCK_REALTIME, NULL, &cp, 0);
    struct timespec res;
    clock_getres(CLOCK_MONOTONIC, &res);
    printf("# tool=timer_diag version=1\n");
    printf("# label=%s mode=%s profile=%s limit_s=%d pid=%d\n", label, busy ? "busy" : "idle", full ? "full" : "canary", limit, (int)getpid());
    printf("# start_realtime=%s start_mono_ns=%lld\n", ts, (long long)start_mono);
    printf("# clock_getres_monotonic_ns=%ld ClockPeriod_rc=%d ClockPeriod_nsec=%u\n", res.tv_nsec, cprc, (unsigned)cp.nsec);

    pthread_t th;
    int have_spinner = 0;
    if (busy) {
        pthread_attr_t at;
        struct sched_param lo = { .sched_priority = 5 }; /* below sshd (10): the guest stays reachable */
        pthread_attr_init(&at);
        pthread_attr_setinheritsched(&at, PTHREAD_EXPLICIT_SCHED);
        pthread_attr_setschedpolicy(&at, SCHED_RR);
        pthread_attr_setschedparam(&at, &lo);
        if (pthread_create(&th, &at, spin, NULL) != 0) {
            fprintf(stderr, "cannot create spinner thread\n");
            return 2;
        }
        have_spinner = 1;
        int pol = 0;
        struct sched_param got;
        pthread_getschedparam(th, &pol, &got);
        printf("# spinner policy=%d (SCHED_RR=%d) priority=%d\n", pol, SCHED_RR, got.sched_priority);
    } else {
        printf("# spinner: none (idle)\n");
    }
    {
        int pol = 0;
        struct sched_param got;
        pthread_getschedparam(pthread_self(), &pol, &got);
        printf("# main policy=%d (SCHED_RR=%d) priority=%d pulse_priority=%d\n", pol, SCHED_RR, got.sched_priority, PULSE_PRIO);
    }

    g_chid = ChannelCreate(_NTO_CHF_PRIVATE);
    g_coid = ConnectAttach(0, 0, g_chid, _NTO_SIDE_CHANNEL, 0);
    clockid_t cid;
    clock_getcpuclockid(0, &cid);

    int n_ns1 = full ? 300 : 20, n_ns10 = full ? 100 : 5, n_pulse = full ? 40 : 4, n_ovh = full ? 1000 : 200;
    test_overhead(CLOCK_MONOTONIC, "harness_overhead_mono_clock_pair_ns", n_ovh);
    test_overhead(cid, "harness_overhead_cpu_clock_pair_ns", n_ovh);
    test_nanosleep("nanosleep_1000us", 1000000LL, n_ns1);
    test_nanosleep("nanosleep_10000us", 10000000LL, n_ns10);
    const int64_t mono_iv[] = { 1000000LL, 2500000LL, 5000000LL, 10000000LL, 25000000LL, 50000000LL };
    for (unsigned i = 0; i < sizeof mono_iv / sizeof mono_iv[0]; i++) {
        test_mono_pulse(mono_iv[i], n_pulse);
    }
    if (busy) {
        const int64_t cpu_b[] = { 2500000LL, 5000000LL, 10000000LL, 25000000LL, 50000000LL };
        for (unsigned i = 0; i < sizeof cpu_b / sizeof cpu_b[0]; i++) {
            test_cpu_pulse(cid, cpu_b[i], n_pulse);
        }
    } else {
        printf("# cpu_pulse: NOT_APPLICABLE in idle mode (a sleeping process accumulates no CPU time; such a timer would never fire)\n");
    }

    g_run = 0;
    if (have_spinner) {
        pthread_join(th, NULL);
    }
    iso_now(ts, sizeof ts);
    printf("# end_realtime=%s end_mono_ns=%lld aborted=%d\n", ts, (long long)now_ns(CLOCK_MONOTONIC), g_aborted);
    printf("# EXIT_STATUS=%d\n", g_aborted ? 3 : 0);
    return g_aborted ? 3 : 0;
}
