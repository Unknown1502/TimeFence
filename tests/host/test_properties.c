/* Randomised property tests for the command parser and the accounting engine.
 *
 * THIS IS NOT COVERAGE-GUIDED FUZZING. No fuzzing engine (libFuzzer/AFL++) is installed on the
 * development host, so this is a deterministic pseudo-random generator driven from a seed. It
 * is still valuable under ASan/UBSan: inputs are exact-size heap blocks so any read past `len` is
 * caught, and every property is checked on every input.
 *
 *   TF_FUZZ_SEED=<n>   seed (default fixed, printed at start so any failure is reproducible)
 *   TF_FUZZ_ITERS=<n>  iterations per property (default 200000; `make fuzz` uses a much larger value)
 *
 * Properties:
 *  P1 parser, arbitrary bytes: never crashes; result is OK xor (out all-zero and printable error);
 *     canaries around the error buffer are intact; NUL/illegal byte => never OK.
 *  P2 parser, NUL-terminated entry point agrees with the length-delimited one.
 *  P3 round trip: a command generated from a known model parses to exactly that model
 *     (independent oracle: values come from the generator, not from re-parsing).
 *  P4 mutated valid commands: universal properties still hold.
 *  P5 engine: random operation sequences keep every invariant, and a rejected operation changes
 *     nothing (byte-for-byte).
 */
#include <stdlib.h>
#include <string.h>

#include "timefence/acct.h"
#include "timefence/budget.h"
#include "timefence/config.h"
#include "tf_test.h"

/* ---------------------------------------------------------------- PRNG */

static uint64_t g_state;

static uint64_t rnd(void) /* xorshift64* */
{
    g_state ^= g_state >> 12;
    g_state ^= g_state << 25;
    g_state ^= g_state >> 27;
    return g_state * 0x2545F4914F6CDD1Dull;
}

static uint32_t rn(uint32_t n) /* uniform-ish in [0, n), n > 0 */
{
    return (uint32_t)(rnd() >> 33) % n;
}

static uint64_t env_u64(const char *name, uint64_t dflt)
{
    const char *v = getenv(name);
    if (v == NULL || *v == '\0') {
        return dflt;
    }
    char *end = NULL;
    unsigned long long x = strtoull(v, &end, 10);
    return (end != NULL && *end == '\0') ? (uint64_t)x : dflt;
}

/* ----------------------------------------------------- failure context */

static uint64_t g_seed, g_iter;
static uint64_t g_inputs, g_parsed_ok, g_rejected, g_engine_ops, g_engine_rejected;
static const unsigned char *g_in;
static size_t g_in_len;

static void dump_input(void)
{
    fprintf(stderr, "  seed=%llu iter=%llu len=%zu input=\"", (unsigned long long)g_seed, (unsigned long long)g_iter,
            g_in_len);
    for (size_t i = 0; i < g_in_len; i++) {
        unsigned char c = g_in[i];
        if (c >= 0x20 && c <= 0x7e && c != '"' && c != '\\') {
            fputc((int)c, stderr);
        } else {
            fprintf(stderr, "\\x%02x", (unsigned)c);
        }
    }
    fprintf(stderr, "\"\n");
}

#define PROP(cond, msg)                                                        \
    do {                                                                       \
        tf_checks++;                                                           \
        if (!(cond)) {                                                         \
            tf_failures++;                                                     \
            fprintf(stderr, "%s:%d: property violated: %s\n", __FILE__, __LINE__, msg); \
            dump_input();                                                      \
            if (tf_failures > 20) {                                            \
                fprintf(stderr, "too many failures, stopping\n");              \
                exit(1);                                                       \
            }                                                                  \
        }                                                                      \
    } while (0)

/* ------------------------------------------------- universal parser checks */

static bool legal_byte(unsigned char c)
{
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || (c >= 0x21 && c <= 0x7e);
}

static bool all_zero(const void *p, size_t n)
{
    const unsigned char *b = p;
    for (size_t i = 0; i < n; i++) {
        if (b[i] != 0) {
            return false;
        }
    }
    return true;
}

static void check_ok_command(const tf_cmd_t *c)
{
    PROP(c->kind >= TF_CMD_CREATE && c->kind <= TF_CMD_JOIN, "OK result has a real kind");
    PROP(tf_name_valid(c->name), "OK result has a valid name");
    if (c->has_budget) {
        PROP(c->budget_bp >= 1 && c->budget_bp <= TF_BP_FULL, "budget in range");
    } else {
        PROP(c->budget_bp == 0, "absent budget is zero");
    }
    if (c->has_window) {
        PROP(c->window_ns > 0, "window nonzero");
    } else {
        PROP(c->window_ns == 0, "absent window is zero");
    }
    if (c->has_pid) {
        PROP(c->pid > 0, "pid positive");
    } else {
        PROP(c->pid == 0, "absent pid is zero");
    }
    PROP(c->mode == TF_MODE_ADAPTIVE || c->mode == TF_MODE_HARD, "mode valid");
    PROP(c->has_mode || c->mode == TF_MODE_ADAPTIVE, "default mode is adaptive");
    switch (c->kind) {
    case TF_CMD_CREATE:
        PROP(c->has_budget && c->has_window && !c->has_pid, "create fields");
        break;
    case TF_CMD_MODIFY:
        PROP((c->has_budget || c->has_window || c->has_mode) && !c->has_pid, "modify fields");
        break;
    case TF_CMD_REMOVE:
        PROP(!c->has_budget && !c->has_window && !c->has_mode && !c->has_pid, "remove has no fields");
        break;
    case TF_CMD_JOIN:
        PROP(c->has_pid && !c->has_budget && !c->has_window && !c->has_mode, "join fields");
        break;
    case TF_CMD_NONE:
        PROP(false, "unreachable");
        break;
    }
}

/* Run one input through both entry points and check everything. `data` must be an exact-size
 * heap block (may be NULL only when len == 0). */
static void check_input(const unsigned char *data, size_t len, size_t errlen)
{
    enum { CANARY = 8 };
    g_in = data;
    g_in_len = len;

    bool has_nul = false, has_illegal = false;
    for (size_t i = 0; i < len; i++) {
        has_nul |= data[i] == 0;
        has_illegal |= !legal_byte(data[i]) && data[i] != 0;
    }

    unsigned char *eb = malloc(errlen + CANARY);
    PROP(eb != NULL, "malloc");
    if (eb == NULL) {
        return;
    }
    memset(eb, 0xA5, errlen + CANARY);
    tf_cmd_t c;
    memset(&c, 0xEE, sizeof c);
    tf_status_t st = tf_cmd_parse_buf((const char *)data, len, &c, (char *)eb, errlen);

    for (size_t i = 0; i < CANARY; i++) {
        PROP(eb[errlen + i] == 0xA5, "error buffer overrun");
    }
    if (errlen > 0) {
        size_t n = 0;
        while (n < errlen && eb[n] != 0) {
            n++;
        }
        PROP(n < errlen, "error text NUL-terminated within errlen");
        for (size_t i = 0; i < n; i++) {
            PROP(eb[i] >= 0x20 && eb[i] <= 0x7e, "error text printable ASCII");
        }
        PROP(st == TF_OK ? n == 0 : n > 0 || errlen == 1, "error text present iff failure");
    } else {
        PROP(eb[0] == 0xA5, "errlen 0 leaves buffer untouched");
    }

    g_inputs++;
    if (st == TF_OK) {
        g_parsed_ok++;
        PROP(!has_nul && !has_illegal, "input with NUL/illegal byte must never parse");
        PROP(len > 0 && len < TF_CMD_MAX_LEN, "length bounds");
        check_ok_command(&c);
    } else {
        g_rejected++;
        PROP(st == TF_EINVAL || st == TF_ERANGE, "only EINVAL/ERANGE from the parser");
        PROP(all_zero(&c, sizeof c) && c.kind == TF_CMD_NONE, "failed parse leaves out all-zero");
    }
    if (has_nul || has_illegal || len == 0 || len >= TF_CMD_MAX_LEN) {
        PROP(st != TF_OK, "illegal input rejected");
    }

    /* P2: the NUL-terminated entry point must agree where it is defined (no NUL inside). */
    if (!has_nul && len < TF_CMD_MAX_LEN) {
        char *s = malloc(len + 1);
        PROP(s != NULL, "malloc");
        if (s != NULL) {
            memcpy(s, data, len);
            s[len] = '\0';
            tf_cmd_t c2;
            char err2[96];
            tf_status_t st2 = tf_cmd_parse(s, &c2, err2, sizeof err2);
            PROP(st2 == st, "tf_cmd_parse agrees with tf_cmd_parse_buf (status)");
            if (st == TF_OK && st2 == TF_OK) {
                PROP(memcmp(&c, &c2, sizeof c) == 0, "tf_cmd_parse agrees with tf_cmd_parse_buf (value)");
            }
            free(s);
        }
    }
    free(eb);
}

static const size_t ERRLENS[] = { 0, 1, 2, 8, 33, 96 };

/* ------------------------------------------------------------ P1 raw bytes */

static const char TOKEN_ALPHABET[] = "createmodifyremovejoinbudgetwindowmodepid=%.0123456789 msunsadaptivehardAI_-\t\n\r";

static void p1_random_bytes(uint64_t iters)
{
    for (g_iter = 0; g_iter < iters; g_iter++) {
        size_t len = rn(10) == 0 ? rn(600) : rn(80);
        unsigned char *d = malloc(len ? len : 1);
        PROP(d != NULL, "malloc");
        if (d == NULL) {
            return;
        }
        uint32_t style = rn(4);
        for (size_t i = 0; i < len; i++) {
            switch (style) {
            case 0: /* uniform bytes */
                d[i] = (unsigned char)rn(256);
                break;
            case 1: /* mostly grammar characters */
                d[i] = (unsigned char)TOKEN_ALPHABET[rn((uint32_t)sizeof TOKEN_ALPHABET - 1)];
                break;
            case 2: /* grammar with occasional garbage */
                d[i] = rn(12) == 0 ? (unsigned char)rn(256) : (unsigned char)TOKEN_ALPHABET[rn((uint32_t)sizeof TOKEN_ALPHABET - 1)];
                break;
            default: /* digits and separators: numeric edge cases */
                d[i] = (unsigned char)("0123456789.%= \t"[rn(14)]);
                break;
            }
        }
        check_input(d, len, ERRLENS[rn(sizeof ERRLENS / sizeof ERRLENS[0])]);
        free(d);
    }
}

/* ----------------------------------------- command generator (model + text) */

static const struct {
    const char *suffix;
    uint64_t mult;
} UNITS[] = { { "ns", 1 }, { "us", 1000 }, { "ms", 1000000 }, { "s", 1000000000 } };

struct gtext {
    char s[TF_CMD_MAX_LEN + 8];
    size_t n;
};

static void app(struct gtext *g, const char *t)
{
    size_t l = strlen(t);
    if (g->n + l < sizeof g->s - 1) {
        memcpy(g->s + g->n, t, l);
        g->n += l;
        g->s[g->n] = '\0';
    }
}

static void app_u(struct gtext *g, uint64_t v)
{
    char t[32];
    size_t i = sizeof t - 1;
    t[i] = '\0';
    do {
        t[--i] = (char)('0' + v % 10);
        v /= 10;
    } while (v != 0);
    app(g, t + i);
}

static void app_ws(struct gtext *g)
{
    static const char *const W[] = { " ", "  ", "\t", " \t ", "   " };
    app(g, W[rn(5)]);
}

static void gen_name(char *out)
{
    static const char A[] = "abcxyzABCXYZ019_-";
    uint32_t n = 1 + rn(TF_NAME_MAX - 1);
    for (uint32_t i = 0; i < n; i++) {
        uint32_t k = rn((uint32_t)sizeof A - 1);
        out[i] = (i == 0 && A[k] == '-') ? '_' : A[k]; /* first char must not be '-' */
    }
    out[n] = '\0';
}

static void gen_pct(struct gtext *g, uint32_t bp)
{
    if (rn(4) == 0) {
        app(g, "00"); /* leading zeros are legal */
    }
    app_u(g, bp / 100);
    uint32_t frac = bp % 100;
    uint32_t form = rn(3);
    if (frac == 0 && form == 0) {
        /* bare integer */
    } else if (frac % 10 == 0 && form != 2) {
        app(g, ".");
        app_u(g, frac / 10);
    } else {
        app(g, ".");
        if (frac < 10) {
            app(g, "0");
        }
        app_u(g, frac);
    }
    if (rn(3) == 0) {
        app(g, "%");
    }
}

/* Builds a command and the exact model it must parse to. */
static void gen_valid(struct gtext *g, tf_cmd_t *model)
{
    memset(g, 0, sizeof *g);
    memset(model, 0, sizeof *model);
    model->mode = TF_MODE_ADAPTIVE;
    uint32_t k = rn(4);
    char name[TF_NAME_MAX];
    gen_name(name);
    memcpy(model->name, name, strlen(name) + 1);

    /* each field is emitted as a "key=value" fragment, then the fragments are shuffled */
    struct gtext frag[3];
    int nfrag = 0;
    memset(frag, 0, sizeof frag);
    bool want_budget = false, want_window = false, want_mode = false;
    switch (k) {
    case 0:
        model->kind = TF_CMD_CREATE;
        want_budget = want_window = true;
        want_mode = rn(2) == 0;
        break;
    case 1:
        model->kind = TF_CMD_MODIFY;
        while (!want_budget && !want_window && !want_mode) {
            want_budget = rn(2) == 0;
            want_window = rn(2) == 0;
            want_mode = rn(2) == 0;
        }
        break;
    case 2:
        model->kind = TF_CMD_REMOVE;
        break;
    default:
        model->kind = TF_CMD_JOIN;
        model->has_pid = true;
        model->pid = (int32_t)(1 + rn(0x7fffffffu));
        app(&frag[nfrag], "pid=");
        app_u(&frag[nfrag], (uint64_t)model->pid);
        nfrag++;
        break;
    }
    if (want_budget) {
        model->has_budget = true;
        model->budget_bp = 1 + rn(TF_BP_FULL);
        app(&frag[nfrag], "budget=");
        gen_pct(&frag[nfrag], model->budget_bp);
        nfrag++;
    }
    if (want_window) {
        model->has_window = true;
        uint32_t u = rn(4);
        uint64_t max_n = UINT64_MAX / UNITS[u].mult;
        uint64_t n;
        switch (rn(4)) { /* mix small values with ones right at the overflow boundary */
        case 0:
            n = max_n;
            break;
        case 1:
            n = max_n - rn(3);
            break;
        case 2:
            n = 1 + rnd() % 100000;
            break;
        default:
            n = 1 + rnd() % max_n;
            break;
        }
        model->window_ns = n * UNITS[u].mult;
        app(&frag[nfrag], "window=");
        app_u(&frag[nfrag], n);
        app(&frag[nfrag], UNITS[u].suffix);
        nfrag++;
    }
    if (want_mode) {
        model->has_mode = true;
        model->mode = rn(2) == 0 ? TF_MODE_ADAPTIVE : TF_MODE_HARD;
        app(&frag[nfrag], model->mode == TF_MODE_HARD ? "mode=hard" : "mode=adaptive");
        nfrag++;
    }
    for (int i = nfrag - 1; i > 0; i--) { /* Fisher-Yates */
        int j = (int)rn((uint32_t)i + 1);
        struct gtext t = frag[i];
        frag[i] = frag[j];
        frag[j] = t;
    }
    if (rn(3) == 0) {
        app_ws(g);
    }
    app(g, model->kind == TF_CMD_CREATE   ? "create"
           : model->kind == TF_CMD_MODIFY ? "modify"
           : model->kind == TF_CMD_REMOVE ? "remove"
                                          : "join");
    app_ws(g);
    app(g, name);
    for (int i = 0; i < nfrag; i++) {
        app_ws(g);
        app(g, frag[i].s);
    }
    switch (rn(5)) {
    case 0:
        app(g, "\n");
        break;
    case 1:
        app(g, "\r\n");
        break;
    case 2:
        app_ws(g);
        break;
    default:
        break;
    }
}

/* ------------------------------------------------------------ P3 round trip */

static void p3_round_trip(uint64_t iters)
{
    for (g_iter = 0; g_iter < iters; g_iter++) {
        struct gtext g;
        tf_cmd_t model, got;
        char err[96];
        gen_valid(&g, &model);
        unsigned char *d = malloc(g.n);
        PROP(d != NULL, "malloc");
        if (d == NULL) {
            return;
        }
        memcpy(d, g.s, g.n);
        g_in = d;
        g_in_len = g.n;
        tf_status_t st = tf_cmd_parse_buf((const char *)d, g.n, &got, err, sizeof err);
        PROP(st == TF_OK, "generated valid command must parse");
        if (st == TF_OK) {
            PROP(memcmp(&got, &model, sizeof got) == 0 || (got.kind == model.kind && strcmp(got.name, model.name) == 0 &&
                                                          got.has_budget == model.has_budget && got.budget_bp == model.budget_bp &&
                                                          got.has_window == model.has_window && got.window_ns == model.window_ns &&
                                                          got.has_mode == model.has_mode && got.mode == model.mode &&
                                                          got.has_pid == model.has_pid && got.pid == model.pid),
                 "parsed command equals the generator's model");
        }
        check_input(d, g.n, ERRLENS[rn(sizeof ERRLENS / sizeof ERRLENS[0])]);
        free(d);
    }
}

/* ----------------------------------------------------------- P4 mutations */

static void p4_mutations(uint64_t iters)
{
    for (g_iter = 0; g_iter < iters; g_iter++) {
        struct gtext g;
        tf_cmd_t model;
        gen_valid(&g, &model);
        unsigned char buf[TF_CMD_MAX_LEN + 16];
        size_t n = g.n;
        memcpy(buf, g.s, n);
        uint32_t muts = 1 + rn(3);
        for (uint32_t m = 0; m < muts; m++) {
            switch (rn(6)) {
            case 0: /* flip a byte */
                if (n > 0) {
                    buf[rn((uint32_t)n)] = (unsigned char)rn(256);
                }
                break;
            case 1: /* delete a byte */
                if (n > 0) {
                    size_t at = rn((uint32_t)n);
                    memmove(buf + at, buf + at + 1, n - at - 1);
                    n--;
                }
                break;
            case 2: /* insert a random byte */
                if (n < sizeof buf - 1) {
                    size_t at = rn((uint32_t)n + 1);
                    memmove(buf + at + 1, buf + at, n - at);
                    buf[at] = (unsigned char)rn(256);
                    n++;
                }
                break;
            case 3: /* truncate */
                n = rn((uint32_t)n + 1);
                break;
            case 4: /* duplicate a chunk */
                if (n > 1 && n * 2 < sizeof buf) {
                    size_t at = rn((uint32_t)n), l = 1 + rn((uint32_t)(n - at));
                    memmove(buf + at + l, buf + at, n - at);
                    memcpy(buf + at, buf + at + l, l);
                    n += l;
                }
                break;
            default: /* swap a digit for a boundary-ish character */
                if (n > 0) {
                    buf[rn((uint32_t)n)] = (unsigned char)("0=.%-+ \tx9"[rn(10)]);
                }
                break;
            }
        }
        unsigned char *d = malloc(n ? n : 1);
        PROP(d != NULL, "malloc");
        if (d == NULL) {
            return;
        }
        if (n > 0) {
            memcpy(d, buf, n);
        }
        check_input(d, n, ERRLENS[rn(sizeof ERRLENS / sizeof ERRLENS[0])]);
        free(d);
    }
}

/* ------------------------------------------------------- P5 engine ops */

static tf_acct_t E, ESNAP;

static void engine_invariants(void)
{
    PROP(tf_acct_committed_bp(&E) <= TF_BP_FULL, "committed budget never exceeds 100%");
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        const tf_partition_t *p = &E.parts[i];
        if (!p->in_use) {
            PROP(all_zero(p, sizeof *p), "unused slot is all zero");
            continue;
        }
        PROP(tf_name_valid(p->name), "partition name valid");
        PROP(p->budget_bp >= 1 && p->budget_bp <= TF_BP_FULL, "budget_bp in range");
        PROP(p->window_ns >= E.min_window_ns && p->window_ns <= TF_WINDOW_MAX_NS, "window in range");
        tf_ns_t want = 0;
        PROP(tf_budget_ns(p->budget_bp, p->window_ns, E.ncpu, &want) == TF_OK && want == p->budget_ns && want > 0,
             "budget_ns equals derived value");
        PROP(p->nmembers <= TF_MAX_MEMBERS, "member count bounded");
        PROP((p->pending_bp == 0) == (p->pending_window_ns == 0), "pending fields set together");
        PROP(tf_acct_remaining(p) <= p->budget_ns, "remaining <= budget");
        for (uint32_t m = 0; m < p->nmembers; m++) {
            PROP(p->members[m].pid > 0 && p->members[m].last_ns >= p->members[m].base_ns, "member invariant last>=base");
            for (int j = i; j < TF_MAX_PARTITIONS; j++) {
                const tf_partition_t *q = &E.parts[j];
                for (uint32_t k = (j == i ? m + 1 : 0); q->in_use && k < q->nmembers; k++) {
                    PROP(q->members[k].pid != p->members[m].pid, "a pid belongs to at most one partition");
                }
            }
        }
        for (int j = i + 1; j < TF_MAX_PARTITIONS; j++) {
            PROP(!(E.parts[j].in_use && strcmp(E.parts[j].name, p->name) == 0), "partition names unique");
        }
    }
}

static void p5_engine(uint64_t iters)
{
    static const char *const NAMES[] = { "a", "b", "c", "d", "e", "-bad", "bad name", "" };
    g_in = NULL;
    g_in_len = 0;
    PROP(tf_acct_init(&E, 1 + rn(4), (tf_ns_t)(1 + rn(3)) * TF_NS_PER_MS) == TF_OK, "init");
    tf_ns_t now = 0;
    tf_ns_t cpu[64] = { 0 };
    for (g_iter = 0; g_iter < iters; g_iter++) {
        memcpy(&ESNAP, &E, sizeof E);
        tf_status_t st = TF_OK;
        int part = (int)rn(TF_MAX_PARTITIONS + 2) - 1; /* includes invalid ids -1 and 16 */
        int32_t pid = (int32_t)rn(70) - 3;              /* includes invalid pids */
        switch (rn(9)) {
        case 0: {
            int id;
            st = tf_acct_create(&E, NAMES[rn(8)], (uint32_t)rn(5000), (tf_ns_t)rn(25) * TF_NS_PER_MS, now, &id);
            break;
        }
        case 1:
            st = tf_acct_modify(&E, part, (uint32_t)rn(6000), (tf_ns_t)rn(25) * TF_NS_PER_MS);
            break;
        case 2:
            st = tf_acct_remove(&E, part);
            break;
        case 3:
        case 4:
            st = tf_acct_join(&E, part, pid, pid > 0 && pid < 64 ? cpu[pid] : 0);
            break;
        case 5:
            st = tf_acct_leave(&E, pid, pid > 0 && pid < 64 ? cpu[pid] + rn(1000) : 0);
            break;
        case 6:
            st = tf_acct_exited(&E, pid);
            break;
        case 7:
            if (pid > 0 && pid < 64) {
                cpu[pid] = rn(20) == 0 ? cpu[pid] / 2 : cpu[pid] + (tf_ns_t)rn(2000000); /* sometimes backwards */
                st = tf_acct_observe(&E, pid, cpu[pid]);
            } else {
                st = tf_acct_observe(&E, pid, 5);
            }
            break;
        default:
            now += (tf_ns_t)rn(5000000);
            st = tf_acct_window_roll(&E, part, now, NULL);
            break;
        }
        g_engine_ops++;
        if (st != TF_OK) {
            g_engine_rejected++;
            PROP(memcmp(&ESNAP, &E, sizeof E) == 0, "rejected operation changed engine state");
        }
        engine_invariants();
    }
}

/* ------------------------------------------------------------------ main */

static uint64_t g_iters_cfg;

static void run_p1(void) { p1_random_bytes(g_iters_cfg); }
static void run_p3(void) { p3_round_trip(g_iters_cfg); }
static void run_p4(void) { p4_mutations(g_iters_cfg); }
static void run_p5(void)
{
    for (int round = 0; round < 8; round++) {
        p5_engine(g_iters_cfg / 8 + 1);
    }
}

int main(void)
{
    g_seed = env_u64("TF_FUZZ_SEED", 0x7157C0DEull);
    g_iters_cfg = env_u64("TF_FUZZ_ITERS", 200000);
    g_state = g_seed ? g_seed : 1;
    printf("test_properties (seed=%llu iters=%llu)\n", (unsigned long long)g_seed, (unsigned long long)g_iters_cfg);
    RUN(run_p1);
    RUN(run_p3);
    RUN(run_p4);
    RUN(run_p5);
    printf("  parser inputs: %llu (parsed OK %llu, rejected %llu); engine ops: %llu (rejected %llu)\n",
           (unsigned long long)g_inputs, (unsigned long long)g_parsed_ok, (unsigned long long)g_rejected,
           (unsigned long long)g_engine_ops, (unsigned long long)g_engine_rejected);
    TF_TEST_DONE("test_properties");
}
