/* s11_params.h - pure logic for the S11 SCHED_SPORADIC baseline arm (TEST_PLAN.md row S11, "proposed 2026-12-08, additive").
 *
 * What the plan says and nothing more: "the S1 workload with the hog's threads set to SCHED_SPORADIC (budget 25 % of 10 ms) instead of
 * TimeFence. Pass criteria to be frozen in writing by the user before the first run."  This file therefore contains NO acceptance
 * criterion and NO threshold: it only turns "25 % of 10 ms" into a sched_param that QNX accepts, and refuses everything the documentation
 * says QNX would refuse (sched_param page: sched_priority must be higher than sched_ss_low_priority; sched_ss_init_budget must be smaller
 * than sched_ss_repl_period; sched_ss_max_repl must be smaller than SS_REPL_MAX).
 *
 * Two values are NOT given by the plan and are declared defaults that the user must confirm before the first run:
 *   low priority   = 1    TimeFence's adaptive mode demotes to the lowest priority, so 1 keeps the two arms comparable
 *   max_repl       = 4    the POSIX minimum (_POSIX_SS_REPL_MAX = 4, SDP limits.h)
 * No QNX header is used: host-tested by test_s11_params.c; used unchanged by s11_apply.c.
 */
#ifndef S11_PARAMS_H
#define S11_PARAMS_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define S11_PERIOD_MIN_NS 1000000LL    /* 1 ms  = one clock tick on the validated guest */
#define S11_PERIOD_MAX_NS 1000000000LL /* 1 s */
#define S11_PRIO_MIN 1
#define S11_PRIO_MAX 63                /* the unprivileged maximum on QNX; the applier never asks for more */
#define S11_REPL_MAX_USED 64           /* this program's own bound; the platform bound SS_REPL_MAX is 65535 */
#define S11_DEFAULT_PERMILLE 250
#define S11_DEFAULT_PERIOD_MS 10
#define S11_DEFAULT_NORMAL_PRIO 30     /* tf_hog priority in the S1 scenario (TEST_PLAN.md) */
#define S11_DEFAULT_LOW_PRIO 1
#define S11_DEFAULT_MAX_REPL 4

typedef struct {
    int normal_prio;
    int low_prio;
    int max_repl;
    int64_t period_ns;
    int64_t budget_ns;
} s11_params_t;

typedef enum { S11_DRY = 0, S11_APPLY = 1, S11_REVERT = 2 } s11_mode_t;

typedef struct {
    int pid;
    int permille;
    int period_ms;
    int normal_prio;
    int low_prio;
    int max_repl;
    s11_mode_t mode;
    int revert_prio;
} s11_cfg_t;

static inline int s11_make(int permille, int64_t period_ns, int normal_prio, int low_prio, int max_repl, s11_params_t *o, char *err, size_t en)
{
    if (permille < 1 || permille > 999) {
        snprintf(err, en, "budget permille must be 1..999 (the budget must be smaller than the period)");
        return 1;
    }
    if (period_ns < S11_PERIOD_MIN_NS || period_ns > S11_PERIOD_MAX_NS) {
        snprintf(err, en, "period must be 1 ms..1 s");
        return 1;
    }
    if (normal_prio < S11_PRIO_MIN + 1 || normal_prio > S11_PRIO_MAX) {
        snprintf(err, en, "normal priority must be %d..%d", S11_PRIO_MIN + 1, S11_PRIO_MAX);
        return 1;
    }
    if (low_prio < S11_PRIO_MIN || low_prio >= normal_prio) {
        snprintf(err, en, "low priority must be %d and below the normal priority", S11_PRIO_MIN);
        return 1;
    }
    if (max_repl < 1 || max_repl > S11_REPL_MAX_USED) {
        snprintf(err, en, "max replenishments must be 1..%d", S11_REPL_MAX_USED);
        return 1;
    }
    int64_t num = period_ns * (int64_t)permille;
    if (num % 1000 != 0) {
        snprintf(err, en, "period x permille is not a whole number of nanoseconds (the budget would be rounded)");
        return 1;
    }
    o->normal_prio = normal_prio;
    o->low_prio = low_prio;
    o->max_repl = max_repl;
    o->period_ns = period_ns;
    o->budget_ns = num / 1000;
    return 0;
}

static inline void s11_ns_split(int64_t ns, int64_t *sec, long *nsec)
{
    *sec = ns / 1000000000LL;
    *nsec = (long)(ns % 1000000000LL);
}

static inline int s11_parse_int(const char *s, int lo, int hi, int *out)
{
    if (s == NULL || *s == '\0') {
        return 0;
    }
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (*end != '\0' || v < lo || v > hi) {
        return 0;
    }
    *out = (int)v;
    return 1;
}

/* argv[0] skipped. Returns 0 or fills err. Every option at most once; unknown options rejected; --pid required (>= 2: never the
 * process manager, pid 1). Default mode is a dry run: nothing is changed unless --apply or --revert-rr is given. */
static inline int s11_parse(int argc, char **argv, s11_cfg_t *c, char *err, size_t en)
{
    int sp = 0, sb = 0, sd = 0, sn = 0, sl = 0, sm = 0, sa = 0, sr = 0;
    memset(c, 0, sizeof *c);
    c->permille = S11_DEFAULT_PERMILLE;
    c->period_ms = S11_DEFAULT_PERIOD_MS;
    c->normal_prio = S11_DEFAULT_NORMAL_PRIO;
    c->low_prio = S11_DEFAULT_LOW_PRIO;
    c->max_repl = S11_DEFAULT_MAX_REPL;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        const char *v = (i + 1 < argc) ? argv[i + 1] : NULL;
        if (strcmp(a, "--pid") == 0) {
            if (sp++ || !s11_parse_int(v, 2, 2147483647, &c->pid)) { snprintf(err, en, "--pid needs a value >= 2, given once"); return 1; }
            i++;
        } else if (strcmp(a, "--budget-permille") == 0) {
            if (sb++ || !s11_parse_int(v, 1, 999, &c->permille)) { snprintf(err, en, "--budget-permille needs 1..999, given once"); return 1; }
            i++;
        } else if (strcmp(a, "--period-ms") == 0) {
            if (sd++ || !s11_parse_int(v, 1, 1000, &c->period_ms)) { snprintf(err, en, "--period-ms needs 1..1000, given once"); return 1; }
            i++;
        } else if (strcmp(a, "--normal-prio") == 0) {
            if (sn++ || !s11_parse_int(v, S11_PRIO_MIN + 1, S11_PRIO_MAX, &c->normal_prio)) { snprintf(err, en, "--normal-prio needs %d..%d, given once", S11_PRIO_MIN + 1, S11_PRIO_MAX); return 1; }
            i++;
        } else if (strcmp(a, "--low-prio") == 0) {
            if (sl++ || !s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX - 1, &c->low_prio)) { snprintf(err, en, "--low-prio needs %d..%d, given once", S11_PRIO_MIN, S11_PRIO_MAX - 1); return 1; }
            i++;
        } else if (strcmp(a, "--max-repl") == 0) {
            if (sm++ || !s11_parse_int(v, 1, S11_REPL_MAX_USED, &c->max_repl)) { snprintf(err, en, "--max-repl needs 1..%d, given once", S11_REPL_MAX_USED); return 1; }
            i++;
        } else if (strcmp(a, "--apply") == 0) {
            if (sa++) { snprintf(err, en, "--apply given twice"); return 1; }
            c->mode = S11_APPLY;
        } else if (strcmp(a, "--revert-rr") == 0) {
            if (sr++ || !s11_parse_int(v, S11_PRIO_MIN, S11_PRIO_MAX, &c->revert_prio)) { snprintf(err, en, "--revert-rr needs a priority %d..%d, given once", S11_PRIO_MIN, S11_PRIO_MAX); return 1; }
            c->mode = S11_REVERT;
            i++;
        } else {
            snprintf(err, en, "unknown or incomplete option '%s'", a);
            return 1;
        }
    }
    if (!sp) { snprintf(err, en, "--pid is required"); return 1; }
    if (sa && sr) { snprintf(err, en, "--apply and --revert-rr are mutually exclusive"); return 1; }
    if (sr && (sb || sd || sn || sl || sm)) { snprintf(err, en, "--revert-rr takes no sporadic parameters"); return 1; }
    return 0;
}

#endif /* S11_PARAMS_H */
