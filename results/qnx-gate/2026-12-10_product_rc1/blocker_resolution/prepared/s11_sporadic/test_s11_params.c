/* Host test for s11_params.h (pure logic only; says nothing about QNX behaviour). Contains no S11 acceptance criterion. */
#include <stdio.h>

#include "s11_params.h"

static int g_checks, g_fail;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        g_checks++;                                                                                \
        if (!(c)) {                                                                                \
            g_fail++;                                                                              \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
        }                                                                                          \
    } while (0)

static int run(const char *line, s11_cfg_t *c, char *err)
{
    static char buf[512];
    char *argv[40];
    int argc = 0;
    snprintf(buf, sizeof buf, "s11_apply %s", line);
    for (char *t = strtok(buf, " "); t != NULL && argc < 39; t = strtok(NULL, " ")) {
        argv[argc++] = t;
    }
    argv[argc] = NULL;
    err[0] = '\0';
    return s11_parse(argc, argv, c, err, 160);
}

static int mk(int pm, int64_t per, int np, int lp, int mr, s11_params_t *o)
{
    char err[160];
    return s11_make(pm, per, np, lp, mr, o, err, sizeof err);
}

int main(void)
{
    s11_params_t p;
    char err[160];
    s11_cfg_t c;

    /* the one configuration the plan names: 25 % of 10 ms, hog priority 30 */
    CHECK(mk(250, 10000000LL, 30, 1, 4, &p) == 0);
    CHECK(p.budget_ns == 2500000LL && p.period_ns == 10000000LL && p.normal_prio == 30 && p.low_prio == 1 && p.max_repl == 4);
    /* the documented constraints */
    CHECK(mk(1000, 10000000LL, 30, 1, 4, &p) != 0);   /* budget == period: init_budget must be SMALLER than the period */
    CHECK(mk(999, 10000000LL, 30, 1, 4, &p) == 0 && p.budget_ns == 9990000LL);
    CHECK(mk(0, 10000000LL, 30, 1, 4, &p) != 0);
    CHECK(mk(1, 10000000LL, 30, 1, 4, &p) == 0 && p.budget_ns == 10000LL);
    CHECK(mk(-5, 10000000LL, 30, 1, 4, &p) != 0);
    CHECK(mk(250, 30, 30, 1, 4, &p) != 0);             /* period far below a tick */
    CHECK(mk(250, 999999LL, 30, 1, 4, &p) != 0);
    CHECK(mk(250, 1000000LL, 30, 1, 4, &p) == 0 && p.budget_ns == 250000LL);
    CHECK(mk(250, 1000000000LL, 30, 1, 4, &p) == 0 && p.budget_ns == 250000000LL);
    CHECK(mk(250, 1000000001LL, 30, 1, 4, &p) != 0);
    CHECK(mk(250, 1000001LL, 30, 1, 4, &p) != 0);      /* 250 * 1000001 / 1000 is not whole: refuse rather than round the budget */
    CHECK(mk(250, 10000000LL, 30, 30, 4, &p) != 0);    /* sched_priority must be HIGHER than sched_ss_low_priority */
    CHECK(mk(250, 10000000LL, 30, 31, 4, &p) != 0);
    CHECK(mk(250, 10000000LL, 30, 29, 4, &p) == 0);
    CHECK(mk(250, 10000000LL, 30, 0, 4, &p) != 0);     /* priority 0 is the idle thread's */
    CHECK(mk(250, 10000000LL, 1, 1, 4, &p) != 0);
    CHECK(mk(250, 10000000LL, 2, 1, 4, &p) == 0);
    CHECK(mk(250, 10000000LL, 63, 1, 4, &p) == 0);
    CHECK(mk(250, 10000000LL, 64, 1, 4, &p) != 0);     /* above the unprivileged maximum: never requested */
    CHECK(mk(250, 10000000LL, 30, 1, 0, &p) != 0);
    CHECK(mk(250, 10000000LL, 30, 1, 1, &p) == 0);
    CHECK(mk(250, 10000000LL, 30, 1, S11_REPL_MAX_USED, &p) == 0);
    CHECK(mk(250, 10000000LL, 30, 1, S11_REPL_MAX_USED + 1, &p) != 0);
    CHECK(mk(250, 10000000LL, 30, 1, 65535, &p) != 0); /* SS_REPL_MAX itself: "must be smaller than" */
    /* a failed make leaves the output untouched */
    {
        s11_params_t q;
        memset(&q, 0x5a, sizeof q);
        CHECK(mk(1000, 10000000LL, 30, 1, 4, &q) != 0);
        CHECK(q.budget_ns == 0x5a5a5a5a5a5a5a5aLL);
    }
    /* seconds / nanoseconds split */
    {
        int64_t s;
        long n;
        s11_ns_split(2500000LL, &s, &n);
        CHECK(s == 0 && n == 2500000L);
        s11_ns_split(1000000000LL, &s, &n);
        CHECK(s == 1 && n == 0);
        s11_ns_split(1999999999LL, &s, &n);
        CHECK(s == 1 && n == 999999999L);
    }

    /* argument parsing: defaults and dry-run default */
    CHECK(run("--pid 123", &c, err) == 0);
    CHECK(c.pid == 123 && c.mode == S11_DRY && c.permille == 250 && c.period_ms == 10 && c.normal_prio == 30 && c.low_prio == 1 && c.max_repl == 4);
    CHECK(run("--pid 5 --apply", &c, err) == 0 && c.mode == S11_APPLY);
    CHECK(run("--pid 5 --revert-rr 30", &c, err) == 0 && c.mode == S11_REVERT && c.revert_prio == 30);
    CHECK(run("--pid 5 --budget-permille 100 --period-ms 20 --normal-prio 40 --low-prio 2 --max-repl 8 --apply", &c, err) == 0);
    CHECK(c.permille == 100 && c.period_ms == 20 && c.normal_prio == 40 && c.low_prio == 2 && c.max_repl == 8);
    /* refusals */
    CHECK(run("", &c, err) != 0 && strstr(err, "--pid") != NULL);
    CHECK(run("--apply", &c, err) != 0);
    CHECK(run("--pid 1", &c, err) != 0);                /* never the process manager */
    CHECK(run("--pid 0", &c, err) != 0);
    CHECK(run("--pid -3", &c, err) != 0);
    CHECK(run("--pid 2", &c, err) == 0);
    CHECK(run("--pid 12x", &c, err) != 0);
    CHECK(run("--pid", &c, err) != 0);
    CHECK(run("--pid 5 --pid 6", &c, err) != 0);
    CHECK(run("--pid 5 --budget-permille 1000", &c, err) != 0);
    CHECK(run("--pid 5 --budget-permille 0", &c, err) != 0);
    CHECK(run("--pid 5 --budget-permille 999", &c, err) == 0);
    CHECK(run("--pid 5 --budget-permille 1", &c, err) == 0);
    CHECK(run("--pid 5 --budget-permille 100 --budget-permille 200", &c, err) != 0);
    CHECK(run("--pid 5 --period-ms 0", &c, err) != 0);
    CHECK(run("--pid 5 --period-ms 1001", &c, err) != 0);
    CHECK(run("--pid 5 --period-ms 1000", &c, err) == 0);
    CHECK(run("--pid 5 --period-ms 1", &c, err) == 0);
    CHECK(run("--pid 5 --period-ms 5 --period-ms 6", &c, err) != 0);
    CHECK(run("--pid 5 --normal-prio 1", &c, err) != 0);
    CHECK(run("--pid 5 --normal-prio 2", &c, err) == 0);
    CHECK(run("--pid 5 --normal-prio 63", &c, err) == 0);
    CHECK(run("--pid 5 --normal-prio 64", &c, err) != 0);
    CHECK(run("--pid 5 --normal-prio 30 --normal-prio 31", &c, err) != 0);
    CHECK(run("--pid 5 --low-prio 0", &c, err) != 0);
    CHECK(run("--pid 5 --low-prio 62", &c, err) == 0);
    CHECK(run("--pid 5 --low-prio 63", &c, err) != 0);
    CHECK(run("--pid 5 --low-prio 1 --low-prio 2", &c, err) != 0);
    CHECK(run("--pid 5 --max-repl 0", &c, err) != 0);
    CHECK(run("--pid 5 --max-repl 64", &c, err) == 0);
    CHECK(run("--pid 5 --max-repl 65", &c, err) != 0);
    CHECK(run("--pid 5 --max-repl 3 --max-repl 4", &c, err) != 0);
    CHECK(run("--pid 5 --apply --apply", &c, err) != 0);
    CHECK(run("--pid 5 --apply --revert-rr 30", &c, err) != 0);   /* either change the policy or put it back, never both */
    CHECK(run("--pid 5 --revert-rr 30 --apply", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 0", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 64", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 30 --revert-rr 31", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 30 --max-repl 4", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 30 --budget-permille 250", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 30 --period-ms 10", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 30 --normal-prio 30", &c, err) != 0);
    CHECK(run("--pid 5 --revert-rr 30 --low-prio 1", &c, err) != 0);
    CHECK(run("--pid 5 --bogus", &c, err) != 0);
    CHECK(run("--pid 5 --budget-permille", &c, err) != 0);
    {
        char *argv[] = { "s11_apply", "--pid", "", NULL };
        CHECK(s11_parse(3, argv, &c, err, 160) != 0);
        char *argv2[] = { "s11_apply", "--pid", "5", "--period-ms", "", NULL };
        CHECK(s11_parse(5, argv2, &c, err, 160) != 0);
    }

    printf("test_s11_params: %d checks, %d failed\n", g_checks, g_fail);
    return g_fail == 0 ? 0 : 1;
}
