/* Deterministic enforcement-latency MODEL (host only; no QNX, no daemon, no target access).
 *
 * Purpose: separate "governor LOGIC" from "PLATFORM timer behaviour" in the S1/S2 analysis
 * (results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md).
 *
 * What it runs: the REAL, unmodified governor core (the src/core sources) against a simulated single-CPU platform:
 *   - strict-priority preemptive scheduler (hog worker, periodic victim); 10 us time steps;
 *   - a per-process CPU-time timer (fires when the hog's CPU clock advances by the armed amount) and the single
 *     monotonic deadline timer (re-armed after every governor entry, exactly like timefenced.c);
 *   - a TIMER DELIVERY MODEL: each timer is delivered at the first point of a "grid" (period, phase) at or after its
 *     nominal expiry. grid 0 = ideal, grid 1 ms = the declared clock tick, grid ~10 ms = the hypothesis under test.
 *
 * What it does NOT model (documented limits): interrupt/scheduling latency, governor CPU cost (zero here; the target
 * logs show ~50 us), RR time slicing between equal priorities, I/O, the victim's own wake-up lateness (assumed ideal;
 * the unloaded first second of the control run shows no misses), multi-CPU. A result here is a statement about the
 * logic under an ASSUMED timer model. It is NOT a measurement of QNX or VirtualBox and proves no root cause.
 *
 * Workloads mirror tests/target/product_suite_remote.sh S1/S2 and workloads/tf_{hog,periodic}.c.
 * Usage: sim_enforcement            print the full table
 *        sim_enforcement --selftest assert the invariants listed in selftest() (used by `make test`) */
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "timefence/governor.h"

#define DT_NS      10000ull /* simulation step */
#define MS         TF_NS_PER_MS
#define HOG_PID    100
#define HOG_WORKER 2
#define PRIO_HOG   30
#define PRIO_MAIN  40
#define PRIO_VICT  20

typedef struct {
    tf_ns_t cpu_grid, cpu_phase; /* delivery grid of per-process CPU-time timers (0 = exact) */
    tf_ns_t mon_grid, mon_phase; /* delivery grid of the monotonic deadline timer (0 = exact) */
    tf_ns_t idle_wake;           /* if nonzero: a monotonic timer whose expiry finds the CPU IDLE is delivered exactly
                                  * idle_wake ns after expiry instead of on the grid (hypothesis H1b, see the analysis) */
    tf_ns_t vic_grid;            /* delivery grid of the victim's own clock_nanosleep wake-ups (0 = exact) */
} model_t;

typedef struct {
    int32_t tid;
    int policy, prio;
} sthread_t;

typedef struct {
    tf_ns_t now;
    model_t m;
    /* hog */
    bool hog_alive, hog_stopped;
    tf_ns_t hog_cpu;
    sthread_t th[2];
    /* per-process CPU timer */
    bool cpu_armed, cpu_expired;
    tf_ns_t cpu_expiry_cpu, cpu_deliver_at;
    /* monotonic deadline timer (what timefenced.c re-arms after every entry) */
    bool dl_armed;
    tf_ns_t dl_expiry, dl_deliver_at; /* dl_deliver_at == 0: expiry not reached yet, delivery time undecided */
    /* victim (tf_periodic) */
    tf_ns_t v_t0, v_period, v_work, v_left;
    int v_jobs, v_cur, v_misses, v_decided;
    tf_ns_t v_prev_done, v_deliver; /* when the victim's clock_nanosleep wake-up for job v_cur is delivered */
    bool v_enabled;
    bool v_timer_model;             /* victim wake-ups obey the monotonic-timer delivery model (else exact) */
    /* governor + captured WINDOW overshoots */
    tf_gov_t *g;
    uint64_t seen_seq;
    tf_ns_t *overshoot;
    int n_over, cap_over;
} sim_t;

static tf_ns_t snap(tf_ns_t t, tf_ns_t grid, tf_ns_t phase)
{
    if (grid == 0) {
        return t;
    }
    if (t <= phase) {
        return phase;
    }
    return phase + ((t - phase + grid - 1) / grid) * grid;
}

/* ---- simulated platform ---------------------------------------------------------------------- */

static int s_now(void *c, tf_ns_t *o)
{
    *o = ((sim_t *)c)->now;
    return 0;
}
static int s_read(void *c, int32_t pid, tf_ns_t *o)
{
    sim_t *s = c;
    if (pid != HOG_PID || !s->hog_alive) {
        return ESRCH;
    }
    *o = s->hog_cpu;
    return 0;
}
static int s_list(void *c, int32_t pid, int32_t *t, int max, int *n)
{
    sim_t *s = c;
    if (pid != HOG_PID || !s->hog_alive) {
        return ESRCH;
    }
    *n = 0;
    for (int k = 0; k < 2 && *n < max; k++) {
        t[(*n)++] = s->th[k].tid;
    }
    return 0;
}
static sthread_t *sth(sim_t *s, int32_t tid)
{
    for (int k = 0; k < 2; k++) {
        if (s->th[k].tid == tid) {
            return &s->th[k];
        }
    }
    return NULL;
}
static int s_get(void *c, int32_t pid, int32_t tid, int *pol, int *prio)
{
    sim_t *s = c;
    sthread_t *t = pid == HOG_PID ? sth(s, tid) : NULL;
    if (t == NULL) {
        return ESRCH;
    }
    *pol = t->policy;
    *prio = t->prio;
    return 0;
}
static int s_set(void *c, int32_t pid, int32_t tid, int pol, int prio)
{
    sim_t *s = c;
    sthread_t *t = pid == HOG_PID ? sth(s, tid) : NULL;
    if (t == NULL) {
        return ESRCH;
    }
    t->policy = pol;
    t->prio = prio;
    return 0;
}
static int s_arm(void *c, int32_t pid, tf_ns_t rel)
{
    sim_t *s = c;
    if (pid != HOG_PID || !s->hog_alive) {
        return ESRCH;
    }
    s->cpu_expired = false;
    s->cpu_armed = rel != 0;
    s->cpu_expiry_cpu = s->hog_cpu + rel;
    return 0;
}
static int s_rel(void *c, int32_t pid)
{
    sim_t *s = c;
    (void)pid;
    s->cpu_armed = false;
    s->cpu_expired = false;
    return 0;
}
static int s_stop(void *c, int32_t pid)
{
    sim_t *s = c;
    if (pid != HOG_PID || !s->hog_alive) {
        return ESRCH;
    }
    s->hog_stopped = true;
    return 0;
}
static int s_cont(void *c, int32_t pid)
{
    sim_t *s = c;
    if (pid != HOG_PID || !s->hog_alive) {
        return ESRCH;
    }
    s->hog_stopped = false;
    return 0;
}

static tf_platform_t plat_for(sim_t *s)
{
    tf_platform_t p = { s, s_now, s_read, s_list, s_get, s_set, s_arm, s_rel, s_stop, s_cont };
    return p;
}

/* Drain new governor events (ring is 512; one entry point emits far fewer) and rearm the deadline like timefenced.c. */
static void after_gov(sim_t *s)
{
    for (uint64_t q = s->seen_seq + 1; q <= s->g->next_seq; q++) {
        const tf_event_t *e = &s->g->ring[(q - 1) % TF_EV_RING];
        if (e->kind == TF_EV_WINDOW && s->n_over < s->cap_over) {
            s->overshoot[s->n_over++] = e->a > e->b ? e->a - e->b : 0;
        }
    }
    s->seen_seq = s->g->next_seq;
    tf_ns_t d = 0;
    if (tf_gov_next_deadline(s->g, &d) == TF_OK) {
        s->dl_armed = true;
        s->dl_expiry = d > s->now ? d : s->now;
        s->dl_deliver_at = 0;
    } else {
        s->dl_armed = false;
    }
}

/* ---- scheduler / workload -------------------------------------------------------------------- */

static int hog_runnable_prio(const sim_t *s)
{
    if (!s->hog_alive || s->hog_stopped) {
        return -1;
    }
    return s->th[1].prio; /* the worker; the main thread sleeps */
}

/* tf_periodic sleeps with clock_nanosleep(TIMER_ABSTIME) until each release. That wake-up is itself a monotonic timer,
 * so it obeys the same delivery model as the governor's deadline timer: on a busy CPU it is delivered on the grid, on an
 * idle CPU idle_wake after expiry. A job already overdue (backlog) does not sleep at all. */
static bool victim_runnable(sim_t *s)
{
    if (!s->v_enabled || s->v_cur >= s->v_jobs) {
        return false;
    }
    tf_ns_t rel = s->v_t0 + (tf_ns_t)s->v_cur * s->v_period;
    if (s->now < rel) {
        return false;
    }
    if (s->v_decided != s->v_cur + 1) { /* first look at this job at/after its release */
        s->v_decided = s->v_cur + 1;
        if (!s->v_timer_model || s->v_prev_done > rel) {
            s->v_deliver = s->now;
        } else {
            tf_ns_t at = (s->m.idle_wake != 0 && !(s->hog_alive && !s->hog_stopped))
                             ? rel + s->m.idle_wake
                             : snap(rel, s->m.vic_grid, s->m.mon_phase);
            s->v_deliver = at > s->now ? at : s->now;
        }
    }
    return s->now >= s->v_deliver;
}

typedef struct {
    int victim_misses, victim_jobs;
    int n_windows;
    tf_ns_t o_p50, o_p99, o_max;
    uint64_t pulses, enforcements;
    double hog_util_pct;
} result_t;

static int cmp_u64(const void *a, const void *b)
{
    tf_ns_t x = *(const tf_ns_t *)a, y = *(const tf_ns_t *)b;
    return (x > y) - (x < y);
}

static tf_ns_t pctl(const tf_ns_t *v, unsigned n, unsigned p) /* same rule as pctl() in product_suite_remote.sh */
{
    if (n == 0) {
        return 0;
    }
    unsigned i = (n * p + 50) / 100;
    if (i < 1) {
        i = 1;
    }
    if (i > n) {
        i = n;
    }
    return v[i - 1];
}

/* mode: NULL = no governor (control). hog_start/hog_len and victim on/off mirror the product suite. */
static result_t simulate(const model_t *m, const char *mode, unsigned budget_pct, tf_ns_t window, bool victim,
                         tf_ns_t hog_start, tf_ns_t hog_len)
{
    static tf_gov_t g;
    static tf_ns_t over[4096];
    sim_t s;
    memset(&s, 0, sizeof s);
    s.now = 0;
    s.m = *m;
    s.th[0] = (sthread_t){ 1, 2, PRIO_MAIN };
    s.th[1] = (sthread_t){ HOG_WORKER, 2, PRIO_HOG };
    s.g = &g;
    s.overshoot = over;
    s.cap_over = 4096;
    s.v_t0 = 50 * MS;
    s.v_period = 10 * MS;
    s.v_work = 2 * MS;
    s.v_jobs = victim ? 1000 : 0;
    s.v_enabled = victim;
    s.v_left = s.v_work;
    s.v_timer_model = m->vic_grid != 0;
    tf_platform_t pl = plat_for(&s);
    char reply[160], line[160];
    if (mode != NULL) {
        if (tf_gov_init(&g, &pl, 1, MS, 99) != TF_OK) {
            fprintf(stderr, "sim: governor init failed\n");
            exit(2);
        }
        (void)snprintf(line, sizeof line, "create hogs budget=%u window=%llums mode=%s", budget_pct,
                       (unsigned long long)(window / MS), mode);
        if (tf_gov_command(&g, line, strlen(line), reply, sizeof reply) != TF_OK) {
            fprintf(stderr, "sim: create failed: %s\n", reply);
            exit(2);
        }
        after_gov(&s);
    }
    const tf_ns_t t_end = hog_start + hog_len + 100 * MS;
    bool started = false, ended = false;
    tf_ns_t hog_cpu_final = 0;
    /* run on until the victim has finished every job: tf_periodic counts a job that is delayed past the hog as a miss */
    while (s.now < t_end || (s.v_enabled && s.v_cur < s.v_jobs && s.now < 120000 * MS)) {
        if (!started && s.now >= hog_start) {
            started = true;
            s.hog_alive = true;
            if (mode != NULL) {
                (void)snprintf(line, sizeof line, "join hogs pid=%d", HOG_PID);
                if (tf_gov_command(&g, line, strlen(line), reply, sizeof reply) != TF_OK) {
                    fprintf(stderr, "sim: join failed: %s\n", reply);
                    exit(2);
                }
                after_gov(&s);
            }
        }
        if (started && !ended && s.now >= hog_start + hog_len) {
            ended = true;
            hog_cpu_final = s.hog_cpu;
            s.hog_alive = false;
            s.cpu_armed = s.cpu_expired = false;
            if (mode != NULL) {
                (void)tf_gov_on_exit(&g, HOG_PID);
                after_gov(&s);
            }
        }
        /* is the CPU busy at this instant? (decides how a monotonic timer expiring now is delivered) */
        int ph = hog_runnable_prio(&s);
        bool vr = victim_runnable(&s);
        if (mode != NULL) {
            if (s.dl_armed && s.dl_deliver_at == 0 && s.now >= s.dl_expiry) {
                bool busy = vr || ph >= 0;
                s.dl_deliver_at = (s.m.idle_wake != 0 && !busy) ? s.now + s.m.idle_wake
                                                                : snap(s.dl_expiry, s.m.mon_grid, s.m.mon_phase);
            }
            if (s.cpu_expired && s.now >= s.cpu_deliver_at) {
                s.cpu_expired = false;
                s.cpu_armed = false;
                (void)tf_gov_on_budget(&g, HOG_PID);
                after_gov(&s);
            }
            if (s.dl_armed && s.dl_deliver_at != 0 && s.now >= s.dl_deliver_at) {
                s.dl_armed = false;
                (void)tf_gov_on_timer(&g);
                after_gov(&s);
            }
            ph = hog_runnable_prio(&s); /* a handler may have demoted/stopped the hog */
            vr = victim_runnable(&s);
        }
        /* run the highest-priority runnable thread for one step */
        if (vr && (ph < PRIO_VICT)) {
            tf_ns_t run = DT_NS < s.v_left ? DT_NS : s.v_left;
            s.v_left -= run;
            if (s.v_left == 0) {
                tf_ns_t done = s.now + run;
                tf_ns_t rel = s.v_t0 + (tf_ns_t)s.v_cur * s.v_period;
                if (done - rel > s.v_period) {
                    s.v_misses++;
                }
                s.v_prev_done = done;
                s.v_cur++;
                s.v_left = s.v_work;
            }
        } else if (ph >= 0) {
            s.hog_cpu += DT_NS;
            if (s.cpu_armed && !s.cpu_expired && s.hog_cpu >= s.cpu_expiry_cpu) {
                tf_ns_t at = s.now + DT_NS - (s.hog_cpu - s.cpu_expiry_cpu);
                s.cpu_expired = true;
                s.cpu_deliver_at = snap(at, s.m.cpu_grid, s.m.cpu_phase);
            }
        }
        s.now += DT_NS;
    }
    result_t r;
    memset(&r, 0, sizeof r);
    r.victim_misses = s.v_misses;
    r.victim_jobs = s.v_jobs;
    r.n_windows = s.n_over;
    qsort(over, (size_t)s.n_over, sizeof over[0], cmp_u64);
    r.o_p50 = pctl(over, (unsigned)s.n_over, 50);
    r.o_p99 = pctl(over, (unsigned)s.n_over, 99);
    r.o_max = s.n_over > 0 ? over[s.n_over - 1] : 0;
    r.pulses = mode != NULL ? g.pulses : 0;
    r.enforcements = mode != NULL ? g.enforcements : 0;
    r.hog_util_pct = (double)hog_cpu_final / (double)hog_len * 100.0;
    return r;
}

/* ---- scenarios ------------------------------------------------------------------------------- */

#define NPHASE 8

typedef struct {
    const char *name;
    model_t base; /* grids; phases are applied by the caller */
} named_model_t;

static int cmp_int(const void *a, const void *b)
{
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}

static model_t with_phase(const model_t *base, int ph)
{
    model_t m = *base;
    m.cpu_phase = base->cpu_grid != 0 ? base->cpu_grid * (tf_ns_t)ph / NPHASE : 0;
    m.mon_phase = base->mon_grid != 0 ? base->mon_grid * (tf_ns_t)ph / NPHASE : base->vic_grid * (tf_ns_t)ph / NPHASE;
    return m;
}

/* S1: budget 25 %, victim 2 ms every 10 ms at prio 20, hog (prio 30) starts 1 s after the victim and runs 10 s.
 * window 10 ms is the pre-registered case; 100 ms is the informational one. Returns the median miss (permille, integer
 * division like tf_periodic) over NPHASE grid phases; *worst = the largest. mode NULL = control (no governor). */
static int s1_miss(const model_t *base, const char *mode, tf_ns_t window, int *worst)
{
    int v[NPHASE];
    int n = mode == NULL ? 1 : NPHASE;
    for (int ph = 0; ph < n; ph++) {
        model_t m = with_phase(base, ph);
        result_t r = simulate(&m, mode, 25, window, true, 1000 * MS, 10000 * MS);
        v[ph] = r.victim_misses * 1000 / r.victim_jobs;
    }
    qsort(v, (size_t)n, sizeof v[0], cmp_int);
    *worst = v[n - 1];
    return v[(n - 1) / 2];
}

/* S2: hard, 25 %/100 ms, hog alone, 10 s. Returns the run whose p99 is the median over phases; *worst_p99_us = max p99. */
static result_t s2_run(const model_t *base, int *worst_p99_us)
{
    result_t rs[NPHASE];
    tf_ns_t sorted[NPHASE];
    for (int ph = 0; ph < NPHASE; ph++) {
        model_t m = with_phase(base, ph);
        rs[ph] = simulate(&m, "hard", 25, 100 * MS, false, 1000 * MS, 10000 * MS);
        sorted[ph] = rs[ph].o_p99;
    }
    qsort(sorted, NPHASE, sizeof sorted[0], cmp_u64);
    *worst_p99_us = (int)(sorted[NPHASE - 1] / 1000);
    tf_ns_t med = sorted[(NPHASE - 1) / 2];
    for (int ph = 0; ph < NPHASE; ph++) {
        if (rs[ph].o_p99 == med) {
            return rs[ph];
        }
    }
    return rs[0];
}

/* S3: hog alone, 20 %/100 ms; returns the median hog utilisation (percent, 1 decimal as x10) over phases. */
static int s3_util_x10(const model_t *base, const char *mode)
{
    int v[NPHASE];
    for (int ph = 0; ph < NPHASE; ph++) {
        model_t m = with_phase(base, ph);
        result_t r = simulate(&m, mode, 20, 100 * MS, false, 1000 * MS, 10000 * MS);
        v[ph] = (int)(r.hog_util_pct * 10.0 + 0.5);
    }
    qsort(v, NPHASE, sizeof v[0], cmp_int);
    return v[(NPHASE - 1) / 2];
}

#define P_OBS 10380000ull /* ~10.38 ms: best period of the PULSE/WINDOW timestamps in the S1 target logs */

static const named_model_t MODELS[] = {
    { "M0 ideal: exact timers", { 0, 0, 0, 0, 0, 0 } },
    { "M1 declared 1 ms tick, all timers", { 1 * MS, 0, 1 * MS, 0, 0, 1 * MS } },
    { "M2 CPU timers on a 2 ms grid", { 2 * MS, 0, 1 * MS, 0, 0, 1 * MS } },
    { "M3 CPU timers on a 5 ms grid", { 5 * MS, 0, 1 * MS, 0, 0, 1 * MS } },
    { "M4 H1a: ALL timers on a 10.38 ms grid", { P_OBS, 0, P_OBS, 0, 0, P_OBS } },
    { "M5 H1b: 10.38 ms grid while CPU busy, 1 ms idle wake", { P_OBS, 0, P_OBS, 0, 1 * MS, P_OBS } },
    { "M6 exact governor timers, but the victim's own wake-ups on the busy grid", { 0, 0, 0, 0, 1 * MS, P_OBS } },
};
#define NMODELS (sizeof MODELS / sizeof MODELS[0])

static void print_table(void)
{
    int w;
    printf("Deterministic MODEL: the real, unmodified governor core + a simulated 1-CPU scheduler + a timer-delivery model.\n");
    printf("Model outputs, not measurements. Medians over %d grid phases; [worst phase] in brackets. See the header and the analysis.\n\n", NPHASE);
    int ctl = s1_miss(&MODELS[0].base, NULL, 10 * MS, &w);
    printf("control, no governor: S1 victim miss = %d permille   (target control runs: 905 908 905)\n\n", ctl);
    printf("%-52s | S1 25%%/10ms (limit<=10) | S2 hard 25%%/100ms (limit p99<=2000us) | S1 25%%/100ms (info) | S3 util%% 20%%/100ms\n", "timer model");
    printf("%-52s | adaptive      hard      | p50 / p99 / max us [worst p99]        | adaptive    hard    | adaptive  hard\n", "");
    for (size_t i = 0; i < NMODELS; i++) {
        int wa, wh, wp, wa1, wh1;
        int a = s1_miss(&MODELS[i].base, "adaptive", 10 * MS, &wa);
        int h = s1_miss(&MODELS[i].base, "hard", 10 * MS, &wh);
        result_t r = s2_run(&MODELS[i].base, &wp);
        int a1 = s1_miss(&MODELS[i].base, "adaptive", 100 * MS, &wa1);
        int h1 = s1_miss(&MODELS[i].base, "hard", 100 * MS, &wh1);
        int ua = s3_util_x10(&MODELS[i].base, "adaptive"), uh = s3_util_x10(&MODELS[i].base, "hard");
        printf("%-52s | %4d [%4d] %4d [%4d] | %6llu / %6llu / %6llu [%5d]        | %4d        %4d    | %5.1f   %5.1f\n", MODELS[i].name, a, wa, h, wh,
               (unsigned long long)(r.o_p50 / 1000), (unsigned long long)(r.o_p99 / 1000),
               (unsigned long long)(r.o_max / 1000), wp, a1, h1, (double)ua / 10.0, (double)uh / 10.0);
    }
    printf("\nS1 25%%/10 ms per grid phase (phase = k/%d of the grid). The 10 ms victim period and window ALIAS with the\n"
           "10.38 ms grid, so the result depends on phase (0 = victim protected, ~900 = victim never gets its slot):\n", NPHASE);
    for (size_t i = 4; i < NMODELS; i++) { /* grid models only */
        printf("  %-52s adaptive:", MODELS[i].name);
        for (int ph = 0; ph < NPHASE; ph++) {
            model_t m = with_phase(&MODELS[i].base, ph);
            result_t r = simulate(&m, "adaptive", 25, 10 * MS, true, 1000 * MS, 10000 * MS);
            printf(" %4d", r.victim_misses * 1000 / r.victim_jobs);
        }
        printf("   hard:");
        for (int ph = 0; ph < NPHASE; ph++) {
            model_t m = with_phase(&MODELS[i].base, ph);
            result_t r = simulate(&m, "hard", 25, 10 * MS, true, 1000 * MS, 10000 * MS);
            printf(" %4d", r.victim_misses * 1000 / r.victim_jobs);
        }
        printf("\n");
    }
    printf("\nTarget, three runs (frozen evidence): S1 10ms adaptive 884/902/904, hard 895/881/897 | S2 p50 5.29-5.59 ms, p99 9.56-10.26 ms, max 9.8-16.2 ms |\n"
           "  S1 100ms (info) adaptive 404-409, hard 271-273 | S3 util adaptive 96.4-96.9 %%, hard 24.4-25.1 %%\n");
}

/* Invariants asserted by `make test`. Each failing line names the finding it would contradict. */
static int selftest(void)
{
    int fail = 0, w, wp;
    int ctl = s1_miss(&MODELS[0].base, NULL, 10 * MS, &w);
    if (ctl < 895 || ctl > 915) {
        fprintf(stderr, "selftest: control miss %d outside 895..915 (model must reproduce the unloaded first second)\n", ctl);
        fail++;
    }
    /* with exact timers the unmodified governor logic must meet both pre-registered criteria */
    int a = s1_miss(&MODELS[0].base, "adaptive", 10 * MS, &w);
    int h = s1_miss(&MODELS[0].base, "hard", 10 * MS, &w);
    result_t r = s2_run(&MODELS[0].base, &wp);
    if (a > 10 || h > 10) {
        fprintf(stderr, "selftest: M0 ideal timers: S1 adaptive %d hard %d permille > 10: governor LOGIC would miss S1\n", a, h);
        fail++;
    }
    if (r.n_windows < 20 || wp > 2000) {
        fprintf(stderr, "selftest: M0 ideal timers: S2 worst-phase p99 %d us (n=%d) > 2000: governor LOGIC would miss S2\n", wp, r.n_windows);
        fail++;
    }
    /* a 1 ms declared tick must also pass S2's own limit (ncpu*(tick+1ms) = 2 ms) */
    r = s2_run(&MODELS[1].base, &wp);
    if (wp > 2000) {
        fprintf(stderr, "selftest: M1 declared 1 ms tick: S2 worst-phase p99 %d us > 2000\n", wp);
        fail++;
    }
    /* the busy-grid model must fail both pre-registered criteria, as the target did */
    a = s1_miss(&MODELS[5].base, "adaptive", 10 * MS, &w);
    h = s1_miss(&MODELS[5].base, "hard", 10 * MS, &w);
    r = s2_run(&MODELS[5].base, &wp);
    if (a <= 10 || h <= 10 || r.o_p99 <= 2000000) {
        fprintf(stderr, "selftest: M5: S1 %d/%d S2 p99 %llu us: the model no longer reproduces the failure\n", a, h,
                (unsigned long long)(r.o_p99 / 1000));
        fail++;
    }
    /* M6 documents a platform-side floor: with EXACT governor timers but the victim's own wake-ups delivered on the busy
     * grid, adaptive mode (which keeps the CPU busy by design) still misses more than the S1 limit. */
    a = s1_miss(&MODELS[6].base, "adaptive", 10 * MS, &w);
    if (a <= 10) {
        fprintf(stderr, "selftest: M6: adaptive S1 %d permille <= 10: the 'victim wake-up floor' finding no longer holds\n", a);
        fail++;
    }
    printf("sim_enforcement selftest: %s\n", fail == 0 ? "PASS" : "FAIL");
    return fail == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
    if (argc > 1 && strcmp(argv[1], "--selftest") == 0) {
        return selftest();
    }
    if (argc > 1) {
        fprintf(stderr, "usage: %s [--selftest]\n", argv[0]);
        return 2;
    }
    print_table();
    return 0;
}
