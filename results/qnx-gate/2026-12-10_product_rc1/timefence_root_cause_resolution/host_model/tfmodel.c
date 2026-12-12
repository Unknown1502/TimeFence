/* tfmodel: HOST SIMULATION of competing TimeFence enforcement architectures. NOT a QNX measurement.
 *
 * What it is: a deterministic, seeded, time-stepped (default 10 us) model of one CPU, one enrolled "hog" partition
 * (prio 30), an optional periodic victim (prio 20, 2 ms every 10 ms) and a governor (prio 40) whose timers are delivered
 * through a pluggable DELIVERY-DELAY model. The governor logic mirrors src/core/governor.c (evaluate / on_budget /
 * on_timer / roll_part) and src/core/acct.c (window_start = handling time, acct.c:374) at the level of decisions, but it
 * is a re-implementation: it is cross-validated against the unmodified real-governor simulator
 * (tests/host/sim_enforcement.c) by `--suite validate` and `--selftest`.
 *
 * What it is not: no QNX kernel, no hypervisor, no interrupt controller. A result is a statement about the logic under an
 * ASSUMED delay model. It proves no root cause and says nothing about the target.
 *
 * Frozen acceptance calculations are reproduced exactly:
 *   S1: victim miss in permille = misses*1000/jobs (integer division), miss when response > period (tf_periodic.c).
 *   S2: overshoot per WINDOW event = max(consumed - budget, 0) at the roll; percentile i = int(n*p/100 + 0.5), i >= 1
 *       (product_suite_remote.sh pctl); limit p99 <= 2 ms; hard mode, 25 %/100 ms, hog alone, 10 s.
 *
 * Usage: tfmodel --selftest | --suite validate|s2sweep|s1sweep|arch|drift|starve|joint|latency|all [--runs N] [--seed S]
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t ns_t;
#define US 1000LL
#define MS 1000000LL

/* ------------------------------------------------------------------ PRNG */
typedef struct { uint64_t s; } rng_t;
static uint64_t splitmix(uint64_t *x)
{
    uint64_t z = (*x += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}
static double u01(rng_t *r) { return (double)(splitmix(&r->s) >> 11) * (1.0 / 9007199254740992.0); }
static double nrm(rng_t *r)
{
    double a = u01(r), b = u01(r);
    if (a < 1e-12) { a = 1e-12; }
    return sqrt(-2.0 * log(a)) * cos(6.283185307179586 * b);
}
static double expo(rng_t *r, double mean) { return -mean * log(1.0 - u01(r)); }
static double hash01(uint64_t seed, int64_t k)
{
    uint64_t x = seed ^ ((uint64_t)k * 0xD6E8FEB86659FD93ULL);
    return (double)(splitmix(&x) >> 11) * (1.0 / 9007199254740992.0);
}

/* ------------------------------------------------------------------ delivery-delay models */
typedef enum { D_ZERO, D_FIXED, D_UNIFORM, D_GRID, D_STALL, D_RELGRID } dtype_t;
typedef struct {
    dtype_t type;
    ns_t a;         /* FIXED: delay; UNIFORM: max; GRID: period; STALL: mean stall */
    ns_t jit;       /* GRID: +- jitter of every grid point */
    double p;       /* STALL: probability that one delivery is stalled */
    ns_t idle_wake; /* delay of a timer whose expiry finds the CPU idle (used when busy_only) */
    int busy_only;  /* apply the delay only if the CPU is busy at expiry; idle expiry costs idle_wake */
} dm_t;

typedef struct {
    rng_t rng;
    uint64_t gseed;
    double frac;    /* grid phase as a fraction of the period */
    double pla_err; /* phase-estimate error of the phase-locked design for this run (ns) */
} env_t;

static ns_t grid_point(const dm_t *m, const env_t *e, int64_t k)
{
    ns_t g = (ns_t)(e->frac * (double)m->a) + k * m->a;
    if (m->jit != 0) {
        g += (ns_t)((hash01(e->gseed, k) - 0.5) * 2.0 * (double)m->jit);
    }
    return g;
}

static ns_t deliver(const dm_t *m, env_t *e, ns_t te, int busy, ns_t arm)
{
    if (!busy && m->busy_only) {
        return te + m->idle_wake;
    }
    switch (m->type) {
    case D_ZERO:
        return te;
    case D_FIXED:
        return te + m->a;
    case D_UNIFORM:
        return te + (ns_t)(u01(&e->rng) * (double)m->a);
    case D_RELGRID: { /* grid anchored at the ARM time: fires at arm + ceil((te-arm)/P)*P */
        ns_t d = te - arm;
        if (d < 1) { d = 1; }
        return arm + ((d + m->a - 1) / m->a) * m->a;
    }
    case D_STALL:
        return te + (u01(&e->rng) < m->p ? (ns_t)expo(&e->rng, (double)m->a) : 0);
    case D_GRID: {
        ns_t ph = (ns_t)(e->frac * (double)m->a);
        int64_t k = te <= ph ? 0 : (te - ph + m->a - 1) / m->a;
        ns_t g = grid_point(m, e, k);
        while (g < te) {
            k++;
            g = grid_point(m, e, k);
        }
        return g;
    }
    }
    return te;
}

/* ------------------------------------------------------------------ vectors and statistics (frozen percentile rule) */
typedef struct { ns_t *v; size_t n, cap; } vec_t;
static void vpush(vec_t *x, ns_t val)
{
    if (x->n == x->cap) {
        x->cap = x->cap ? x->cap * 2 : 1024;
        x->v = realloc(x->v, x->cap * sizeof *x->v);
        if (x->v == NULL) { fprintf(stderr, "oom\n"); exit(2); }
    }
    x->v[x->n++] = val;
}
static int cmp_ns(const void *a, const void *b)
{
    ns_t x = *(const ns_t *)a, y = *(const ns_t *)b;
    return (x > y) - (x < y);
}
/* identical to pctl() in product_suite_remote.sh: i = int(n*p/100 + 0.5), clamped to 1..n; v must be sorted */
static ns_t pctl(const ns_t *v, size_t n, unsigned p)
{
    if (n == 0) { return 0; }
    size_t i = (n * p + 50) / 100;
    if (i < 1) { i = 1; }
    if (i > n) { i = n; }
    return v[i - 1];
}
typedef struct { size_t n; double mean; ns_t p50, p90, p95, p99, max; } stat_t;
static stat_t stats(vec_t *x)
{
    stat_t s;
    memset(&s, 0, sizeof s);
    s.n = x->n;
    if (x->n == 0) { return s; }
    qsort(x->v, x->n, sizeof x->v[0], cmp_ns);
    double sum = 0;
    for (size_t i = 0; i < x->n; i++) { sum += (double)x->v[i]; }
    s.mean = sum / (double)x->n;
    s.p50 = pctl(x->v, x->n, 50);
    s.p90 = pctl(x->v, x->n, 90);
    s.p95 = pctl(x->v, x->n, 95);
    s.p99 = pctl(x->v, x->n, 99);
    s.max = x->v[x->n - 1];
    return s;
}

/* ------------------------------------------------------------------ configuration */
typedef enum {
    A_EXIST,  /* A: existing design, window_start = handling time (acct.c:374)                       */
    A_ABS,    /* A': existing design, window boundaries advance on the nominal absolute grid           */
    C_POLL,   /* C: CPU-clock polling by a governor that wakes on a (delayed) monotonic timer          */
    C_SPIN,   /* C: CPU-clock polling by a dedicated spinning poller on a SECOND CPU (not 1-vCPU)      */
    D_GUARD,  /* D: disclosed early arming + early enforcement by a fixed guard band G                 */
    D_AGUARD, /* D: as D_GUARD with G = quantile of the governor's own measured lateness               */
    D_PLA     /* D: phase-locked arming: defer the resume so budget exhaustion meets a predicted grid  */
} arch_t;

typedef struct {
    const char *name;
    arch_t arch;
    int hard;
    unsigned bp;
    ns_t window, tick;
    int victim;
    ns_t hog_start, hog_len;
    dm_t gov_cpu, gov_mon, vic;
    ns_t Lg;                       /* governor processing time per event; 0 = default (8 us hard, 47 us adaptive) */
    double starve_p;               /* probability that a delivered event meets a higher-priority thread ...      */
    ns_t starve_max;               /* ... which delays the governor's dispatch by U[0, starve_max]                */
    ns_t guard;                    /* D_GUARD: G; D_AGUARD: cap                                                   */
    double gq;                     /* D_AGUARD: quantile of recent lateness                                        */
    ns_t poll, poll_look;          /* C: poll period and enforcement look-ahead                                    */
    ns_t pla_margin, pla_sigma;    /* D_PLA: aim this far before the predicted grid point; phase-estimate sigma   */
    ns_t dt;
    int rearm_immediate;           /* see the re-arm comment in run_once */
    int stale_delivered;           /* 1: a budget pulse already DECIDED for delivery still arrives after the roll re-arms the
                                    * CPU timer (default 0 = the re-arm cancels it, as in sim_enforcement.c's s_arm) */
} cfg_t;

typedef struct {
    vec_t over, under, early, enflat, tdlat, dsplat, wlen, drift, rolllag, cons;
    int misses, jobs;
    double util, gov_pct;
    long pulses, wakeups, missed, windows, nenf, nopulse;
} runout_t;

typedef struct {
    vec_t over, under, early, enflat, tdlat, dsplat, wlen, drift, rolllag, cons;
    vec_t run_p99, run_miss;
    double util_sum, gov_sum;
    long runs, wakeups, missed, windows, pulses, nenf, nopulse;
} agg_t;

#define PRIO_HOG 30
#define PRIO_VICT 20
#define VPERIOD (10 * MS)
#define VWORK (2 * MS)
#define VJOBS 1000
#define VT0 (50 * MS)
#define GRING 64

static ns_t quant_of(const ns_t *ring, int n, double q)
{
    ns_t tmp[GRING];
    if (n == 0) { return 0; }
    memcpy(tmp, ring, (size_t)n * sizeof tmp[0]);
    qsort(tmp, (size_t)n, sizeof tmp[0], cmp_ns);
    int i = (int)(q * (double)n + 0.5);
    if (i < 1) { i = 1; }
    if (i > n) { i = n; }
    return tmp[i - 1];
}

/* mode: governed = 1 runs the governor, 0 is the no-governor control. */
static void run_once(const cfg_t *c, int governed, uint64_t seed, double frac, runout_t *o)
{
    env_t e;
    memset(&e, 0, sizeof e);
    e.rng.s = seed * 0x9E3779B97F4A7C15ULL + 0x1234567ULL;
    e.gseed = seed ^ 0xABCDEF12345ULL;
    e.frac = frac;
    e.pla_err = c->pla_sigma != 0 ? nrm(&e.rng) * (double)c->pla_sigma : 0.0;
    const ns_t dt = c->dt;
    const ns_t B = c->window * (ns_t)c->bp / 10000;
    const ns_t Lg = c->Lg != 0 ? c->Lg : (c->hard ? 8 * US : 47 * US);
    const ns_t t_end = c->hog_start + c->hog_len + 100 * MS;
    memset(o, 0, sizeof *o);

    int started = 0, ended = 0, hog_alive = 0, hog_stopped = 0, hog_prio = PRIO_HOG;
    ns_t hog_cpu = 0, base = 0, hog_cpu_final = 0, now = 0;
    int enforced = 0;
    ns_t ws = 0, enf_consumed = 0, exhaust_t = -1, enf_applied_t = -1, win_idx = 0, ws_prev = 0;
    int cpu_armed = 0, cpu_decided = 0;
    ns_t cpu_exp_cpu = 0, cpu_te = 0, cpu_ready = 0, cpu_td = 0;
    ns_t cpu_expect = 0; /* consumed the governor expects at expiry (for the self-measured lateness) */
    int dl_armed = 0, dl_decided = 0;
    ns_t dl_expiry = 0, dl_ready = 0, dl_arm_at = 0, poll_arm_at = 0, cpu_arm_at = 0;
    int poll_armed = 0, poll_decided = 0;
    ns_t poll_nom = 0, poll_ready = 0;
    ns_t gov_free = 0, gov_busy = 0;
    ns_t enf_eff_at = -1, res_eff_at = -1;
    ns_t late_ring[GRING];
    int late_n = 0, late_i = 0;
    ns_t guard_now = c->arch == D_GUARD ? c->guard : 0;
    /* victim */
    ns_t v_left = VWORK, v_prev_done = 0, v_deliver = 0;
    int v_cur = 0, v_decided = 0, v_misses = 0;
    const int v_jobs = c->victim ? VJOBS : 0;
    int stale = 0, win_pulse = 0;
    ns_t stale_ready = 0;

    while (now < t_end || (c->victim && v_cur < v_jobs && now < 120000 * MS)) {
        if (!started && now >= c->hog_start) {
            started = 1;
            hog_alive = 1;
            ws = now;
            ws_prev = now;
            base = hog_cpu;
            if (governed) {
                ns_t rel = B - guard_now;
                if (rel < c->tick) { rel = c->tick; }
                if (c->arch == C_POLL || c->arch == C_SPIN) {
                    poll_armed = 1;
                    poll_decided = 0;
                    poll_nom = now + c->poll;
                } else {
                    cpu_armed = 1;
                    cpu_decided = 0;
                    cpu_exp_cpu = hog_cpu + rel;
                    cpu_expect = rel;
                }
                dl_armed = 1;
                dl_decided = 0;
                dl_expiry = ws + c->window;
                dl_arm_at = cpu_arm_at = poll_arm_at = now;
            }
        }
        if (started && !ended && now >= c->hog_start + c->hog_len) {
            ended = 1;
            hog_cpu_final = hog_cpu;
            hog_alive = 0;
            cpu_armed = dl_armed = poll_armed = 0;
        }
        if (enf_eff_at >= 0 && now >= enf_eff_at) {
            if (c->hard) { hog_stopped = 1; } else { hog_prio = 1; }
            enf_applied_t = enf_eff_at;
            enf_eff_at = -1;
        }
        if (res_eff_at >= 0 && now >= res_eff_at) {
            hog_stopped = 0;
            hog_prio = PRIO_HOG;
            res_eff_at = -1;
        }
        int ph = (!hog_alive || hog_stopped) ? -1 : hog_prio;
        /* victim runnable? (tf_periodic wakes with clock_nanosleep(TIMER_ABSTIME): a timer, so it obeys the vic model) */
        int vr = 0;
        if (c->victim && v_cur < v_jobs) {
            ns_t rel = VT0 + (ns_t)v_cur * VPERIOD;
            if (now >= rel) {
                if (v_decided != v_cur + 1) {
                    v_decided = v_cur + 1;
                    if (v_prev_done > rel) {
                        v_deliver = now;
                    } else {
                        ns_t at = deliver(&c->vic, &e, rel, hog_alive && !hog_stopped, v_prev_done > 0 ? v_prev_done : rel - VPERIOD);
                        v_deliver = at > now ? at : now;
                    }
                }
                vr = now >= v_deliver;
            }
        }
        if (governed) {
            int busy = vr || ph >= 0;
            if (dl_armed && !dl_decided && now >= dl_expiry) {
                ns_t td = c->arch == C_SPIN ? dl_expiry : deliver(&c->gov_mon, &e, dl_expiry, busy, dl_arm_at);
                ns_t ex = (c->starve_p > 0 && u01(&e.rng) < c->starve_p) ? (ns_t)(u01(&e.rng) * (double)c->starve_max) : 0;
                dl_ready = td + ex;
                dl_decided = 1;
            }
            if (poll_armed && !poll_decided && now >= poll_nom) {
                ns_t td = c->arch == C_SPIN ? poll_nom : deliver(&c->gov_mon, &e, poll_nom, busy, poll_arm_at);
                ns_t ex = (c->arch != C_SPIN && c->starve_p > 0 && u01(&e.rng) < c->starve_p)
                              ? (ns_t)(u01(&e.rng) * (double)c->starve_max) : 0;
                poll_ready = td + ex;
                poll_decided = 1;
            }
            /* governor events, earliest ready first; one governor thread: serialised (gov_free) */
            for (;;) {
                int want_cpu = cpu_armed && cpu_decided && now >= cpu_ready;
                int want_dl = dl_armed && dl_decided && now >= dl_ready;
                int want_poll = poll_armed && poll_decided && now >= poll_ready;
                int want_stale = stale && now >= stale_ready;
                if (!want_cpu && !want_dl && !want_poll && !want_stale) { break; }
                int which = 0; /* 1 cpu, 2 deadline, 3 poll, 4 stale cpu pulse that survived a re-arm */
                ns_t best = 0;
                if (want_stale) { which = 4; best = stale_ready; }
                if (want_cpu && (which == 0 || cpu_ready < best)) { which = 1; best = cpu_ready; }
                if (want_poll && (which == 0 || poll_ready < best)) { which = 3; best = poll_ready; }
                if (want_dl && (which == 0 || dl_ready < best)) { which = 2; best = dl_ready; }
                ns_t hh = best > gov_free ? best : gov_free;
                if (hh > now) { break; }
                gov_free = hh + Lg;
                gov_busy += Lg;
                o->wakeups++;
                ns_t consumed = hog_cpu - base;
                if (which != 2) {
                    if (which == 4) {
                        stale = 0;
                        o->pulses++;
                        win_pulse = 1;
                    } else if (which == 1) {
                        o->pulses++;
                        win_pulse = 1;
                        cpu_armed = 0;
                        cpu_decided = 0;
                        vpush(&o->tdlat, cpu_td - cpu_te);
                        vpush(&o->dsplat, hh - cpu_td);
                        if (c->arch == D_AGUARD) {
                            ns_t lat = consumed - cpu_expect;
                            if (lat < 0) { lat = 0; }
                            late_ring[late_i] = lat;
                            late_i = (late_i + 1) % GRING;
                            if (late_n < GRING) { late_n++; }
                        }
                    } else {
                        poll_decided = 0;
                        poll_nom += c->poll;
                        while (poll_nom <= now) { poll_nom += c->poll; }
                    }
                    if (c->arch == D_AGUARD) {
                        guard_now = quant_of(late_ring, late_n, c->gq);
                        if (guard_now > c->guard) { guard_now = c->guard; }
                    }
                    ns_t remaining = B > consumed ? B - consumed : 0;
                    ns_t look = which == 3 ? c->poll_look : guard_now;
                    if (enforced) {
                        /* idempotent */
                    } else if (remaining <= c->tick + look) {
                        enforced = 1;
                        enf_consumed = consumed;
                        enf_eff_at = hh + Lg;
                        cpu_armed = 0;
                    } else if (which == 1 || which == 4) {
                        ns_t rel = remaining - guard_now;
                        if (rel < c->tick) { rel = c->tick; }
                        cpu_armed = 1;
                        cpu_decided = 0;
                        cpu_arm_at = hh;
                        cpu_exp_cpu = hog_cpu + rel;
                        cpu_expect = consumed + rel;
                    }
                } else {
                    /* window roll (roll_part): observe, record WINDOW, restore, re-evaluate */
                    ns_t over = consumed > B ? consumed - B : 0;
                    vpush(&o->over, over);
                    vpush(&o->under, consumed < B ? B - consumed : 0);
                    vpush(&o->rolllag, hh - (ws + c->window));
                    o->windows++;
                    vpush(&o->cons, consumed);
                    if (enforced) { o->nenf++; }
                    if (!win_pulse) { o->nopulse++; }
                    win_pulse = 0;
                    if (!enforced && consumed > B) { o->missed++; }
                    if (enforced) {
                        vpush(&o->early, enf_consumed < B ? B - enf_consumed : 0);
                        ns_t eff = enf_applied_t >= 0 ? enf_applied_t : hh;
                        vpush(&o->enflat, exhaust_t >= 0 ? eff - exhaust_t : -(B - enf_consumed));
                    }
                    ns_t ws_new = hh;
                    if (c->arch == A_ABS) {
                        ns_t k = (hh - ws) / c->window;
                        ws_new = ws + (k < 1 ? 1 : k) * c->window;
                    }
                    win_idx++;
                    vpush(&o->wlen, ws_new - ws_prev);
                    vpush(&o->drift, ws_new - (c->hog_start + win_idx * c->window));
                    ws_prev = ws_new;
                    ws = ws_new;
                    base = hog_cpu;
                    enforced = 0;
                    exhaust_t = -1;
                    enf_applied_t = -1;
                    enf_eff_at = -1;
                    ns_t res_at = hh + Lg;
                    if (c->arch == D_PLA && c->hard) {
                        /* defer the resume so that CONT + B lands pla_margin before a PREDICTED grid point */
                        ns_t P = c->gov_cpu.a;
                        ns_t phase_est = (ns_t)(e.frac * (double)P) + (ns_t)e.pla_err;
                        ns_t idle_w = c->gov_mon.idle_wake;
                        ns_t earliest = hh + Lg;
                        int64_t k = (earliest + B + c->pla_margin + idle_w - phase_est) / P;
                        ns_t chosen = -1;
                        for (int tries = 0; tries < 3; tries++, k++) {
                            ns_t g = phase_est + k * P;
                            ns_t nominal = g - c->pla_margin - B - idle_w;
                            if (nominal >= earliest) {
                                if (g - c->pla_margin <= ws + c->window) { chosen = nominal; }
                                break;
                            }
                        }
                        if (chosen >= 0) {
                            res_at = deliver(&c->gov_mon, &e, chosen, 0, hh) + Lg;
                            o->wakeups++;
                            gov_busy += Lg;
                        }
                    }
                    res_eff_at = res_at;
                    if (c->arch == C_POLL || c->arch == C_SPIN) {
                        poll_armed = 1;
                    } else {
                        ns_t rel = B - guard_now;
                        if (rel < c->tick) { rel = c->tick; }
                        if (c->stale_delivered && cpu_armed && cpu_decided) {
                            stale = 1;
                            stale_ready = cpu_ready;
                        }
                        cpu_armed = 1;
                        cpu_decided = 0;
                        cpu_exp_cpu = hog_cpu + rel;
                        cpu_expect = rel;
                    }
                    dl_armed = 1;
                    dl_decided = 0;
                    dl_expiry = ws + c->window;
                    dl_arm_at = cpu_arm_at = hh;
                }
                if (which == 3) { poll_arm_at = hh; }
                if (which != 2 && dl_armed) {
                    dl_arm_at = hh;
                    /* timefenced.c rearm_deadline(): the absolute deadline timer is re-armed after EVERY governor entry. A
                     * deadline already in the past gets expiry = now. Whether the kernel then fires at once (rearm_immediate:
                     * the guest kernel sees a past absolute time at the timer_settime entry) or the delivery waits on the
                     * platform delay model again (default, as in tests/host/sim_enforcement.c) is UNVERIFIED on QNX. */
                    ns_t d = ws + c->window;
                    if (c->rearm_immediate && d <= now) {
                        dl_expiry = now;
                        dl_ready = now;
                        dl_decided = 1;
                    } else {
                        dl_expiry = d > now ? d : now;
                        dl_decided = 0;
                    }
                }
            }
            ph = (!hog_alive || hog_stopped) ? -1 : hog_prio;
        }
        /* one scheduling step: highest priority runnable thread runs */
        if (vr && ph < PRIO_VICT) {
            ns_t run = dt < v_left ? dt : v_left;
            v_left -= run;
            if (v_left == 0) {
                ns_t done = now + run;
                ns_t rel = VT0 + (ns_t)v_cur * VPERIOD;
                if (done - rel > VPERIOD) { v_misses++; }
                v_prev_done = done;
                v_cur++;
                v_left = VWORK;
            }
        } else if (ph >= 0) {
            hog_cpu += dt;
            if (hog_cpu - base >= B && exhaust_t < 0) {
                exhaust_t = now + dt - (hog_cpu - base - B);
            }
            if (governed && cpu_armed && !cpu_decided && hog_cpu >= cpu_exp_cpu) {
                cpu_te = now + dt - (hog_cpu - cpu_exp_cpu);
                cpu_td = deliver(&c->gov_cpu, &e, cpu_te, 1, cpu_arm_at);
                ns_t ex = (c->starve_p > 0 && u01(&e.rng) < c->starve_p) ? (ns_t)(u01(&e.rng) * (double)c->starve_max) : 0;
                cpu_ready = cpu_td + ex;
                cpu_decided = 1;
            }
        }
        now += dt;
    }
    o->misses = v_misses;
    o->jobs = v_jobs;
    o->util = c->hog_len > 0 ? (double)hog_cpu_final / (double)c->hog_len * 100.0 : 0;
    o->gov_pct = governed ? (double)gov_busy / (double)c->hog_len * 100.0 : 0;
}

static void agg_init(agg_t *a) { memset(a, 0, sizeof *a); }
static void vmove(vec_t *dst, vec_t *src)
{
    for (size_t i = 0; i < src->n; i++) { vpush(dst, src->v[i]); }
    free(src->v);
    memset(src, 0, sizeof *src);
}
static void agg_add(agg_t *a, runout_t *o, int victim)
{
    a->runs++;
    a->util_sum += o->util;
    a->gov_sum += o->gov_pct;
    a->wakeups += o->wakeups;
    a->missed += o->missed;
    a->windows += o->windows;
    a->pulses += o->pulses;
    a->nenf += o->nenf;
    a->nopulse += o->nopulse;
    vmove(&a->cons, &o->cons);
    if (victim) {
        vpush(&a->run_miss, (ns_t)(o->jobs > 0 ? (int64_t)o->misses * 1000 / o->jobs : 0));
    } else if (o->over.n > 0) {
        vec_t t;
        memset(&t, 0, sizeof t);
        for (size_t i = 0; i < o->over.n; i++) { vpush(&t, o->over.v[i]); }
        qsort(t.v, t.n, sizeof t.v[0], cmp_ns);
        vpush(&a->run_p99, pctl(t.v, t.n, 99)); /* the frozen S2 statistic of one run */
        free(t.v);
    }
    vmove(&a->over, &o->over);
    vmove(&a->under, &o->under);
    vmove(&a->early, &o->early);
    vmove(&a->enflat, &o->enflat);
    vmove(&a->tdlat, &o->tdlat);
    vmove(&a->dsplat, &o->dsplat);
    vmove(&a->wlen, &o->wlen);
    vmove(&a->drift, &o->drift);
    vmove(&a->rolllag, &o->rolllag);
}
static void agg_free(agg_t *a)
{
    free(a->over.v); free(a->under.v); free(a->early.v); free(a->enflat.v); free(a->tdlat.v); free(a->dsplat.v);
    free(a->wlen.v); free(a->drift.v); free(a->rolllag.v); free(a->run_p99.v); free(a->run_miss.v); free(a->cons.v);
    memset(a, 0, sizeof *a);
}

/* fixed-phase list or random phase; phases_k8 = 8 for the cross-validation, else random per run */
static void run_many(const cfg_t *c, int governed, int runs, uint64_t seed, int k8, agg_t *a)
{
    agg_init(a);
    for (int r = 0; r < runs; r++) {
        rng_t pr = { seed * 7919u + (uint64_t)r * 104729u + 17u };
        double frac = k8 ? (double)(r % 8) / 8.0 : u01(&pr);
        runout_t o;
        run_once(c, governed, seed + (uint64_t)r * 1315423911ULL, frac, &o);
        agg_add(a, &o, c->victim);
    }
}

/* ------------------------------------------------------------------ scenario catalogue */
#define P_OBS 10380000LL
static dm_t DM_ZERO(void) { dm_t m = { D_ZERO, 0, 0, 0, 0, 0 }; return m; }
static dm_t DM_FIXED(ns_t d) { dm_t m = { D_FIXED, d, 0, 0, 0, 0 }; return m; }
static dm_t DM_UNI(ns_t d) { dm_t m = { D_UNIFORM, d, 0, 0, 0, 0 }; return m; }
static dm_t DM_STALL(double p, ns_t mean) { dm_t m = { D_STALL, mean, 0, p, 0, 0 }; return m; }
static dm_t DM_GRID(ns_t P, ns_t jit, ns_t idle, int busy_only)
{
    dm_t m = { D_GRID, P, jit, 0, idle, busy_only };
    return m;
}

static cfg_t base_cfg(const char *name, arch_t arch, int hard)
{
    cfg_t c;
    memset(&c, 0, sizeof c);
    c.name = name;
    c.arch = arch;
    c.hard = hard;
    c.bp = 2500;
    c.window = 100 * MS;
    c.tick = MS;
    c.victim = 0;
    c.hog_start = 1000 * MS;
    c.hog_len = 10000 * MS;
    c.gov_cpu = c.gov_mon = c.vic = DM_ZERO();
    c.dt = 10 * US;
    return c;
}
static cfg_t s2cfg(const char *n, arch_t a) { return base_cfg(n, a, 1); }
static cfg_t s1cfg(const char *n, arch_t a, int hard)
{
    cfg_t c = base_cfg(n, a, hard);
    c.window = 10 * MS;
    c.victim = 1;
    return c;
}
/* governor timers (CPU + monotonic) share one delay model; the victim's own wake-ups use vic */
static void set_gov(cfg_t *c, dm_t m) { c->gov_cpu = c->gov_mon = m; }

static double msf(ns_t v) { return (double)v / 1e6; }
static void print_s2_head(void)
{
    printf("%-46s %6s | overshoot ms: %6s %6s %6s %6s %6s %7s | run-p99 ms: %6s %6s %6s | pass%% | undersh mean/p99 ms | early>tick%% | gov%% | missed\n",
           "scenario", "nwin", "mean", "p50", "p90", "p95", "p99", "max", "p50", "p95", "max");
}
static void print_s2(const cfg_t *c, agg_t *a)
{
    stat_t o = stats(&a->over), u = stats(&a->under), r = stats(&a->run_p99);
    size_t pass = 0, early = 0;
    for (size_t i = 0; i < a->run_p99.n; i++) { pass += a->run_p99.v[i] <= 2 * MS; }
    for (size_t i = 0; i < a->early.n; i++) { early += a->early.v[i] > c->tick; }
    printf("%-46s %6zu |               %6.2f %6.2f %6.2f %6.2f %6.2f %7.2f |            %6.2f %6.2f %6.2f | %5.1f | %6.2f / %6.2f      | %6.1f      | %4.1f | %ld\n", c->name,
           o.n, msf((ns_t)o.mean), msf(o.p50), msf(o.p90), msf(o.p95), msf(o.p99), msf(o.max), msf(r.p50), msf(r.p95), msf(r.max),
           a->run_p99.n ? 100.0 * (double)pass / (double)a->run_p99.n : 0.0, msf((ns_t)u.mean), msf(u.p99),
           a->early.n ? 100.0 * (double)early / (double)a->early.n : 0.0, a->runs ? a->gov_sum / (double)a->runs : 0.0, a->missed);
}
static void print_s1_head(void)
{
    printf("%-46s | S1 miss permille: %5s %5s %5s %5s | pass%% (<=10) | hog util%% | gov%% | windows/run | wlen mean ms | drift end ms\n", "scenario", "p50", "p90", "max", "mean");
}
static void print_s1(const cfg_t *c, agg_t *a)
{
    stat_t m = stats(&a->run_miss), w = stats(&a->wlen), d = stats(&a->drift);
    size_t pass = 0;
    for (size_t i = 0; i < a->run_miss.n; i++) { pass += a->run_miss.v[i] <= 10; }
    printf("%-46s |                   %5lld %5lld %5lld %5.0f | %6.1f       | %7.1f   | %4.1f | %8.0f    | %9.2f    | %9.2f\n", c->name, (long long)m.p50,
           (long long)m.p90, (long long)m.max, m.mean, a->run_miss.n ? 100.0 * (double)pass / (double)a->run_miss.n : 0.0,
           a->runs ? a->util_sum / (double)a->runs : 0.0, a->runs ? a->gov_sum / (double)a->runs : 0.0,
           a->runs ? (double)a->windows / (double)a->runs : 0.0, msf((ns_t)w.mean), msf(d.p50));
    (void)c;
}

typedef struct { const char *name; dm_t m; } dmcase_t;
static dmcase_t delay_cases(int i)
{
    switch (i) {
    case 0: return (dmcase_t){ "delay 0 (ideal)", DM_ZERO() };
    case 1: return (dmcase_t){ "delay fixed 100 us", DM_FIXED(100 * US) };
    case 2: return (dmcase_t){ "delay fixed 500 us", DM_FIXED(500 * US) };
    case 3: return (dmcase_t){ "delay fixed 1 ms", DM_FIXED(1 * MS) };
    case 4: return (dmcase_t){ "delay fixed 2 ms", DM_FIXED(2 * MS) };
    case 5: return (dmcase_t){ "delay fixed 5 ms", DM_FIXED(5 * MS) };
    case 6: return (dmcase_t){ "delay fixed 10 ms", DM_FIXED(10 * MS) };
    case 7: return (dmcase_t){ "delay uniform 0..10.4 ms (i.i.d.)", DM_UNI(10400 * US) };
    case 8: return (dmcase_t){ "grid 10.38 ms, all timers", DM_GRID(P_OBS, 15 * US, 0, 0) };
    case 9: return (dmcase_t){ "grid 10.38 ms busy only, idle +1 ms", DM_GRID(P_OBS, 15 * US, 1 * MS, 1) };
    case 10: return (dmcase_t){ "host stalls p=0.05 mean 5 ms", DM_STALL(0.05, 5 * MS) };
    case 11: return (dmcase_t){ "tick quantisation 1 ms grid", DM_GRID(1 * MS, 0, 0, 0) };
    case 12: return (dmcase_t){ "delay fixed 6 ms", DM_FIXED(6 * MS) };
    case 13: return (dmcase_t){ "delay fixed 7 ms", DM_FIXED(7 * MS) };
    case 14: return (dmcase_t){ "delay fixed 8 ms", DM_FIXED(8 * MS) };
    }
    return (dmcase_t){ NULL, DM_ZERO() };
}
#define NDELAY 15

static uint64_t parse_seed = 20261210;

static void suite_s2sweep(int runs)
{
    printf("## HOST SIMULATION: S2 (hard, 25%%/100 ms, hog alone, 10 s) vs delivery-delay model, architecture A (existing)\n");
    print_s2_head();
    for (int i = 0; i < NDELAY; i++) {
        dmcase_t d = delay_cases(i);
        cfg_t c = s2cfg(d.name, A_EXIST);
        set_gov(&c, d.m);
        agg_t a;
        run_many(&c, 1, runs, parse_seed, 0, &a);
        print_s2(&c, &a);
        agg_free(&a);
    }
}

static void suite_s1sweep(int runs)
{
    printf("## HOST SIMULATION: S1 (25%%/10 ms, victim 2 ms/10 ms prio 20, hog prio 30) vs governor-timer delay, victim wake-ups ideal\n");
    print_s1_head();
    for (int hard = 0; hard < 2; hard++) {
        for (int i = 0; i < NDELAY; i++) {
            dmcase_t d = delay_cases(i);
            char nm[96];
            snprintf(nm, sizeof nm, "%s | %s", hard ? "hard" : "adaptive", d.name);
            cfg_t c = s1cfg(nm, A_EXIST, hard);
            set_gov(&c, d.m);
            agg_t a;
            run_many(&c, 1, runs, parse_seed, 0, &a);
            print_s1(&c, &a);
            agg_free(&a);
        }
    }
}

static void suite_phases(void)
{
    dm_t m5 = DM_GRID(P_OBS, 0, 1 * MS, 1);
    for (int hard = 0; hard < 2; hard++) {
        printf("M5 S1 %s per phase k/8:", hard ? "hard" : "adaptive");
        for (int ph = 0; ph < 8; ph++) {
            cfg_t c = s1cfg("m5", A_EXIST, hard);
            set_gov(&c, m5);
            c.vic = m5;
            runout_t o;
            run_once(&c, 1, 9, (double)ph / 8.0, &o);
            printf(" %lld", (long long)(o.jobs ? (int64_t)o.misses * 1000 / o.jobs : 0));
            free(o.over.v); free(o.under.v); free(o.early.v); free(o.enflat.v); free(o.tdlat.v); free(o.dsplat.v);
            free(o.wlen.v); free(o.drift.v); free(o.rolllag.v);
        }
        printf("\n");
    }
}

static void suite_validate(int runs)
{
    (void)runs;
    /* the real-governor simulator's models M0, M4, M5, M6 reproduced with the abstract model, phases k/8 */
    printf("## CROSS-VALIDATION against tests/host/sim_enforcement.c (real, unmodified governor core), phases k/8, medians\n");
    printf("%-42s | S1 adaptive/hard permille: real-sim | model | S2 p50/p99 us: real-sim | model\n", "model");
    struct { const char *n; dm_t gov; dm_t vic; const char *r1; const char *r2; } m[4];
    m[0].n = "M0 ideal"; m[0].gov = DM_ZERO(); m[0].vic = DM_ZERO(); m[0].r1 = "0 / 0"; m[0].r2 = "0 / 0";
    m[1].n = "M4 all timers on 10.38 ms grid"; m[1].gov = DM_GRID(P_OBS, 0, 0, 0); m[1].vic = DM_GRID(P_OBS, 0, 0, 0);
    m[1].r1 = "481 / 481"; m[1].r2 = "6140 / 6140";
    m[2].n = "M5 busy grid, 1 ms idle wake"; m[2].gov = DM_GRID(P_OBS, 0, 1 * MS, 1); m[2].vic = DM_GRID(P_OBS, 0, 1 * MS, 1);
    m[2].r1 = "469 / 235"; m[2].r2 = "5150 / 10210";
    m[3].n = "M6 exact governor, victim on busy grid"; m[3].gov = DM_ZERO(); m[3].vic = DM_GRID(P_OBS, 0, 1 * MS, 1);
    m[3].r1 = "107 / 0"; m[3].r2 = "0 / 0";
    for (int i = 0; i < 4; i++) {
        agg_t aa, ah, s2;
        cfg_t ca = s1cfg(m[i].n, A_EXIST, 0), ch = s1cfg(m[i].n, A_EXIST, 1), cs = s2cfg(m[i].n, A_EXIST);
        set_gov(&ca, m[i].gov); set_gov(&ch, m[i].gov); set_gov(&cs, m[i].gov);
        ca.vic = ch.vic = m[i].vic;
        ca.Lg = ch.Lg = cs.Lg = 1;
        run_many(&ca, 1, 8, parse_seed, 1, &aa);
        run_many(&ch, 1, 8, parse_seed, 1, &ah);
        run_many(&cs, 1, 8, parse_seed, 1, &s2);
        stat_t sa = stats(&aa.run_miss), sh = stats(&ah.run_miss), so = stats(&s2.over);
        printf("%-42s | %-12s | %4lld / %-4lld |            %-14s | %lld / %lld\n", m[i].n, m[i].r1, (long long)sa.p50, (long long)sh.p50, m[i].r2,
               (long long)(so.p50 / 1000), (long long)(so.p99 / 1000));
        agg_free(&aa); agg_free(&ah); agg_free(&s2);
    }
    printf("(real-sim values: the baseline table printed by build/host/sim_enforcement, reproduced in HOST_VALIDATION.md; model rows use a 1 ns governor cost like the real sim.)\n");
}

/* Sensitivity to the one kernel behaviour the model cannot settle: does timer_settime() of an ABSOLUTE time already in the
 * past fire at once (the guest kernel sees it at the syscall entry) or does delivery wait on the platform delay again? */
static void suite_rearm(int runs)
{
    printf("## HOST SIMULATION: re-arm semantics. rearm=grid (default, as sim_enforcement.c) vs rearm=immediate (past absolute deadline fires at once)\n");
    print_s1_head();
    dm_t g1 = DM_GRID(P_OBS, 15 * US, 1 * MS, 1);
    int r1 = runs / 4 > 20 ? runs / 4 : 20;
    for (int vic = 0; vic < 2; vic++) {
        for (int hard = 0; hard < 2; hard++) {
            for (int imm = 0; imm < 2; imm++) {
                char nm[110];
                snprintf(nm, sizeof nm, "%s | victim %s | rearm=%s", hard ? "hard" : "adaptive", vic ? "ideal wake" : "busy grid", imm ? "immediate" : "grid");
                cfg_t c = s1cfg(nm, A_EXIST, hard);
                set_gov(&c, g1);
                c.vic = vic ? DM_ZERO() : g1;
                c.rearm_immediate = imm;
                agg_t a;
                run_many(&c, 1, r1, parse_seed, 0, &a);
                print_s1(&c, &a);
                agg_free(&a);
            }
        }
    }
    printf("\n");
    print_s2_head();
    for (int imm = 0; imm < 2; imm++) {
        char nm[110];
        snprintf(nm, sizeof nm, "S2 hard G1 | rearm=%s", imm ? "immediate" : "grid");
        cfg_t c = s2cfg(nm, A_EXIST);
        set_gov(&c, g1);
        c.rearm_immediate = imm;
        agg_t a;
        run_many(&c, 1, runs, parse_seed, 0, &a);
        print_s2(&c, &a);
        agg_free(&a);
    }
}

/* Mechanism selection against the FROZEN S1 event logs (see out/target_s1_regime.txt): which combination of
 *   (a) re-arm of a past-due absolute deadline: via the platform delay / immediate,
 *   (b) budget pulse already decided for delivery: cancelled by the roll's re-arm / still delivered,
 * reproduces: ~2/3 of 10 ms windows with no PULSE and no ENFORCE, ~9.5 ms consumed per window, CPU share ~72 %, window
 * interval p50 ~11 ms / p90 ~19.5 ms, S1 miss ~880-905 permille in BOTH modes. */
static void print_regime_head(void)
{
    printf("%-52s | miss p50 | windows/run | ENFORCE %% | no-PULSE %% | consumed ms | cpu share %% | interval ms p50/p90\n", "scenario (S1 25%/10 ms, governor timers on grid G1)");
}
static void print_regime(const cfg_t *c, agg_t *a)
{
    stat_t m = stats(&a->run_miss), w = stats(&a->wlen), k = stats(&a->cons);
    double sumc = 0, sumw = 0;
    for (size_t i = 0; i < a->cons.n; i++) { sumc += (double)a->cons.v[i]; }
    for (size_t i = 0; i < a->wlen.n; i++) { sumw += (double)a->wlen.v[i]; }
    printf("%-52s | %7lld  | %8.0f    | %8.1f  | %9.1f   | %9.2f   | %9.1f   | %.2f / %.2f\n", c->name, (long long)m.p50,
           a->runs ? (double)a->windows / (double)a->runs : 0.0, a->windows ? 100.0 * (double)a->nenf / (double)a->windows : 0.0,
           a->windows ? 100.0 * (double)a->nopulse / (double)a->windows : 0.0, msf((ns_t)k.mean), sumw > 0 ? 100.0 * sumc / sumw : 0.0, msf(w.p50), msf(w.p90));
}
static void suite_regime(int runs)
{
    printf("## HOST SIMULATION: mechanism selection against the frozen S1 logs (target: miss 881-904, ENFORCE ~33%%, no-PULSE ~67%%, consumed ~9.5 ms, share ~72%%, interval p50 11.0 / p90 19.5 ms)\n");
    print_regime_head();
    dm_t g1 = DM_GRID(P_OBS, 15 * US, 1 * MS, 1);
    dm_t tick = DM_GRID(1 * MS, 0, 0, 0);
    int r1 = runs / 4 > 20 ? runs / 4 : 20;
    /* tm 0: every timer on the busy grid G1; tm 1: CPU-time timers on G1 but CLOCK_MONOTONIC timers only tick-late (1 ms);
     * tm 2: CPU-time timers i.i.d. U[0,10.4] ms late, monotonic tick-late.  tm 1/2 are the "split" hypotheses. */
    static const char *tmn[5] = { "all-G1", "cpu-G1/mon-tick", "cpu-U10.4/mon-tick", "cpu-G1/mon-RELGRID", "cpu-G1/mon-RELGRID+idle" };
    for (int tm = 0; tm < 5; tm++) {
        for (int hard = 1; hard >= 0; hard--) {
            for (int imm = 0; imm < 2; imm++) {
                for (int stale = 0; stale < 2; stale++) {
                    if (tm == 0 && stale) { continue; }
                    char nm[120];
                    snprintf(nm, sizeof nm, "%s | %s | rearm=%s | stale %s", tmn[tm], hard ? "hard" : "adapt", imm ? "imm" : "grid",
                             stale ? "delivered" : "cancelled");
                    cfg_t c = s1cfg(nm, A_EXIST, hard);
                    if (tm == 0) { set_gov(&c, g1); c.vic = g1; }
                    else if (tm <= 2) { c.gov_cpu = tm == 1 ? g1 : DM_UNI(10400 * US); c.gov_mon = tick; c.vic = tick; }
                    else {
                        /* monotonic timers fire one period after they were ARMED (nanosleep(1 ms) -> ~10.3 ms in tickprobe.log);
                         * tm 4 adds the 1 ms idle wake of the other models */
                        dm_t rel = { D_RELGRID, P_OBS, 0, 0, 1 * MS, tm == 4 };
                        c.gov_cpu = g1; c.gov_mon = rel; c.vic = rel;
                    }
                    c.rearm_immediate = imm;
                    c.stale_delivered = stale;
                    agg_t a;
                    run_many(&c, 1, r1, parse_seed, 0, &a);
                    print_regime(&c, &a);
                    agg_free(&a);
                }
            }
        }
    }
}

/* Architecture comparison under the two competing readings of the evidence:
 *   G1 = grid 10.38 ms, busy only, idle +1 ms (matches target S2 p50 5.3 / p99 ~10 ms, and the real-sim M5)
 *   G0 = grid 10.38 ms, busy only, idle +0.2 ms (sensitivity: a faster idle wake-up)                          */
static void suite_arch(int runs)
{
    printf("## HOST SIMULATION: architectures, S2 (hard 25%%/100 ms). Delay model = G1 unless stated.\n");
    print_s2_head();
    dm_t g1 = DM_GRID(P_OBS, 15 * US, 1 * MS, 1);
    dm_t g0 = DM_GRID(P_OBS, 15 * US, 200 * US, 1);
    struct { const char *n; arch_t a; dm_t m; ns_t guard; double gq; ns_t poll, look, margin, sigma; } k[] = {
        { "A  existing, ideal timers (control)", A_EXIST, DM_ZERO(), 0, 0, 0, 0, 0, 0 },
        { "A  existing, G1", A_EXIST, g1, 0, 0, 0, 0, 0, 0 },
        { "A' absolute windows, G1", A_ABS, g1, 0, 0, 0, 0, 0, 0 },
        { "B  hires timers (no quantisation left), G1", A_EXIST, g1, 0, 0, 0, 0, 0, 0 },
        { "C  poll 1 ms, wake on delayed timer, G1", C_POLL, g1, 0, 0, 1 * MS, 0, 0, 0 },
        { "C  poll 1 ms + lookahead 1 ms, G1", C_POLL, g1, 0, 0, 1 * MS, 1 * MS, 0, 0 },
        { "C  spin poller on 2nd CPU 100 us (1 core)", C_SPIN, g1, 0, 0, 100 * US, 0, 0, 0 },
        { "D1 guard G=2 ms, G1", D_GUARD, g1, 2 * MS, 0, 0, 0, 0, 0 },
        { "D1 guard G=5 ms, G1", D_GUARD, g1, 5 * MS, 0, 0, 0, 0, 0 },
        { "D1 guard G=8 ms, G1", D_GUARD, g1, 8 * MS, 0, 0, 0, 0, 0 },
        { "D1 guard G=10.4 ms, G1", D_GUARD, g1, 10400 * US, 0, 0, 0, 0, 0 },
        { "D1 auto guard q=0.99 (cap 11 ms), G1", D_AGUARD, g1, 11 * MS, 0.99, 0, 0, 0, 0 },
        { "D2 phase-locked, margin 1.5 ms, sigma 50 us, G1", D_PLA, g1, 0, 0, 0, 0, 1500 * US, 50 * US },
        { "D2 phase-locked, margin 1.5 ms, sigma 500 us, G1", D_PLA, g1, 0, 0, 0, 0, 1500 * US, 500 * US },
        { "D2 phase-locked, margin 1.5 ms, sigma 2 ms, G1", D_PLA, g1, 0, 0, 0, 0, 1500 * US, 2 * MS },
        { "D2 phase-locked, margin 0.5 ms, sigma 50 us, G0", D_PLA, g0, 0, 0, 0, 0, 500 * US, 50 * US },
        { "D2 phase-locked, margin 1.5 ms, sigma 50 us, G0", D_PLA, g0, 0, 0, 0, 0, 1500 * US, 50 * US },
        { "D2 phase-locked on a NON-grid platform (uniform)", D_PLA, DM_UNI(10400 * US), 0, 0, 0, 0, 1500 * US, 50 * US },
    };
    for (size_t i = 0; i < sizeof k / sizeof k[0]; i++) {
        cfg_t c = s2cfg(k[i].n, k[i].a);
        set_gov(&c, k[i].m);
        if (k[i].a == D_PLA && k[i].m.type == D_UNIFORM) { c.gov_cpu.a = P_OBS; c.gov_mon.idle_wake = 1 * MS; }
        c.guard = k[i].guard; c.gq = k[i].gq; c.poll = k[i].poll; c.poll_look = k[i].look;
        c.pla_margin = k[i].margin; c.pla_sigma = k[i].sigma;
        if (k[i].a == D_PLA && k[i].m.type == D_UNIFORM) {
            /* PLA believes in a grid that is not there: model it with a grid period for prediction only */
            c.gov_cpu.type = D_UNIFORM; c.gov_cpu.a = P_OBS;
        }
        agg_t a;
        run_many(&c, 1, runs, parse_seed, 0, &a);
        print_s2(&c, &a);
        agg_free(&a);
    }
    printf("\n## HOST SIMULATION: architectures, S1 (25%%/10 ms), delay model G1 on governor timers; victim wake-ups on the same busy grid (M6-like) and ideal\n");
    print_s1_head();
    struct { const char *n; arch_t a; int hard; ns_t guard; ns_t margin, sigma; } s[] = {
        { "A  existing", A_EXIST, 0, 0, 0, 0 }, { "A  existing", A_EXIST, 1, 0, 0, 0 },
        { "A' absolute windows", A_ABS, 0, 0, 0, 0 }, { "A' absolute windows", A_ABS, 1, 0, 0, 0 },
        { "D1 guard G=1.5 ms", D_GUARD, 0, 1500 * US, 0, 0 }, { "D1 guard G=1.5 ms", D_GUARD, 1, 1500 * US, 0, 0 },
        { "D1 guard G=8 ms (sized for S2)", D_GUARD, 1, 8 * MS, 0, 0 },
        { "D2 phase-locked m=1.5 ms s=50 us", D_PLA, 1, 0, 1500 * US, 50 * US },
    };
    for (int vic = 0; vic < 2; vic++) {
        for (size_t i = 0; i < sizeof s / sizeof s[0]; i++) {
            char nm[120];
            snprintf(nm, sizeof nm, "%s %s | victim %s", s[i].n, s[i].hard ? "hard" : "adaptive", vic ? "ideal wake" : "on busy grid");
            cfg_t c = s1cfg(nm, s[i].a, s[i].hard);
            set_gov(&c, g1);
            c.vic = vic ? DM_ZERO() : g1;
            c.guard = s[i].guard; c.pla_margin = s[i].margin; c.pla_sigma = s[i].sigma;
            agg_t a;
            run_many(&c, 1, runs / 4 > 20 ? runs / 4 : 20, parse_seed, 0, &a);
            print_s1(&c, &a);
            agg_free(&a);
        }
    }
}

static void suite_drift(int runs)
{
    printf("## HOST SIMULATION: window drift. A = window_start = handling time (acct.c:374); A' = nominal absolute boundaries\n");
    printf("%-46s | windows/run | wlen mean ms | wlen max ms | drift p50 ms | drift max ms | roll lag p50/p99 ms | hog util%% | S2 p99 ms | missed\n", "scenario");
    for (int sc = 0; sc < 2; sc++) {
        for (int i = 0; i < NDELAY; i++) {
            if (i != 0 && i != 3 && i != 5 && i != 7 && i != 9 && i != 10 && i != 11) { continue; }
            for (int arch = 0; arch < 2; arch++) {
                dmcase_t d = delay_cases(i);
                char nm[110];
                snprintf(nm, sizeof nm, "%s %s | %s", sc ? "S1 hard 10ms" : "S2 hard 100ms", arch ? "A'" : "A ", d.name);
                cfg_t c = sc ? s1cfg(nm, arch ? A_ABS : A_EXIST, 1) : s2cfg(nm, arch ? A_ABS : A_EXIST);
                set_gov(&c, d.m);
                agg_t a;
                run_many(&c, 1, sc ? (runs / 4 > 20 ? runs / 4 : 20) : runs / 2, parse_seed, 0, &a);
                stat_t w = stats(&a.wlen), dr = stats(&a.drift), rl = stats(&a.rolllag), o = stats(&a.over);
                printf("%-46s | %8.0f    | %9.2f    | %8.2f    | %9.2f    | %9.2f    | %6.2f / %6.2f     | %6.2f   | %7.2f   | %ld\n", nm,
                       a.runs ? (double)a.windows / (double)a.runs : 0.0, msf((ns_t)w.mean), msf(w.max), msf(dr.p50), msf(dr.max), msf(rl.p50),
                       msf(rl.p99), a.runs ? a.util_sum / (double)a.runs : 0.0, msf(o.p99), a.missed);
                agg_free(&a);
            }
        }
    }
}

static void suite_starve(int runs)
{
    printf("## HOST SIMULATION: governor dispatch starvation (higher-priority thread delays the governor), S2 hard, ideal timer delivery\n");
    print_s2_head();
    struct { const char *n; double p; ns_t mx; dm_t m; } k[] = {
        { "ideal delivery, no starvation", 0, 0, DM_ZERO() },
        { "ideal delivery, p=0.10 delay U[0,0.5 ms]", 0.10, 500 * US, DM_ZERO() },
        { "ideal delivery, p=0.10 delay U[0,2 ms]", 0.10, 2 * MS, DM_ZERO() },
        { "ideal delivery, p=0.50 delay U[0,2 ms]", 0.50, 2 * MS, DM_ZERO() },
        { "ideal delivery, p=1.00 delay U[0,5 ms]", 1.00, 5 * MS, DM_ZERO() },
        { "grid G1, no starvation", 0, 0, DM_GRID(P_OBS, 15 * US, 1 * MS, 1) },
        { "grid G1, p=0.10 delay U[0,2 ms]", 0.10, 2 * MS, DM_GRID(P_OBS, 15 * US, 1 * MS, 1) },
    };
    for (size_t i = 0; i < sizeof k / sizeof k[0]; i++) {
        cfg_t c = s2cfg(k[i].n, A_EXIST);
        set_gov(&c, k[i].m);
        c.starve_p = k[i].p; c.starve_max = k[i].mx;
        agg_t a;
        run_many(&c, 1, runs, parse_seed, 0, &a);
        print_s2(&c, &a);
        agg_free(&a);
    }
}

/* S1 x S2 interaction: one configuration judged on both frozen criteria at once */
static void suite_joint(int runs)
{
    printf("## HOST SIMULATION: S1 x S2 joint view. Same configuration, same delay model G1 (grid, busy only, idle +1 ms)\n");
    printf("%-44s | S1 hard miss p50/max | S1 adaptive miss p50/max | S2 p99 ms (median run) | S2 pass%% | S1 pass%% hard/adaptive | hog under-use at S2 (mean ms)\n", "configuration");
    dm_t g1 = DM_GRID(P_OBS, 15 * US, 1 * MS, 1);
    struct { const char *n; arch_t a; ns_t guard; ns_t margin, sigma; } k[] = {
        { "A existing", A_EXIST, 0, 0, 0 }, { "A' absolute windows", A_ABS, 0, 0, 0 },
        { "D1 guard 2 ms", D_GUARD, 2 * MS, 0, 0 }, { "D1 guard 8 ms", D_GUARD, 8 * MS, 0, 0 },
        { "D2 phase-locked m=1.5 s=50 us", D_PLA, 0, 1500 * US, 50 * US },
    };
    int r1 = runs / 4 > 20 ? runs / 4 : 20;
    for (size_t i = 0; i < sizeof k / sizeof k[0]; i++) {
        cfg_t s2 = s2cfg(k[i].n, k[i].a), h = s1cfg(k[i].n, k[i].a, 1), ad = s1cfg(k[i].n, k[i].a, 0);
        set_gov(&s2, g1); set_gov(&h, g1); set_gov(&ad, g1);
        h.vic = ad.vic = DM_ZERO();
        cfg_t *cc[3] = { &s2, &h, &ad };
        for (int j = 0; j < 3; j++) {
            cc[j]->guard = k[i].guard; cc[j]->pla_margin = k[i].margin; cc[j]->pla_sigma = k[i].sigma;
        }
        agg_t a2, ah, aa;
        run_many(&s2, 1, runs, parse_seed, 0, &a2);
        run_many(&h, 1, r1, parse_seed, 0, &ah);
        run_many(&ad, 1, r1, parse_seed, 0, &aa);
        stat_t rp = stats(&a2.run_p99), mh = stats(&ah.run_miss), ma = stats(&aa.run_miss), un = stats(&a2.under);
        size_t p2 = 0, ph = 0, pa = 0;
        for (size_t q = 0; q < a2.run_p99.n; q++) { p2 += a2.run_p99.v[q] <= 2 * MS; }
        for (size_t q = 0; q < ah.run_miss.n; q++) { ph += ah.run_miss.v[q] <= 10; }
        for (size_t q = 0; q < aa.run_miss.n; q++) { pa += aa.run_miss.v[q] <= 10; }
        printf("%-44s | %5lld / %-5lld        | %5lld / %-5lld            | %8.2f               | %5.1f    | %5.1f / %-5.1f          | %6.2f\n", k[i].n, (long long)mh.p50,
               (long long)mh.max, (long long)ma.p50, (long long)ma.max, msf(rp.p50), 100.0 * (double)p2 / (double)a2.run_p99.n,
               100.0 * (double)ph / (double)ah.run_miss.n, 100.0 * (double)pa / (double)aa.run_miss.n, msf((ns_t)un.mean));
        agg_free(&a2); agg_free(&ah); agg_free(&aa);
    }
}

/* Latency budget: stage-by-stage statistics under the G1 grid model, S2 hard, architecture A */
static void suite_latency(int runs)
{
    printf("## HOST SIMULATION: latency budget stages, S2 hard 25%%/100 ms, architecture A, delay models G1 and ideal\n");
    printf("%-34s | stage 2->4 timer delivery (ms): mean p50 p99 max | stage 4->6 dispatch (ms): mean p99 max | stage 6->9 governor+effect (us): | end-to-end budget exhaustion -> stop (ms): mean p50 p99 max\n", "model");
    struct { const char *n; dm_t m; } k[] = { { "ideal", DM_ZERO() }, { "G1 grid busy-only", DM_GRID(P_OBS, 15 * US, 1 * MS, 1) },
                                              { "starve p=.1 U[0,2ms], ideal", DM_ZERO() } };
    for (size_t i = 0; i < 3; i++) {
        cfg_t c = s2cfg(k[i].n, A_EXIST);
        set_gov(&c, k[i].m);
        if (i == 2) { c.starve_p = 0.10; c.starve_max = 2 * MS; }
        agg_t a;
        run_many(&c, 1, runs, parse_seed, 0, &a);
        stat_t td = stats(&a.tdlat), ds = stats(&a.dsplat), el = stats(&a.enflat);
        printf("%-34s | %8.3f %8.3f %8.3f %8.3f                    | %8.3f %8.3f %8.3f                | %6.0f (L=8 us + dt)      | %8.3f %8.3f %8.3f %8.3f\n", k[i].n,
               msf((ns_t)td.mean), msf(td.p50), msf(td.p99), msf(td.max), msf((ns_t)ds.mean), msf(ds.p99), msf(ds.max), 8.0, msf((ns_t)el.mean), msf(el.p50),
               msf(el.p99), msf(el.max));
        agg_free(&a);
    }
}

/* ------------------------------------------------------------------ self-test */
static int fails;
#define CHECK(cond, ...) do { if (!(cond)) { fails++; fprintf(stderr, "FAIL: " __VA_ARGS__); fprintf(stderr, "\n"); } } while (0)

static int selftest(void)
{
    int n_checks = 0;
    /* T1 frozen percentile rule: n=99, p=99 -> index int(99*99/100+0.5) = 98 -> v[97] */
    {
        ns_t v[99];
        for (int i = 0; i < 99; i++) { v[i] = i + 1; }
        CHECK(pctl(v, 99, 99) == 98, "pctl(99,99) must be the 98th smallest (frozen rule), got %lld", (long long)pctl(v, 99, 99));
        CHECK(pctl(v, 99, 50) == 50, "pctl(99,50) must be 50, got %lld", (long long)pctl(v, 99, 50));
        CHECK(pctl(v, 1, 99) == 1, "pctl(1,99) must clamp to 1");
        n_checks += 3;
    }
    /* T2 no-governor control reproduces the unloaded first second of the target control runs (905 908 905) */
    {
        cfg_t c = s1cfg("control", A_EXIST, 1);
        agg_t a;
        run_many(&c, 0, 4, 1, 0, &a);
        stat_t m = stats(&a.run_miss);
        CHECK(m.p50 >= 895 && m.p50 <= 915, "control miss %lld outside 895..915", (long long)m.p50);
        n_checks++;
        agg_free(&a);
    }
    /* T3 ideal timers: both frozen criteria pass for every in-model architecture that has a cap, hard and adaptive */
    {
        for (int hard = 0; hard < 2; hard++) {
            cfg_t c = s1cfg("ideal s1", A_EXIST, hard);
            agg_t a;
            run_many(&c, 1, 4, 3, 0, &a);
            stat_t m = stats(&a.run_miss);
            CHECK(m.max <= 10, "ideal timers, S1 %s: miss %lld > 10 (the logic would fail S1)", hard ? "hard" : "adaptive", (long long)m.max);
            n_checks++;
            agg_free(&a);
        }
        cfg_t c = s2cfg("ideal s2", A_EXIST);
        agg_t a;
        run_many(&c, 1, 4, 3, 0, &a);
        stat_t o = stats(&a.over);
        CHECK(o.n >= 90 && o.max <= 2 * c.dt, "ideal timers, S2: n=%zu max overshoot %lld ns, expected <= 2 dt (discretisation)", o.n, (long long)o.max);
        n_checks++;
        agg_free(&a);
    }
    /* T4 a fixed delivery delay d produces overshoot == d to within dt + processing (exactness of the delay bookkeeping) */
    {
        cfg_t c = s2cfg("fixed3", A_EXIST);
        set_gov(&c, DM_FIXED(3 * MS));
        agg_t a;
        run_many(&c, 1, 3, 5, 0, &a);
        stat_t o = stats(&a.over);
        CHECK(o.p50 >= 3 * MS - 2 * c.dt && o.max <= 3 * MS + 3 * c.dt, "fixed 3 ms delay: overshoot p50 %lld max %lld not within 3 ms +- 3 dt", (long long)o.p50,
              (long long)o.max);
        n_checks++;
        agg_free(&a);
    }
    /* T5 determinism: same seed, same output */
    {
        cfg_t c = s2cfg("det", A_EXIST);
        set_gov(&c, DM_GRID(P_OBS, 15 * US, 1 * MS, 1));
        agg_t a, b;
        run_many(&c, 1, 3, 77, 0, &a);
        run_many(&c, 1, 3, 77, 0, &b);
        int same = a.over.n == b.over.n && memcmp(a.over.v, b.over.v, a.over.n * sizeof(ns_t)) == 0;
        CHECK(same, "same seed produced different windows");
        n_checks++;
        agg_free(&a); agg_free(&b);
    }
    /* T6 cross-validation against the REAL governor simulator (values from its baseline table, a-priori tolerance +-20 %) */
    {
        dm_t m5 = DM_GRID(P_OBS, 0, 1 * MS, 1);
        cfg_t cs = s2cfg("m5 s2", A_EXIST);
        set_gov(&cs, m5);
        cs.Lg = 1;
        agg_t s2;
        run_many(&cs, 1, 8, 9, 1, &s2);
        stat_t o = stats(&s2.over);
        CHECK(o.p50 >= 4120 * US && o.p50 <= 6180 * US, "M5 S2 p50 %lld us outside real-sim 5150 +-20%%", (long long)(o.p50 / 1000));
        CHECK(o.p99 >= 8170 * US && o.p99 <= 12250 * US, "M5 S2 p99 %lld us outside real-sim 10210 +-20%%", (long long)(o.p99 / 1000));
        agg_free(&s2);
        cfg_t m6 = s1cfg("m6", A_EXIST, 0);
        m6.vic = m5;
        m6.Lg = 1;
        agg_t a6;
        run_many(&m6, 1, 8, 9, 1, &a6);
        stat_t s = stats(&a6.run_miss);
        CHECK(s.p50 >= 86 && s.p50 <= 129, "M6 adaptive S1 %lld outside real-sim 107 +-20%%", (long long)s.p50);
        agg_free(&a6);
        cfg_t m4 = s1cfg("m5 s1h", A_EXIST, 1);
        set_gov(&m4, m5);
        m4.vic = m5;
        m4.Lg = 1;
        agg_t a4;
        run_many(&m4, 1, 8, 9, 1, &a4);
        stat_t h = stats(&a4.run_miss);
        CHECK(h.p50 >= 188 && h.p50 <= 282, "M5 hard S1 %lld outside real-sim 235 +-20%%", (long long)h.p50);
        n_checks += 4;
        agg_free(&a4);
    }
    /* T7 analytic cross-check: i.i.d. uniform delay U[0,Dm]: p99 overshoot = 0.99*Dm; a guard G adds mean undershoot G^2/(2 Dm) */
    {
        cfg_t c = s2cfg("uni", A_EXIST);
        set_gov(&c, DM_UNI(10400 * US));
        agg_t a;
        run_many(&c, 1, 150, 11, 0, &a);
        stat_t o = stats(&a.over);
        CHECK(o.p99 >= 10100 * US && o.p99 <= 10450 * US, "uniform 10.4 ms: pooled p99 %lld us, analytic 10296 us", (long long)(o.p99 / 1000));
        agg_free(&a);
        cfg_t g = s2cfg("uni+guard", D_GUARD);
        set_gov(&g, DM_UNI(10400 * US));
        g.guard = 8 * MS;
        run_many(&g, 1, 150, 11, 0, &a);
        stat_t u = stats(&a.under);
        double analytic = 8.0 * 8.0 / (2.0 * 10.4);
        CHECK(fabs(u.mean / 1e6 - analytic) < 0.25, "guard 8 ms on U[0,10.4]: mean undershoot %.3f ms, analytic %.3f ms", u.mean / 1e6, analytic);
        agg_free(&a);
        n_checks += 2;
    }
    /* T8 the phase-locked design meets S2 only if the grid is learnable (claim recorded in MODEL_RESULTS.md) */
    {
        cfg_t c = s2cfg("pla", D_PLA);
        set_gov(&c, DM_GRID(P_OBS, 15 * US, 1 * MS, 1));
        c.pla_margin = 1500 * US;
        c.pla_sigma = 50 * US;
        agg_t a;
        run_many(&c, 1, 40, 13, 0, &a);
        stat_t r = stats(&a.run_p99);
        CHECK(r.max <= 2 * MS, "phase-locked, learnable grid: worst run p99 %lld us > 2000", (long long)(r.max / 1000));
        agg_free(&a);
        cfg_t d = s2cfg("pla-blind", D_PLA);
        set_gov(&d, DM_GRID(P_OBS, 15 * US, 1 * MS, 1));
        d.pla_margin = 1500 * US;
        d.pla_sigma = 3 * MS; /* the predictor does not know the phase */
        run_many(&d, 1, 40, 13, 0, &a);
        stat_t b = stats(&a.run_p99);
        CHECK(b.p50 > 2 * MS, "phase-locked with an unknown phase must NOT pass S2 (median run p99 %lld us)", (long long)(b.p50 / 1000));
        agg_free(&a);
        n_checks += 2;
    }
    /* T9 the re-arm semantics switch changes the outcome in the direction claimed (guards the switch from silently doing nothing) */
    {
        dm_t g1 = DM_GRID(P_OBS, 0, 1 * MS, 1);
        cfg_t c = s1cfg("rearm", A_EXIST, 1);
        set_gov(&c, g1);
        c.vic = g1;
        c.Lg = 1;
        agg_t a, b;
        run_many(&c, 1, 8, 9, 1, &a);
        c.rearm_immediate = 1;
        run_many(&c, 1, 8, 9, 1, &b);
        stat_t x = stats(&a.run_miss), y = stats(&b.run_miss);
        CHECK(x.p50 != y.p50 || x.max != y.max, "rearm_immediate has no effect on S1 hard under M5 (switch is dead code?)");
        agg_free(&a); agg_free(&b);
        n_checks++;
    }
    /* T10 the stale-pulse switch must matter under split timers (CPU timers late, monotonic tick-late) */
    {
        cfg_t c = s1cfg("split", A_EXIST, 1);
        c.gov_cpu = DM_GRID(P_OBS, 0, 1 * MS, 1);
        c.gov_mon = DM_GRID(1 * MS, 0, 0, 0);
        c.vic = c.gov_mon;
        agg_t a, b;
        run_many(&c, 1, 8, 9, 1, &a);
        c.stale_delivered = 1;
        run_many(&c, 1, 8, 9, 1, &b);
        CHECK(a.nenf != b.nenf, "stale_delivered has no effect on the number of enforced windows (switch is dead code?)");
        CHECK(a.nopulse > 0 && a.nopulse > b.nopulse, "split timers: windows without any PULSE must exist and drop when stale pulses are delivered");
        agg_free(&a); agg_free(&b);
        n_checks += 2;
    }
    printf("tfmodel selftest: %d checks, %d failures: %s\n", n_checks, fails, fails == 0 ? "PASS" : "FAIL");
    return fails == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
    const char *suite = NULL;
    int runs = 0, do_self = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--selftest") == 0) { do_self = 1; }
        else if (strcmp(argv[i], "--suite") == 0 && i + 1 < argc) { suite = argv[++i]; }
        else if (strcmp(argv[i], "--runs") == 0 && i + 1 < argc) { runs = atoi(argv[++i]); }
        else if (strcmp(argv[i], "--seed") == 0 && i + 1 < argc) { parse_seed = strtoull(argv[++i], NULL, 10); }
        else { fprintf(stderr, "usage: %s --selftest | --suite validate|s2sweep|s1sweep|arch|drift|starve|joint|latency|rearm|regime|all [--runs N] [--seed S]\n", argv[0]); return 2; }
    }
    if (do_self) { return selftest(); }
    if (suite == NULL) { fprintf(stderr, "nothing to do\n"); return 2; }
    printf("tfmodel HOST SIMULATION (not QNX measurements). seed=%llu runs=%d dt=10us\n\n", (unsigned long long)parse_seed, runs);
    int all = strcmp(suite, "all") == 0;
    if (runs <= 0) { runs = 200; }
    if (!strcmp(suite, "phases")) { suite_phases(); }
    if (all || !strcmp(suite, "validate")) { suite_validate(runs); printf("\n"); }
    if (all || !strcmp(suite, "s2sweep")) { suite_s2sweep(runs); printf("\n"); }
    if (all || !strcmp(suite, "s1sweep")) { suite_s1sweep(runs / 4 > 20 ? runs / 4 : 20); printf("\n"); }
    if (all || !strcmp(suite, "arch")) { suite_arch(runs); printf("\n"); }
    if (all || !strcmp(suite, "drift")) { suite_drift(runs); printf("\n"); }
    if (all || !strcmp(suite, "starve")) { suite_starve(runs); printf("\n"); }
    if (all || !strcmp(suite, "joint")) { suite_joint(runs); printf("\n"); }
    if (all || !strcmp(suite, "latency")) { suite_latency(runs); printf("\n"); }
    if (all || !strcmp(suite, "rearm")) { suite_rearm(runs); printf("\n"); }
    if (all || !strcmp(suite, "regime")) { suite_regime(runs); printf("\n"); }
    return 0;
}
