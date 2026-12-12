/* p2_core.h - pure logic of timer_probe2: strict argument parsing, CPU run-mask, nearest-rank percentile, the safety
 * limits the target program enforces.  No QNX header: compiled and tested on the host (test_p2_core.c) and used unchanged by
 * timer_probe2.c.  Nothing here proves anything about QNX behaviour.
 */
#ifndef P2_CORE_H
#define P2_CORE_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef enum {
    P2_CPU_XPROC = 0, /* Probe 1: timer on ANOTHER process's CPU-time clock (what the governor does) */
    P2_MONO = 1,      /* Probe 2a: CLOCK_MONOTONIC absolute timer, default configuration */
    P2_MONO_HRT = 2   /* Probe 2b: CLOCK_MONOTONIC timer with TIMER_TOLERANCE (documented HRT configuration) */
} p2_probe_t;

typedef enum { P2_LOAD_IDLE = 0, P2_LOAD_SPIN = 1 } p2_load_t;

typedef struct {
    p2_probe_t probe;
    p2_load_t load;
    int spinner_cpu;  /* -1 = no pinning, else 0..ncpu-1 */
    int receiver_cpu; /* -1 = no pinning, else 0..ncpu-1 */
    int exits;        /* 1 = add a 1 ms periodic waker thread (frequent timer programming and kernel entries) */
    int limit_s;      /* hard stop, 20..600 */
    int allow_hrt;    /* the explicit flag that stands for the user's separate approval of the HRT variant */
    char label[48];
} p2_cfg_t;

#define P2_LIMIT_MIN 20
#define P2_LIMIT_MAX 600
#define P2_MAX_CPUS 8
#define P2_MAX_SAMPLES 128

static inline int p2_label_ok(const char *s)
{
    size_t n = s == NULL ? 0 : strlen(s);
    if (n == 0 || n >= 48) {
        return 0;
    }
    for (size_t i = 0; i < n; i++) {
        char c = s[i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-')) {
            return 0;
        }
    }
    return 1;
}

static inline int p2_parse_int(const char *s, int lo, int hi, int *out)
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

/* argv[0] is skipped. Returns 0 on success, else fills err (a reason, never silent). Every option is required to appear at most
 * once; unknown options are rejected. Defaults: idle, no pinning, no waker, limit 60. */
static inline int p2_parse(int argc, char **argv, p2_cfg_t *c, char *err, size_t errn)
{
    int seen_probe = 0, seen_load = 0, seen_label = 0, seen_sp = 0, seen_rc = 0, seen_lim = 0;
    memset(c, 0, sizeof *c);
    c->spinner_cpu = -1;
    c->receiver_cpu = -1;
    c->limit_s = 60;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        const char *v = (i + 1 < argc) ? argv[i + 1] : NULL;
        if (strcmp(a, "--probe") == 0) {
            if (seen_probe++ || v == NULL) { snprintf(err, errn, "--probe needs one value, given once"); return 1; }
            if (strcmp(v, "cpu-xproc") == 0) c->probe = P2_CPU_XPROC;
            else if (strcmp(v, "mono") == 0) c->probe = P2_MONO;
            else if (strcmp(v, "mono-hrt") == 0) c->probe = P2_MONO_HRT;
            else { snprintf(err, errn, "unknown probe '%s'", v); return 1; }
            i++;
        } else if (strcmp(a, "--load") == 0) {
            if (seen_load++ || v == NULL) { snprintf(err, errn, "--load needs one value, given once"); return 1; }
            if (strcmp(v, "idle") == 0) c->load = P2_LOAD_IDLE;
            else if (strcmp(v, "spin") == 0) c->load = P2_LOAD_SPIN;
            else { snprintf(err, errn, "unknown load '%s'", v); return 1; }
            i++;
        } else if (strcmp(a, "--spinner-cpu") == 0) {
            if (seen_sp++ || v == NULL || !p2_parse_int(v, 0, P2_MAX_CPUS - 1, &c->spinner_cpu)) { snprintf(err, errn, "--spinner-cpu needs 0..%d, given once", P2_MAX_CPUS - 1); return 1; }
            i++;
        } else if (strcmp(a, "--receiver-cpu") == 0) {
            if (seen_rc++ || v == NULL || !p2_parse_int(v, 0, P2_MAX_CPUS - 1, &c->receiver_cpu)) { snprintf(err, errn, "--receiver-cpu needs 0..%d, given once", P2_MAX_CPUS - 1); return 1; }
            i++;
        } else if (strcmp(a, "--limit") == 0) {
            if (seen_lim++ || v == NULL || !p2_parse_int(v, P2_LIMIT_MIN, P2_LIMIT_MAX, &c->limit_s)) { snprintf(err, errn, "--limit needs %d..%d, given once", P2_LIMIT_MIN, P2_LIMIT_MAX); return 1; }
            i++;
        } else if (strcmp(a, "--label") == 0) {
            if (seen_label++ || v == NULL || !p2_label_ok(v)) { snprintf(err, errn, "--label needs 1..47 chars of [A-Za-z0-9_-], given once"); return 1; }
            snprintf(c->label, sizeof c->label, "%s", v);
            i++;
        } else if (strcmp(a, "--exits") == 0) {
            if (c->exits++) { snprintf(err, errn, "--exits given twice"); return 1; }
        } else if (strcmp(a, "--allow-hrt") == 0) {
            if (c->allow_hrt++) { snprintf(err, errn, "--allow-hrt given twice"); return 1; }
        } else {
            snprintf(err, errn, "unknown or incomplete option '%s'", a);
            return 1;
        }
    }
    if (!seen_probe) { snprintf(err, errn, "--probe is required"); return 1; }
    if (!seen_label) { snprintf(err, errn, "--label is required"); return 1; }
    if (c->probe == P2_CPU_XPROC && c->load != P2_LOAD_SPIN) {
        /* a sleeping process accumulates no CPU time: such a timer would never fire (by construction, not a finding) */
        snprintf(err, errn, "cpu-xproc needs --load spin (an idle process never reaches a CPU-time budget)");
        return 1;
    }
    if (c->probe == P2_MONO_HRT && !c->allow_hrt) {
        snprintf(err, errn, "mono-hrt needs --allow-hrt (it stands for a separate user approval of the high-resolution variant)");
        return 1;
    }
    if (c->probe != P2_MONO_HRT && c->allow_hrt) {
        snprintf(err, errn, "--allow-hrt is only meaningful with --probe mono-hrt");
        return 1;
    }
    if (c->load == P2_LOAD_IDLE && c->spinner_cpu >= 0) {
        snprintf(err, errn, "--spinner-cpu needs --load spin");
        return 1;
    }
    if (c->exits && c->load != P2_LOAD_SPIN) {
        snprintf(err, errn, "--exits needs --load spin (it is a variant of the busy condition)");
        return 1;
    }
    return 0;
}

/* Run-mask for one CPU: bit n set means "may run on CPU n". cpu must be 0..ncpu-1, ncpu 1..P2_MAX_CPUS. Returns 0 if invalid. */
static inline uint32_t p2_runmask(int cpu, int ncpu)
{
    if (ncpu < 1 || ncpu > P2_MAX_CPUS || cpu < 0 || cpu >= ncpu) {
        return 0;
    }
    return (uint32_t)1u << cpu;
}

/* Nearest-rank percentile on an ascending array: index = min(n-1, n*p/100), the convention used by the earlier diagnostics. */
static inline int64_t p2_pct(const int64_t *sorted, int n, int p)
{
    if (n <= 0) {
        return 0;
    }
    int idx = (int)(((int64_t)n * p) / 100);
    if (idx > n - 1) {
        idx = n - 1;
    }
    return sorted[idx];
}

/* In-place ascending sort (insertion; n <= P2_MAX_SAMPLES * 4). Returns 0, or 1 if n is out of range. */
static inline int p2_sort(int64_t *v, int n)
{
    if (n < 0 || n > P2_MAX_SAMPLES * 4) {
        return 1;
    }
    for (int i = 1; i < n; i++) {
        int64_t x = v[i];
        int j = i - 1;
        while (j >= 0 && v[j] > x) {
            v[j + 1] = v[j];
            j--;
        }
        v[j + 1] = x;
    }
    return 0;
}

/* Lateness in ns of a receipt against its scheduled absolute target. Negative values (early) are kept, never clamped. */
static inline int64_t p2_lateness(int64_t receipt_ns, int64_t target_ns)
{
    return receipt_ns - target_ns;
}

/* CPU-clock overshoot in ns: how much more CPU time the target accumulated between arming and receipt than the budget. */
static inline int64_t p2_cpu_overshoot(int64_t cpu_at_arm_ns, int64_t cpu_at_receipt_ns, int64_t budget_ns)
{
    return (cpu_at_receipt_ns - cpu_at_arm_ns) - budget_ns;
}

#endif /* P2_CORE_H */
