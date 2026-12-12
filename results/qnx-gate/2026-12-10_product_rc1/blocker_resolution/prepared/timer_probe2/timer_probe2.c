/* timer_probe2.c - TimeFence-free timer probes 1-3 of the blocker-resolution mission.  PREPARED, NOT EXECUTED.
 *
 * Probe 1  --probe cpu-xproc   a timer on ANOTHER process's CPU-time clock (a spinner child), exactly the arrangement the
 *                              governor uses (timer_create(clock_getcpuclockid(pid), SIGEV_PULSE), relative arming, one-shot).
 *                              Needs --load spin (a sleeping process never reaches a CPU budget: by construction).
 * Probe 2a --probe mono        CLOCK_MONOTONIC absolute one-shot timers, default configuration.
 * Probe 2b --probe mono-hrt    the same with the documented high-resolution configuration (TIMER_TOLERANCE set on the inactive
 *                              timer first, then armed). Needs --allow-hrt, the flag that stands for a separate user approval.
 *                              Never applied to CPU-time timers: timer_settime(TIMER_TOLERANCE) on them is EINVAL by the docs.
 * Probe 3                      is not a separate mode: it is --spinner-cpu N / --receiver-cpu M on a guest that has 2 vCPUs
 *                              (the 2 x 2 matrix plus idle is driven by run_probe3_matrix.sh).
 *
 * It contains no TimeFence code, never opens /dev/timefence and never starts a daemon.  It touches only threads and one child
 * process that it creates itself.
 *
 * Clock domains are kept apart in the raw output (identical fields to the earlier timer_diag so the same analysis applies):
 *   S <test> <idx> <requested_ns> <target_mono_ns> <receipt_mono_ns> <mono_elapsed_ns> <cpu_elapsed_ns> <status>
 *   D <test> n= min= p50= p95= p99= max= missed=
 *   target_mono: scheduled expiry on CLOCK_MONOTONIC (absolute for the monotonic probes, nominal arm time + budget for CPU)
 *   receipt_mono: CLOCK_MONOTONIC read right after MsgReceivePulse returned;  cpu_elapsed: spinner CPU-clock advance (Probe 1)
 * Finite lifetime: alarm(limit), a monotonic deadline in every loop and in the spinners; a missed pulse ends that series.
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
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "p2_core.h"

#define PULSE_CODE (_PULSE_CODE_MINAVAIL + 1)
#define PULSE_PRIO 20
#define SPIN_PRIO 5
#define WAKER_PRIO 6
#define N_PER_SERIES 40

static p2_cfg_t g_cfg;
static volatile int g_run = 1;
static int64_t g_deadline;
static int g_aborted;
static int g_chid, g_coid;

static int64_t now_ns(clockid_t c)
{
    struct timespec t;
    clock_gettime(c, &t);
    return (int64_t)t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void to_ts(int64_t ns, struct timespec *ts)
{
    ts->tv_sec = (time_t)(ns / 1000000000LL);
    ts->tv_nsec = (long)(ns % 1000000000LL);
}

static int pin_self(int cpu)
{
    if (cpu < 0) {
        return 0;
    }
    int ncpu = (int)sysconf(_SC_NPROCESSORS_ONLN);
    uint32_t m = p2_runmask(cpu, ncpu);
    if (m == 0) {
        return EINVAL;
    }
    uint64_t mask = m;
    return ThreadCtl_r(_NTO_TCTL_RUNMASK, (void *)(uintptr_t)mask); /* returns EOK or an errno value */
}

static int set_self_prio(int prio)
{
    struct sched_param sp;
    memset(&sp, 0, sizeof sp);
    sp.sched_priority = prio;
    return pthread_setschedparam(pthread_self(), SCHED_RR, &sp);
}

static int past_deadline(void)
{
    if (now_ns(CLOCK_MONOTONIC) > g_deadline) {
        if (!g_aborted) {
            printf("# ABORT_DEADLINE reached: remaining series are skipped\n");
        }
        g_aborted = 1;
    }
    return g_aborted;
}

static void spin_loop(void)
{
    volatile unsigned long x = 0;
    unsigned long n = 0;
    while (g_run) {
        x++;
        if ((++n & 0x3FFFFFUL) == 0 && now_ns(CLOCK_MONOTONIC) > g_deadline) {
            break;
        }
    }
}

static void *spin_thread(void *a)
{
    (void)a;
    int rc = pin_self(g_cfg.spinner_cpu);
    printf("# spinner_thread_pin cpu=%d rc=%d\n", g_cfg.spinner_cpu, rc);
    spin_loop();
    return NULL;
}

static void *waker_thread(void *a)
{
    (void)a;
    pin_self(g_cfg.spinner_cpu); /* same CPU as the spinner (or unpinned): the waker is part of the busy condition */
    while (g_run && now_ns(CLOCK_MONOTONIC) < g_deadline) {
        struct timespec s = { 0, 1000000L };
        nanosleep(&s, NULL);
    }
    return NULL;
}

/* 0 = pulse received, -1 = timeout or other error */
static int recv_pulse(int64_t timeout_ns)
{
    struct _pulse p;
    uint64_t to = (uint64_t)timeout_ns;
    TimerTimeout(CLOCK_MONOTONIC, _NTO_TIMEOUT_RECEIVE, NULL, &to, NULL);
    if (MsgReceivePulse(g_chid, &p, sizeof p, NULL) != 0) {
        return -1;
    }
    return p.code == PULSE_CODE ? 0 : -1;
}

static void drain_pulses(void)
{
    for (int i = 0; i < 100 && recv_pulse(2000000LL) == 0; i++) {
    }
}

static void summarize(const char *name, int64_t *v, int n, int missed)
{
    if (n <= 0 || p2_sort(v, n) != 0) {
        printf("D %s n=0 missed=%d\n", name, missed);
        return;
    }
    printf("D %s n=%d min=%lld p50=%lld p95=%lld p99=%lld max=%lld missed=%d\n", name, n, (long long)v[0], (long long)p2_pct(v, n, 50),
           (long long)p2_pct(v, n, 95), (long long)p2_pct(v, n, 99), (long long)v[n - 1], missed);
}

/* Probe 2a / 2b: absolute CLOCK_MONOTONIC one-shot timers. */
static void series_mono(int64_t interval_ns, int hrt)
{
    static int64_t lat[P2_MAX_SAMPLES];
    char name[64];
    snprintf(name, sizeof name, "%s_%lldus", hrt ? "mono_hrt_pulse" : "mono_pulse", (long long)(interval_ns / 1000));
    struct sigevent ev;
    timer_t t;
    SIGEV_PULSE_INIT(&ev, g_coid, PULSE_PRIO, PULSE_CODE, 0);
    if (timer_create(CLOCK_MONOTONIC, &ev, &t) != 0) {
        printf("# %s timer_create failed errno=%d\n", name, errno);
        return;
    }
    if (hrt) {
        struct itimerspec tol;
        memset(&tol, 0, sizeof tol);
        tol.it_value.tv_nsec = 1; /* tolerance 1 ns, between 0 and the tick: requests a high-resolution timer */
        errno = 0;
        int rc = timer_settime(t, TIMER_TOLERANCE, &tol, NULL);
        printf("# %s TIMER_TOLERANCE rc=%d errno=%d\n", name, rc, rc == 0 ? 0 : errno);
        if (rc != 0) {
            printf("# %s HRT_NOT_AVAILABLE: series skipped, nothing was changed\n", name);
            timer_delete(t);
            return;
        }
    }
    int k = 0, missed = 0;
    for (int i = 0; i < N_PER_SERIES && !past_deadline(); i++) {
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
            printf("S %s %d %lld %lld %lld %lld -1 MISSED\n", name, i, (long long)interval_ns, (long long)target, (long long)rx, (long long)(rx - t0));
            memset(&it, 0, sizeof it);
            timer_settime(t, 0, &it, NULL);
            break;
        }
        int ov = timer_getoverrun(t);
        printf("S %s %d %lld %lld %lld %lld -1 OK%s%d\n", name, i, (long long)interval_ns, (long long)target, (long long)rx, (long long)(rx - t0),
               ov > 0 ? "_OVERRUN=" : "_", ov > 0 ? ov : 0);
        lat[k++] = p2_lateness(rx, target);
    }
    timer_delete(t);
    drain_pulses();
    char nm[160];
    snprintf(nm, sizeof nm, "%s_lateness_receipt_minus_target", name);
    summarize(nm, lat, k, missed);
}

/* Probe 1: timer on the CPU-time clock of another process (the spinner child), relative one-shot, as the governor arms it. */
static void series_cpu_xproc(clockid_t cid, int64_t budget_ns)
{
    static int64_t ov[P2_MAX_SAMPLES];
    char name[64];
    snprintf(name, sizeof name, "cpu_xproc_pulse_%lldus", (long long)(budget_ns / 1000));
    struct sigevent evt;
    timer_t t;
    SIGEV_PULSE_INIT(&evt, g_coid, PULSE_PRIO, PULSE_CODE, 0);
    if (timer_create(cid, &evt, &t) != 0) {
        printf("# %s timer_create failed errno=%d\n", name, errno);
        return;
    }
    int k = 0, missed = 0;
    for (int i = 0; i < N_PER_SERIES && !past_deadline(); i++) {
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
            printf("S %s %d %lld %lld %lld %lld %lld MISSED\n", name, i, (long long)budget_ns, (long long)(m0 + budget_ns), (long long)m1, (long long)(m1 - m0), (long long)(c1 - c0));
            memset(&it, 0, sizeof it);
            timer_settime(t, 0, &it, NULL);
            break;
        }
        printf("S %s %d %lld %lld %lld %lld %lld OK\n", name, i, (long long)budget_ns, (long long)(m0 + budget_ns), (long long)m1, (long long)(m1 - m0), (long long)(c1 - c0));
        ov[k++] = p2_cpu_overshoot(c0, c1, budget_ns);
    }
    timer_delete(t);
    drain_pulses();
    char nm[160];
    snprintf(nm, sizeof nm, "%s_cpu_overshoot_spinner_cpu_minus_budget", name);
    summarize(nm, ov, k, missed);
}

int main(int argc, char **argv)
{
    char err[160];
    if (p2_parse(argc, argv, &g_cfg, err, sizeof err) != 0) {
        fprintf(stderr, "timer_probe2: %s\n", err);
        fprintf(stderr, "usage: timer_probe2 --probe cpu-xproc|mono|mono-hrt --label L [--load idle|spin] [--spinner-cpu N] [--receiver-cpu M]\n"
                        "                    [--exits] [--allow-hrt] [--limit 20..600]\n");
        return 2;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm((unsigned)g_cfg.limit_s);
    int64_t start = now_ns(CLOCK_MONOTONIC);
    g_deadline = start + (int64_t)(g_cfg.limit_s - 8) * 1000000000LL;

    if (set_self_prio(PULSE_PRIO) != 0) {
        fprintf(stderr, "cannot set main thread SCHED_RR %d: refusing to run\n", PULSE_PRIO);
        return 2;
    }
    int ncpu = (int)sysconf(_SC_NPROCESSORS_ONLN);
    if ((g_cfg.receiver_cpu >= ncpu) || (g_cfg.spinner_cpu >= ncpu)) {
        fprintf(stderr, "requested CPU number is not online (ncpu=%d): refusing to run\n", ncpu);
        return 2;
    }
    int prc = pin_self(g_cfg.receiver_cpu);
    if (prc != 0) {
        fprintf(stderr, "cannot pin the receiver to CPU %d (rc=%d): refusing to run a different configuration\n", g_cfg.receiver_cpu, prc);
        return 2;
    }
    struct timespec res;
    clock_getres(CLOCK_MONOTONIC, &res);
    struct _clockperiod cp;
    memset(&cp, 0, sizeof cp);
    int cprc = ClockPeriod(CLOCK_REALTIME, NULL, &cp, 0);
    printf("# tool=timer_probe2 version=1\n");
    printf("# label=%s probe=%d load=%d spinner_cpu=%d receiver_cpu=%d exits=%d allow_hrt=%d limit_s=%d pid=%d ncpu_online=%d\n", g_cfg.label,
           (int)g_cfg.probe, (int)g_cfg.load, g_cfg.spinner_cpu, g_cfg.receiver_cpu, g_cfg.exits, g_cfg.allow_hrt, g_cfg.limit_s, (int)getpid(), ncpu);
    printf("# clock_getres_monotonic_ns=%ld ClockPeriod_rc=%d ClockPeriod_nsec=%u receiver_pin_rc=%d start_mono_ns=%lld\n", res.tv_nsec, cprc,
           (unsigned)cp.nsec, prc, (long long)start);

    g_chid = ChannelCreate(_NTO_CHF_PRIVATE);
    g_coid = ConnectAttach(0, 0, g_chid, _NTO_SIDE_CHANNEL, 0);

    pid_t child = -1;
    clockid_t child_cid = 0;
    pthread_t th_spin, th_wake;
    int have_spin = 0, have_wake = 0;
    if (g_cfg.probe == P2_CPU_XPROC) {
        fflush(stdout);
        child = fork(); /* single-threaded here: safe */
        if (child < 0) {
            fprintf(stderr, "fork failed\n");
            return 2;
        }
        if (child == 0) {
            alarm((unsigned)g_cfg.limit_s);
            struct sched_param sp;
            memset(&sp, 0, sizeof sp);
            sp.sched_priority = SPIN_PRIO;
            if (pthread_setschedparam(pthread_self(), SCHED_RR, &sp) != 0 || pin_self(g_cfg.spinner_cpu) != 0) {
                _exit(3);
            }
            spin_loop();
            _exit(0);
        }
        if (clock_getcpuclockid(child, &child_cid) != 0) {
            printf("# clock_getcpuclockid(child) failed errno=%d\n", errno);
            kill(child, SIGKILL);
            waitpid(child, NULL, 0);
            return 3;
        }
        printf("# spinner_child pid=%d cpu_clock_id=%d\n", (int)child, (int)child_cid);
    } else if (g_cfg.load == P2_LOAD_SPIN) {
        pthread_attr_t at;
        struct sched_param lo;
        memset(&lo, 0, sizeof lo);
        lo.sched_priority = SPIN_PRIO;
        pthread_attr_init(&at);
        pthread_attr_setinheritsched(&at, PTHREAD_EXPLICIT_SCHED);
        pthread_attr_setschedpolicy(&at, SCHED_RR);
        pthread_attr_setschedparam(&at, &lo);
        if (pthread_create(&th_spin, &at, spin_thread, NULL) != 0) {
            fprintf(stderr, "cannot create spinner thread\n");
            return 2;
        }
        have_spin = 1;
    }
    if (g_cfg.exits) {
        pthread_attr_t at;
        struct sched_param w;
        memset(&w, 0, sizeof w);
        w.sched_priority = WAKER_PRIO;
        pthread_attr_init(&at);
        pthread_attr_setinheritsched(&at, PTHREAD_EXPLICIT_SCHED);
        pthread_attr_setschedpolicy(&at, SCHED_RR);
        pthread_attr_setschedparam(&at, &w);
        if (pthread_create(&th_wake, &at, waker_thread, NULL) == 0) {
            have_wake = 1;
        }
    }
    {
        struct timespec s = { 0, 200000000L }; /* let the load start before the first sample */
        nanosleep(&s, NULL);
    }

    if (g_cfg.probe == P2_CPU_XPROC) {
        const int64_t budgets[] = { 2500000LL, 5000000LL, 10000000LL, 25000000LL };
        for (unsigned i = 0; i < sizeof budgets / sizeof budgets[0]; i++) {
            series_cpu_xproc(child_cid, budgets[i]);
        }
    } else {
        const int64_t iv[] = { 1000000LL, 2500000LL, 5000000LL, 10000000LL };
        for (unsigned i = 0; i < sizeof iv / sizeof iv[0]; i++) {
            series_mono(iv[i], g_cfg.probe == P2_MONO_HRT);
        }
    }

    g_run = 0;
    if (have_spin) {
        pthread_join(th_spin, NULL);
    }
    if (have_wake) {
        pthread_join(th_wake, NULL);
    }
    if (child > 0) {
        kill(child, SIGKILL);
        waitpid(child, NULL, 0);
    }
    printf("# end_mono_ns=%lld aborted=%d\n# EXIT_STATUS=%d\n", (long long)now_ns(CLOCK_MONOTONIC), g_aborted, g_aborted ? 3 : 0);
    return g_aborted ? 3 : 0;
}
