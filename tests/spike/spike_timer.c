/* Spike B: a CPU-time timer on ANOTHER process's clock, delivering a pulse to us.
 *
 * Usage: spike_timer <pid> [--trials N] [--budget-ms B] [--prio P]
 *   B1 timer_create(target process CPU clock, SIGEV_PULSE -> own channel)
 *   B2 budget pulse arrives within a 5 s watchdog in N/N trials (relative arming); PASS needs N >= 20
 *      (docs/GATE.md says 20/20; logic in spike_criteria.h, host-tested)
 *   B3 second timer_create on the same clock -> EAGAIN (documented one-timer rule)
 *   B4 timer_delete then timer_create again succeeds
 *   B5 a disarmed timer delivers no pulse while the target burns >= 2x budget
 *   B6 overshoot distribution, relative vs TIMER_ABSTIME arming (recorded, not pass/fail)
 *
 * Target: `spike_hog --threads 1 --seconds 120`.
 * STATUS: written against QNX 8.0 docs. NOT YET COMPILED OR RUN on QNX.
 */
#include <sched.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/neutrino.h>

#include "spike_common.h"
#include "spike_criteria.h"

#define CODE_BUDGET   (_PULSE_CODE_MINAVAIL + 1)
#define CODE_WATCHDOG (_PULSE_CODE_MINAVAIL + 2)
#define MAX_TRIALS    1000
#define WATCHDOG_NS   (5 * NS_PER_S)

struct ctx {
    int chid;
    int coid;
    int prio;
    timer_t wd;
};

static int make_pulse_timer(const struct ctx *c, clockid_t clk, int code, timer_t *out)
{
    struct sigevent ev;
    SIGEV_PULSE_INIT(&ev, c->coid, c->prio, code, 0);
    return timer_create(clk, &ev, out); /* -1 + errno on failure */
}

static int arm(timer_t t, int64_t ns, int flags)
{
    struct itimerspec it;
    memset(&it, 0, sizeof it);
    it.it_value = sp_ns_ts(ns); /* ns == 0 disarms */
    return timer_settime(t, flags, &it, NULL);
}

/* Wait for CODE_BUDGET or a *current* watchdog expiry. Returns the pulse code, or -1.
 * A watchdog pulse dequeued before this wait's deadline is stale and ignored. */
static int wait_pulse(const struct ctx *c, int64_t timeout_ns, int64_t *rx_mono)
{
    int64_t deadline = sp_clock_ns(CLOCK_MONOTONIC) + timeout_ns;
    if (arm(c->wd, timeout_ns, 0) != 0) {
        return -1;
    }
    for (;;) {
        struct _pulse p;
        if (MsgReceivePulse(c->chid, &p, sizeof p, NULL) == -1) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        *rx_mono = sp_clock_ns(CLOCK_MONOTONIC);
        if (p.code == CODE_BUDGET) {
            (void)arm(c->wd, 0, 0);
            return CODE_BUDGET;
        }
        if (p.code == CODE_WATCHDOG && *rx_mono >= deadline) {
            return CODE_WATCHDOG;
        }
    }
}

static int cmp_i64(const void *a, const void *b)
{
    int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

static void report_dist(const char *mode, int64_t *v, int n)
{
    if (n == 0) {
        SP_INFO("B6", "mode=%s no samples", mode);
        return;
    }
    qsort(v, (size_t)n, sizeof v[0], cmp_i64);
    SP_INFO("B6", "mode=%s n=%d overshoot_ns min=%lld p50=%lld p99=%lld max=%lld", mode, n,
            (long long)v[0], (long long)v[n / 2], (long long)v[(n * 99) / 100], (long long)v[n - 1]);
}

/* Returns the number of trials whose pulse arrived; fills overshoot[]. */
static int run_trials(const struct ctx *c, clockid_t cid, timer_t bt, int abstime, int trials,
                      int64_t budget_ns, int64_t *overshoot, int *n_out)
{
    const char *mode = abstime ? "abs" : "rel";
    int got = 0;
    *n_out = 0;
    for (int t = 0; t < trials; t++) {
        int64_t cpu_arm = sp_clock_ns(cid);
        int64_t mono_arm = sp_clock_ns(CLOCK_MONOTONIC);
        if (cpu_arm < 0) {
            printf("target clock unreadable at trial %d errno=%d (%s)\n", t, errno, strerror(errno));
            return got;
        }
        int64_t target = cpu_arm + budget_ns;
        int rc = abstime ? arm(bt, target, TIMER_ABSTIME) : arm(bt, budget_ns, 0);
        if (rc != 0) {
            printf("timer_settime(%s) failed errno=%d (%s)\n", mode, errno, strerror(errno));
            return got;
        }
        int64_t mono_rx = 0;
        int code = wait_pulse(c, WATCHDOG_NS, &mono_rx);
        int64_t cpu_rx = sp_clock_ns(cid);
        if (code != CODE_BUDGET) {
            (void)arm(bt, 0, 0);
            printf("CSV,spike_timer,%s,%d,%lld,%lld,-1,-1,%lld,-1,timeout\n", mode, t,
                   (long long)budget_ns, (long long)cpu_arm, (long long)mono_arm);
            continue;
        }
        got++;
        overshoot[(*n_out)++] = cpu_rx - target;
        printf("CSV,spike_timer,%s,%d,%lld,%lld,%lld,%lld,%lld,%lld,ok\n", mode, t, (long long)budget_ns,
               (long long)cpu_arm, (long long)cpu_rx, (long long)(cpu_rx - target), (long long)mono_arm,
               (long long)mono_rx);
        sp_sleep_ns(10000000LL);
    }
    return got;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s <pid> [--trials N] [--budget-ms B] [--prio P]\n", argv[0]);
        return 2;
    }
    pid_t pid = (pid_t)atoi(argv[1]);
    int trials = 20, budget_ms = 20, want_prio = -1;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--trials") == 0 && i + 1 < argc) {
            trials = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--budget-ms") == 0 && i + 1 < argc) {
            budget_ms = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            want_prio = atoi(argv[++i]);
        } else {
            fprintf(stderr, "unknown argument: %s\n", argv[i]);
            return 2;
        }
    }
    if (pid <= 0 || trials < 1 || trials > MAX_TRIALS || budget_ms < 1) {
        fprintf(stderr, "invalid arguments\n");
        return 2;
    }
    const int64_t budget_ns = (int64_t)budget_ms * 1000000LL;
    sp_print_env("spike_timer");

    struct ctx c;
    struct sched_param sp;
    if (want_prio > 0) {
        memset(&sp, 0, sizeof sp);
        sp.sched_priority = want_prio;
        if (SchedSet(0, 0, SCHED_FIFO, &sp) == -1) {
            printf("SchedSet(self, FIFO %d) failed errno=%d (%s)\n", want_prio, errno, strerror(errno));
            return 1;
        }
    }
    int policy = SchedGet(0, 0, &sp);
    c.prio = policy == -1 ? 10 : sp.sched_priority;
    printf("ENV,self_policy,%d\nENV,self_prio,%d\n", policy, c.prio);

    c.chid = ChannelCreate(_NTO_CHF_PRIVATE);
    if (c.chid == -1) {
        printf("ChannelCreate failed errno=%d (%s)\n", errno, strerror(errno));
        return 1;
    }
    c.coid = ConnectAttach(0, 0, c.chid, _NTO_SIDE_CHANNEL, _NTO_COF_CLOEXEC);
    if (c.coid == -1) {
        printf("ConnectAttach failed errno=%d (%s)\n", errno, strerror(errno));
        return 1;
    }
    if (make_pulse_timer(&c, CLOCK_MONOTONIC, CODE_WATCHDOG, &c.wd) != 0) {
        printf("watchdog timer_create failed errno=%d (%s)\n", errno, strerror(errno));
        return 1;
    }

    clockid_t cid;
    int crc = clock_getcpuclockid(pid, &cid);
    if (crc != 0) {
        printf("clock_getcpuclockid(%d) rc=%d errno=%d (%s)\n", (int)pid, crc, errno, strerror(errno));
        return 1;
    }

    /* B1 */
    timer_t bt;
    int b1 = make_pulse_timer(&c, cid, CODE_BUDGET, &bt);
    int b1_err = errno;
    SP_RESULT("B1", b1 == 0, "timer_create(cpu clock of pid %d) rc=%d errno=%d (%s)", (int)pid, b1,
              b1 == 0 ? 0 : b1_err, b1 == 0 ? "none" : strerror(b1_err));
    if (b1 != 0) {
        return 1;
    }

    /* B2 + B6 */
    static int64_t over_rel[MAX_TRIALS], over_abs[MAX_TRIALS];
    int n_rel = 0, n_abs = 0;
    printf("CSV,spike_timer,mode,trial,budget_ns,cpu_arm_ns,cpu_rx_ns,overshoot_ns,mono_arm_ns,mono_rx_ns,status\n");
    int got_rel = run_trials(&c, cid, bt, 0, trials, budget_ns, over_rel, &n_rel);
    SP_RESULT("B2", sp_b2_all_arrived(got_rel, trials),
              "relative arming: %d/%d pulses within %lld ns watchdog (PASS needs all of >= %d trials)", got_rel,
              trials, (long long)WATCHDOG_NS, SP_B2_MIN_TRIALS);
    int got_abs = run_trials(&c, cid, bt, 1, trials, budget_ns, over_abs, &n_abs);
    SP_INFO("B2abs", "TIMER_ABSTIME arming: %d/%d pulses", got_abs, trials);
    report_dist("rel", over_rel, n_rel);
    report_dist("abs", over_abs, n_abs);

    /* B3 */
    timer_t dup;
    int b3 = make_pulse_timer(&c, cid, CODE_BUDGET, &dup);
    int b3_err = errno;
    SP_RESULT("B3", b3 == -1 && b3_err == EAGAIN, "second timer_create on same clock rc=%d errno=%d (%s)", b3,
              b3 == -1 ? b3_err : 0, b3 == -1 ? strerror(b3_err) : "none - one-timer rule NOT observed");
    if (b3 == 0) {
        (void)timer_delete(dup);
    }

    /* B4 */
    int del = timer_delete(bt);
    int b4 = make_pulse_timer(&c, cid, CODE_BUDGET, &bt);
    int b4_err = errno;
    SP_RESULT("B4", del == 0 && b4 == 0, "timer_delete rc=%d, re-create rc=%d errno=%d", del, b4,
              b4 == 0 ? 0 : b4_err);
    if (b4 != 0) {
        return 1;
    }

    /* B5: arm, disarm immediately, then let the target burn >= 2x budget. */
    int64_t burn_ns = budget_ns * 4 > 200000000LL ? budget_ns * 4 : 200000000LL;
    int64_t cpu0 = sp_clock_ns(cid);
    int a = arm(bt, budget_ns, 0);
    int d = arm(bt, 0, 0);
    int64_t mono_rx = 0;
    int code = wait_pulse(&c, burn_ns, &mono_rx);
    int64_t cpu1 = sp_clock_ns(cid);
    int burned_enough = cpu0 >= 0 && cpu1 >= 0 && (cpu1 - cpu0) >= 2 * budget_ns;
    if (!burned_enough) {
        SP_INFO("B5", "inconclusive: target burned %lld ns < 2x budget", (long long)(cpu1 - cpu0));
    } else {
        SP_RESULT("B5", a == 0 && d == 0 && code == CODE_WATCHDOG,
                  "disarmed timer: arm=%d disarm=%d pulse=%s target_burn_ns=%lld", a, d,
                  code == CODE_BUDGET ? "BUDGET (unexpected)" : "none", (long long)(cpu1 - cpu0));
    }

    (void)timer_delete(bt);
    (void)timer_delete(c.wd);
    return 0;
}
