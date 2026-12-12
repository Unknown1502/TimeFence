/* Parser security audit tests (docs/PARSER_SECURITY_AUDIT.md).
 *
 * Section 1: table-driven boundary and invalid-input tests (pin existing behaviour).
 * Section 2: regression tests F1-F5, one per audit finding. Each was written BEFORE its fix
 *            and failed against the previous implementation (see the audit document).
 * Section 3: engine atomicity: a rejected operation must not change any state.
 * Section 4: characterisation tests that document accepted-but-notable behaviour.
 */
#include <stdlib.h>
#include <string.h>

#include "timefence/acct.h"
#include "timefence/budget.h"
#include "timefence/config.h"
#include "tf_test.h"

#define MS TF_NS_PER_MS

static bool printable_ascii(const char *s)
{
    for (; *s != '\0'; s++) {
        unsigned char c = (unsigned char)*s;
        if (c < 0x20 || c > 0x7e) {
            return false;
        }
    }
    return true;
}

/* ---------------------------------------------------------------- 1. tables */

struct pct_case {
    const char *in;
    tf_status_t st;
    uint32_t bp;
};

static const struct pct_case pct_cases[] = {
    /* valid, including both ends and leading zeros */
    { "0.01", TF_OK, 1 },
    { "0.1", TF_OK, 10 },
    { "0.10", TF_OK, 10 },
    { "99.99", TF_OK, 9999 },
    { "100", TF_OK, 10000 },
    { "100.0", TF_OK, 10000 },
    { "100.00%", TF_OK, 10000 },
    { "0020", TF_OK, 2000 },
    { "00000000000000000000000000000020", TF_OK, 2000 },
    { "7.25%", TF_OK, 725 },
    /* range: syntactically fine, outside 0.01..100 */
    { "0", TF_ERANGE, 0 },
    { "0.00", TF_ERANGE, 0 },
    { "100.01", TF_ERANGE, 0 },
    { "100.1", TF_ERANGE, 0 },
    { "101", TF_ERANGE, 0 },
    { "1000", TF_ERANGE, 0 },
    { "10001.5", TF_ERANGE, 0 },
    { "99999999999999999999999999", TF_ERANGE, 0 },
    /* syntax errors outrank range errors */
    { "1000.999", TF_EINVAL, 0 },
    { "", TF_EINVAL, 0 },
    { "-0", TF_EINVAL, 0 },
    { "-5", TF_EINVAL, 0 },
    { "+5", TF_EINVAL, 0 },
    { "5 ", TF_EINVAL, 0 },
    { " 5", TF_EINVAL, 0 },
    { "5\t", TF_EINVAL, 0 },
    { "5\n", TF_EINVAL, 0 },
    { "0x10", TF_EINVAL, 0 },
    { "5e1", TF_EINVAL, 0 },
    { "1e2", TF_EINVAL, 0 },
    { ".5", TF_EINVAL, 0 },
    { "5.", TF_EINVAL, 0 },
    { "5.%", TF_EINVAL, 0 },
    { "5.5.5", TF_EINVAL, 0 },
    { "5,5", TF_EINVAL, 0 },
    { "%", TF_EINVAL, 0 },
    { "5%%", TF_EINVAL, 0 },
    { "5%x", TF_EINVAL, 0 },
    { "5.123", TF_EINVAL, 0 },
    { "NaN", TF_EINVAL, 0 },
    { "inf", TF_EINVAL, 0 },
    { "\xef\xbc\x95", TF_EINVAL, 0 }, /* U+FF15 FULLWIDTH DIGIT FIVE, UTF-8 */
    { "\xd9\xa5", TF_EINVAL, 0 },     /* U+0665 ARABIC-INDIC DIGIT FIVE */
};

static void pct_table(void)
{
    for (size_t i = 0; i < sizeof pct_cases / sizeof pct_cases[0]; i++) {
        uint32_t bp = 4242;
        tf_status_t st = tf_parse_pct_bp(pct_cases[i].in, &bp);
        if (st != pct_cases[i].st || (st == TF_OK && bp != pct_cases[i].bp) || (st != TF_OK && bp != 4242)) {
            fprintf(stderr, "pct case \"%s\": got status %d bp %u, want %d / %u\n", pct_cases[i].in, (int)st,
                    (unsigned)bp, (int)pct_cases[i].st, (unsigned)pct_cases[i].bp);
            tf_failures++;
        }
        tf_checks++;
    }
}

struct dur_case {
    const char *in;
    tf_status_t st;
    uint64_t ns;
};

static const struct dur_case dur_cases[] = {
    { "1ns", TF_OK, 1 },
    { "999ns", TF_OK, 999 },
    { "1us", TF_OK, 1000 },
    { "1ms", TF_OK, 1000000 },
    { "1s", TF_OK, 1000000000ull },
    { "0010ms", TF_OK, 10000000 },
    /* exact overflow boundaries for every unit */
    { "18446744073709551615ns", TF_OK, UINT64_MAX },
    { "18446744073709551616ns", TF_ERANGE, 0 },
    { "18446744073709551us", TF_OK, 18446744073709551000ull },
    { "18446744073709552us", TF_ERANGE, 0 },
    { "18446744073709ms", TF_OK, 18446744073709000000ull },
    { "18446744073710ms", TF_ERANGE, 0 },
    { "18446744073s", TF_OK, 18446744073000000000ull },
    { "18446744074s", TF_ERANGE, 0 },
    { "99999999999999999999999999ns", TF_ERANGE, 0 },
    /* zero */
    { "0ns", TF_ERANGE, 0 },
    { "000ms", TF_ERANGE, 0 },
    /* syntax */
    { "", TF_EINVAL, 0 },
    { "10", TF_EINVAL, 0 },
    { "ms", TF_EINVAL, 0 },
    { "1 ms", TF_EINVAL, 0 },
    { " 1ms", TF_EINVAL, 0 },
    { "1ms ", TF_EINVAL, 0 },
    { "1ms\n", TF_EINVAL, 0 },
    { "1msms", TF_EINVAL, 0 },
    { "1msx", TF_EINVAL, 0 },
    { "1m", TF_EINVAL, 0 },
    { "1min", TF_EINVAL, 0 },
    { "1Ms", TF_EINVAL, 0 },
    { "1MS", TF_EINVAL, 0 },
    { "1.5ms", TF_EINVAL, 0 },
    { "-1ms", TF_EINVAL, 0 },
    { "+1ms", TF_EINVAL, 0 },
    { "0x10ms", TF_EINVAL, 0 },
    { "1e3ms", TF_EINVAL, 0 },
    { "1\xc2\xb5s", TF_EINVAL, 0 }, /* U+00B5 MICRO SIGN + s, UTF-8 */
};

static void duration_table(void)
{
    for (size_t i = 0; i < sizeof dur_cases / sizeof dur_cases[0]; i++) {
        tf_ns_t ns = 4242;
        tf_status_t st = tf_parse_duration_ns(dur_cases[i].in, &ns);
        if (st != dur_cases[i].st || (st == TF_OK && ns != dur_cases[i].ns) || (st != TF_OK && ns != 4242)) {
            fprintf(stderr, "duration case \"%s\": got status %d ns %llu, want %d / %llu\n", dur_cases[i].in,
                    (int)st, (unsigned long long)ns, (int)dur_cases[i].st, (unsigned long long)dur_cases[i].ns);
            tf_failures++;
        }
        tf_checks++;
    }
}

struct pid_case {
    const char *val;
    tf_status_t st;
    int32_t pid;
};

static const struct pid_case pid_cases[] = {
    { "1", TF_OK, 1 },
    { "2147483647", TF_OK, INT32_MAX },
    { "00000000000000000000000000001", TF_OK, 1 },
    { "0", TF_ERANGE, 0 },
    { "00", TF_ERANGE, 0 },
    { "2147483648", TF_ERANGE, 0 },
    { "4294967296", TF_ERANGE, 0 },
    { "99999999999999999999999999", TF_ERANGE, 0 },
    { "", TF_EINVAL, 0 },
    { "-1", TF_EINVAL, 0 },
    { "+1", TF_EINVAL, 0 },
    { "1.0", TF_EINVAL, 0 },
    { "0x1", TF_EINVAL, 0 },
    { "1a", TF_EINVAL, 0 },
    { "abc", TF_EINVAL, 0 },
};

static void pid_table(void)
{
    for (size_t i = 0; i < sizeof pid_cases / sizeof pid_cases[0]; i++) {
        char line[TF_CMD_MAX_LEN];
        char err[96];
        tf_cmd_t c;
        snprintf(line, sizeof line, "join AI pid=%s", pid_cases[i].val);
        tf_status_t st = tf_cmd_parse(line, &c, err, sizeof err);
        if (st != pid_cases[i].st || (st == TF_OK && c.pid != pid_cases[i].pid) || (st != TF_OK && err[0] == '\0')) {
            fprintf(stderr, "pid case \"%s\": got status %d pid %d, want %d / %d\n", pid_cases[i].val, (int)st,
                    (int)c.pid, (int)pid_cases[i].st, (int)pid_cases[i].pid);
            tf_failures++;
        }
        tf_checks++;
    }
}

static void length_boundaries(void)
{
    char line[TF_CMD_MAX_LEN + 64];
    char err[96];
    tf_cmd_t c;
    const char *base = "remove AI";
    for (size_t want = 255; want <= 257; want++) {
        memset(line, ' ', sizeof line);
        memcpy(line, base, strlen(base));
        line[want] = '\0';
        tf_status_t st = tf_cmd_parse(line, &c, err, sizeof err);
        CHECK_ST(st, want <= TF_CMD_MAX_LEN - 1 ? TF_OK : TF_EINVAL);
        if (want >= TF_CMD_MAX_LEN) {
            CHECK(strstr(err, "too long") != NULL);
        }
    }
    memset(line, 'a', sizeof line - 1);
    line[sizeof line - 1] = '\0';
    CHECK_ST(tf_cmd_parse(line, &c, err, sizeof err), TF_EINVAL);
}

static void token_limits(void)
{
    char err[96];
    tf_cmd_t c;
    CHECK_ST(tf_cmd_parse("remove a b c d e f g", &c, err, sizeof err), TF_EINVAL); /* 8 tokens */
    CHECK(strstr(err, "key=value") != NULL);
    CHECK_ST(tf_cmd_parse("remove a b c d e f g h", &c, err, sizeof err), TF_EINVAL); /* 9 tokens */
    CHECK(strstr(err, "too many") != NULL);
}

static void multi_command_input_rejected(void)
{
    char err[96];
    tf_cmd_t c;
    CHECK_ST(tf_cmd_parse("remove AI\nremove BB", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("create A budget=1 window=1ms\nremove A", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove AI\r\nremove BB\r\n", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove AI;remove BB", &c, err, sizeof err), TF_EINVAL); /* name has ';' */
    CHECK_ST(tf_cmd_parse("create A budget=1;window=1ms", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove AI # comment", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove $(id)", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove `id`", &c, err, sizeof err), TF_EINVAL);
}

static void whitespace_variants(void)
{
    char err[96];
    tf_cmd_t c;
    CHECK_ST(tf_cmd_parse("  \t remove \t AI \r\n", &c, err, sizeof err), TF_OK);
    CHECK(strcmp(c.name, "AI") == 0);
    CHECK_ST(tf_cmd_parse("remove AI", &c, err, sizeof err), TF_OK); /* no trailing newline needed */
}

/* ------------------------------------------- 2. regression tests F1-F5 */

/* F1: a NUL inside a length-delimited buffer must not silently truncate the command. */
static void f1_embedded_nul_rejected(void)
{
    char err[96];
    tf_cmd_t c;
    static const char a[] = "remove AI\0budget=5";
    static const char b[] = "create AI budget=20 window=10ms\0junk";
    static const char z[] = "\0remove AI";
    CHECK_ST(tf_cmd_parse_buf(a, sizeof a - 1, &c, err, sizeof err), TF_EINVAL);
    CHECK(strstr(err, "NUL") != NULL);
    CHECK_ST(tf_cmd_parse_buf(b, sizeof b - 1, &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse_buf(z, sizeof z - 1, &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse_buf("remove AI\0", 10, &c, err, sizeof err), TF_EINVAL); /* trailing NUL counts */
}

/* F1: exact-size heap buffer with no terminator; ASan flags any read past `len`. */
static void f1_unterminated_buffer(void)
{
    static const char cmd[] = "create AI budget=20 window=10ms";
    size_t n = sizeof cmd - 1;
    char *p = malloc(n);
    char err[96];
    tf_cmd_t c;
    CHECK(p != NULL);
    if (p == NULL) {
        return;
    }
    memcpy(p, cmd, n);
    CHECK_ST(tf_cmd_parse_buf(p, n, &c, err, sizeof err), TF_OK);
    CHECK(c.kind == TF_CMD_CREATE && c.budget_bp == 2000 && c.window_ns == 10 * MS);
    for (size_t cut = 0; cut < n; cut++) { /* every prefix, all must be safe and decided */
        char *q = malloc(cut ? cut : 1);
        CHECK(q != NULL);
        if (q == NULL) {
            break;
        }
        if (cut > 0) {
            memcpy(q, cmd, cut);
        }
        (void)tf_cmd_parse_buf(q, cut, &c, err, sizeof err);
        free(q);
    }
    free(p);
    CHECK_ST(tf_cmd_parse_buf(NULL, 0, &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse_buf(NULL, 5, &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse_buf("", 0, &c, err, sizeof err), TF_EINVAL);
    char big[TF_CMD_MAX_LEN + 1];
    memset(big, ' ', sizeof big);
    memcpy(big, "remove AI", 9);
    CHECK_ST(tf_cmd_parse_buf(big, TF_CMD_MAX_LEN - 1, &c, err, sizeof err), TF_OK);
    CHECK_ST(tf_cmd_parse_buf(big, TF_CMD_MAX_LEN, &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse_buf(big, SIZE_MAX, &c, err, sizeof err), TF_EINVAL);
}

/* F2: bytes outside printable ASCII + {space,\t,\n,\r} are rejected, and never echoed raw. */
static void f2_control_bytes_rejected(void)
{
    for (int b = 1; b < 256; b++) {
        bool legal = b == ' ' || b == '\t' || b == '\n' || b == '\r' || (b >= 0x21 && b <= 0x7e);
        if (legal) {
            continue;
        }
        char line[3][48];
        size_t len[3];
        len[0] = (size_t)snprintf(line[0], sizeof line[0], "remove A%cB", b);
        len[1] = (size_t)snprintf(line[1], sizeof line[1], "%cremove AI", b);
        len[2] = (size_t)snprintf(line[2], sizeof line[2], "create A budget=%c1 window=1ms", b);
        for (int k = 0; k < 3; k++) {
            char err[96];
            tf_cmd_t c;
            tf_status_t st = tf_cmd_parse_buf(line[k], len[k], &c, err, sizeof err);
            if (st != TF_EINVAL || strstr(err, "illegal byte") == NULL || !printable_ascii(err)) {
                fprintf(stderr, "byte 0x%02x form %d: status %d err \"%s\"\n", b, k, (int)st, err);
                tf_failures++;
            }
            tf_checks++;
        }
    }
    /* NUL-terminated entry point has the same policy for everything before the terminator. */
    char err[96];
    tf_cmd_t c;
    CHECK_ST(tf_cmd_parse("\x1b[31mremove AI", &c, err, sizeof err), TF_EINVAL);
    CHECK(printable_ascii(err));
    CHECK_ST(tf_cmd_parse("remove AI\x7f", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove \xc3\xa9", &c, err, sizeof err), TF_EINVAL);
}

/* F2: wherever an error echoes user text, that text is printable ASCII (log/terminal safe). */
static void f2_error_text_is_printable(void)
{
    static const char *const lines[] = {
        "frobnicate AI", "create A budget=x window=1ms", "create A color=red", "create A budget=1 budget=2 window=1ms",
        "create A budget=1 window=1ms mode=turbo", "join A pid=zzz", "create bad/name budget=1 window=1ms",
        "remove ;rm-rf", "create A =5", "create A budget",
    };
    for (size_t i = 0; i < sizeof lines / sizeof lines[0]; i++) {
        char err[96];
        tf_cmd_t c;
        CHECK(tf_cmd_parse(lines[i], &c, err, sizeof err) != TF_OK);
        CHECK(err[0] != '\0' && printable_ascii(err));
    }
}

/* F3: a failed parse must leave nothing a careless caller could act on. */
static void f3_failure_clears_output(void)
{
    static const char *const bad[] = {
        "create AI budget=20 window=bogus", "create AI budget=20", "join AI pid=0", "remove",
        "create A budget=1 window=1ms mode=turbo", "", "modify AI", "create -x budget=1 window=1ms",
    };
    CHECK(TF_CMD_NONE == 0);
    for (size_t i = 0; i < sizeof bad / sizeof bad[0]; i++) {
        tf_cmd_t c, zero;
        char err[96];
        memset(&c, 0xFF, sizeof c);
        memset(&zero, 0, sizeof zero);
        CHECK(tf_cmd_parse(bad[i], &c, err, sizeof err) != TF_OK);
        if (memcmp(&c, &zero, sizeof c) != 0) {
            fprintf(stderr, "output not cleared after failed parse of \"%s\"\n", bad[i]);
            tf_failures++;
        }
        tf_checks++;
        CHECK(c.kind == TF_CMD_NONE);
    }
    tf_cmd_t c;
    memset(&c, 0xFF, sizeof c);
    CHECK_ST(tf_cmd_parse(NULL, &c, NULL, 0), TF_EINVAL);
    CHECK(c.kind == TF_CMD_NONE);
}

/* F4: names must not look like command-line options. */
static void f4_leading_dash_name(void)
{
    char err[96];
    tf_cmd_t c;
    CHECK(!tf_name_valid("-rf"));
    CHECK(!tf_name_valid("-"));
    CHECK(!tf_name_valid("--help"));
    CHECK(tf_name_valid("a-b"));
    CHECK(tf_name_valid("_x"));
    CHECK(tf_name_valid("9lives"));
    CHECK_ST(tf_cmd_parse("create -rf budget=1 window=1ms", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove --force", &c, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse("remove -", &c, err, sizeof err), TF_EINVAL);
    tf_acct_t *a = malloc(sizeof *a);
    CHECK(a != NULL);
    if (a != NULL) {
        int id;
        CHECK_ST(tf_acct_init(a, 1, 1 * MS), TF_OK);
        CHECK_ST(tf_acct_create(a, "-rf", 100, 10 * MS, 0, &id), TF_EINVAL);
        free(a);
    }
}

/* ----------------------------------------------- engine fixtures (3, F5, 4) */

static tf_acct_t A;
static tf_acct_t SNAP;

static int mk(const char *name, uint32_t bp, tf_ns_t window)
{
    int id = -1;
    tf_status_t s = tf_acct_create(&A, name, bp, window, 0, &id);
    return s == TF_OK ? id : (int)s - 100;
}

#define SNAPSHOT() memcpy(&SNAP, &A, sizeof A)
#define EXPECT_REJECTED_NO_CHANGE(call, status)                                           \
    do {                                                                                  \
        SNAPSHOT();                                                                       \
        tf_status_t st_ = (call);                                                         \
        tf_checks++;                                                                      \
        if (st_ != (status)) {                                                            \
            tf_failures++;                                                                \
            fprintf(stderr, "%s:%d: %s returned %d, expected %d\n", __FILE__, __LINE__,   \
                    #call, (int)st_, (int)(status));                                      \
        }                                                                                 \
        tf_checks++;                                                                      \
        if (memcmp(&SNAP, &A, sizeof A) != 0) {                                           \
            tf_failures++;                                                                \
            fprintf(stderr, "%s:%d: %s changed state although rejected\n", __FILE__,      \
                    __LINE__, #call);                                                     \
        }                                                                                 \
    } while (0)

/* F5: removing a partition that still has members would orphan demoted threads. */
static void f5_remove_with_members_refused(void)
{
    CHECK_ST(tf_acct_init(&A, 2, 1 * MS), TF_OK);
    int a = mk("a", 2000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_remove(&A, a), TF_EBUSY);
    CHECK(tf_acct_get(&A, a) != NULL && tf_acct_get(&A, a)->nmembers == 1);
    CHECK_ST(tf_acct_leave(&A, 100, 5), TF_OK);
    CHECK_ST(tf_acct_remove(&A, a), TF_OK);
    int b = mk("b", 2000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, b, 7, 0), TF_OK);
    CHECK_ST(tf_acct_exited(&A, 7), TF_OK);
    CHECK_ST(tf_acct_remove(&A, b), TF_OK);
    CHECK(strcmp(tf_status_str(TF_EBUSY), "unknown status") != 0);
}

/* ------------------------------------------------------- 3. engine atomicity */

static void rejected_operations_change_nothing(void)
{
    CHECK_ST(tf_acct_init(&A, 2, 1 * MS), TF_OK);
    int a = mk("a", 5000, 10 * MS);
    int b = mk("b", 3000, 10 * MS);
    CHECK(a >= 0 && b >= 0);
    CHECK_ST(tf_acct_join(&A, a, 100, 10), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, 500), TF_OK);
    CHECK_ST(tf_acct_modify(&A, b, 4000, 20 * MS), TF_OK); /* leaves a pending change in place */
    int id;
    /* create */
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "bad name", 100, 10 * MS, 0, &id), TF_EINVAL);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "c", 0, 10 * MS, 0, &id), TF_EINVAL);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "c", 100, 1, 0, &id), TF_ERANGE);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "a", 100, 10 * MS, 0, &id), TF_EEXIST);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "c", 1500, 10 * MS, 0, &id), TF_ENOSPC);
    /* modify */
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, 9, 100, 10 * MS), TF_ENOENT);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, a, 0, 10 * MS), TF_EINVAL);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, a, 100, 1), TF_ERANGE);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, a, 6500, 10 * MS), TF_ENOSPC);
    /* remove / join / leave / exited / observe / roll */
    EXPECT_REJECTED_NO_CHANGE(tf_acct_remove(&A, 12), TF_ENOENT);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_remove(&A, a), TF_EBUSY);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_join(&A, a, 100, 0), TF_EEXIST);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_join(&A, b, 100, 0), TF_EEXIST);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_join(&A, 9, 55, 0), TF_ENOENT);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_join(&A, a, -1, 0), TF_EINVAL);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_leave(&A, 999, 0), TF_ENOENT);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_exited(&A, 999), TF_ENOENT);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_observe(&A, 999, 0), TF_ENOENT);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_window_roll(&A, 11, 5, NULL), TF_ENOENT);
    /* member table full */
    for (int32_t pid = 200; pid < 200 + TF_MAX_MEMBERS - 1; pid++) {
        CHECK_ST(tf_acct_join(&A, a, pid, 0), TF_OK);
    }
    EXPECT_REJECTED_NO_CHANGE(tf_acct_join(&A, a, 5000, 0), TF_ENOSPC);
}

/* Two pending increases may never be admitted if together they would exceed 100%. */
static void two_pending_increases_cannot_overcommit(void)
{
    CHECK_ST(tf_acct_init(&A, 1, 1 * MS), TF_OK);
    int a = mk("a", 5000, 10 * MS);
    int b = mk("b", 4000, 10 * MS);
    CHECK_ST(tf_acct_modify(&A, a, 5500, 10 * MS), TF_OK);
    CHECK(tf_acct_committed_bp(&A) <= TF_BP_FULL);
    CHECK_ST(tf_acct_modify(&A, b, 4500, 10 * MS), TF_OK); /* exactly fills 100% */
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 10000);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, b, 4501, 10 * MS), TF_ENOSPC);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, a, 5501, 10 * MS), TF_ENOSPC);
    CHECK_ST(tf_acct_window_roll(&A, a, 10 * MS, NULL), TF_OK); /* a applies first */
    CHECK(tf_acct_committed_bp(&A) <= TF_BP_FULL);
    CHECK_ST(tf_acct_window_roll(&A, b, 10 * MS, NULL), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 10000);
    CHECK_EQ_U64(tf_acct_get(&A, a)->budget_bp, 5500);
    CHECK_EQ_U64(tf_acct_get(&A, b)->budget_bp, 4500);
}

/* A pending decrease frees capacity only when it takes effect (never earlier). */
static void pending_decrease_frees_capacity_only_after_roll(void)
{
    CHECK_ST(tf_acct_init(&A, 1, 1 * MS), TF_OK);
    int a = mk("a", 5000, 10 * MS);
    CHECK(mk("b", 5000, 10 * MS) >= 0);
    CHECK_ST(tf_acct_modify(&A, a, 1000, 10 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 10000);
    int id;
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "c", 1, 10 * MS, 0, &id), TF_ENOSPC);
    CHECK_ST(tf_acct_window_roll(&A, a, 10 * MS, NULL), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 6000);
    CHECK_ST(tf_acct_create(&A, "c", 4000, 10 * MS, 0, &id), TF_OK);
}

/* A later modify replaces an earlier pending one (last writer wins) and re-reserves correctly. */
static void modify_replaces_pending(void)
{
    CHECK_ST(tf_acct_init(&A, 1, 1 * MS), TF_OK);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_modify(&A, a, 9000, 10 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 9000);
    CHECK_ST(tf_acct_modify(&A, a, 2000, 10 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 5000); /* max(current 5000, pending 2000) */
    CHECK_ST(tf_acct_window_roll(&A, a, 10 * MS, NULL), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&A, a)->budget_bp, 2000);
}

/* Found by the gcov report: these paths had no test. */

/* A budget that rounds down to 0 ns would enforce immediately; it must be refused at create AND
 * modify. Reachable whenever the platform floor (min_window_ns) is small. */
static void zero_ns_budget_rejected(void)
{
    int id = -1;
    CHECK_ST(tf_acct_init(&A, 1, 1), TF_OK); /* floor of 1 ns: window validation passes */
    EXPECT_REJECTED_NO_CHANGE(tf_acct_create(&A, "z", 1, 5000, 0, &id), TF_ERANGE); /* 0.01% of 5 us = 0 ns */
    CHECK_ST(tf_acct_create(&A, "z", 1, 10000, 0, &id), TF_OK);                     /* exactly 1 ns */
    CHECK_EQ_U64(tf_acct_get(&A, id)->budget_ns, 1);
    EXPECT_REJECTED_NO_CHANGE(tf_acct_modify(&A, id, 1, 9999), TF_ERANGE);
    CHECK_ST(tf_acct_modify(&A, id, 1, 20000), TF_OK);
}

static void null_arguments_are_rejected(void)
{
    int id = -1;
    tf_cmd_t c;
    CHECK_ST(tf_acct_init(&A, 1, 1 * MS), TF_OK);
    CHECK_ST(tf_acct_init(NULL, 1, 1 * MS), TF_EINVAL);
    CHECK_ST(tf_acct_create(NULL, "a", 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, "a", 100, 10 * MS, 0, NULL), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, NULL, 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_find(NULL, "a", &id), TF_EINVAL);
    CHECK_ST(tf_acct_find(&A, NULL, &id), TF_EINVAL);
    CHECK_ST(tf_acct_find(&A, "a", NULL), TF_EINVAL);
    CHECK_ST(tf_acct_part_of(NULL, 1, &id), TF_EINVAL);
    CHECK_ST(tf_acct_part_of(&A, 1, NULL), TF_EINVAL);
    CHECK_ST(tf_acct_observe(NULL, 1, 0), TF_EINVAL);
    CHECK_ST(tf_acct_leave(NULL, 1, 0), TF_EINVAL);
    CHECK_ST(tf_acct_exited(NULL, 1), TF_EINVAL);
    CHECK_ST(tf_acct_join(NULL, 0, 1, 0), TF_EINVAL);
    CHECK_ST(tf_acct_modify(NULL, 0, 100, 10 * MS), TF_ENOENT);
    CHECK_ST(tf_acct_remove(NULL, 0), TF_ENOENT);
    CHECK_ST(tf_acct_window_roll(NULL, 0, 0, NULL), TF_ENOENT);
    CHECK(tf_acct_get(NULL, 0) == NULL);
    CHECK_EQ_U64(tf_acct_consumed(NULL), 0);
    CHECK_EQ_U64(tf_acct_remaining(NULL), 0);
    CHECK_EQ_U64(tf_acct_committed_bp(NULL), 0);
    CHECK(!tf_name_valid(NULL));
    /* parser */
    char err[96];
    CHECK_ST(tf_cmd_parse_buf("remove AI", 9, NULL, err, sizeof err), TF_EINVAL);
    CHECK(strstr(err, "null output") != NULL);
    CHECK_ST(tf_cmd_parse("remove AI", NULL, err, sizeof err), TF_EINVAL);
    CHECK_ST(tf_cmd_parse(NULL, NULL, NULL, 0), TF_EINVAL);
    CHECK_ST(tf_cmd_parse_buf(NULL, 0, &c, NULL, 0), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp(NULL, NULL), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("5", NULL), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("5ms", NULL), TF_EINVAL);
}

/* ------------------------------------------------ 4. characterisation tests */

/* Known design hazard (audit F-I1): partition ids are slot indices and are reused at once. A stale
 * id held by a pulse/timer for a removed partition silently addresses the NEW partition. The
 * governor must disarm every timer of a partition before removing it (members must already have
 * left: F5) or carry a generation counter. This test pins the current behaviour so a change is
 * noticed. */
static void characterise_partition_id_reuse(void)
{
    CHECK_ST(tf_acct_init(&A, 1, 1 * MS), TF_OK);
    int old = mk("old", 1000, 10 * MS);
    CHECK_ST(tf_acct_remove(&A, old), TF_OK);
    int fresh = mk("fresh", 2000, 10 * MS);
    CHECK(fresh == old);
    CHECK(strcmp(tf_acct_get(&A, old)->name, "fresh") == 0);
}

/* Audit F-I2: a budget far below one clock tick is accepted by the engine (0.01% of 1 ms on 1 CPU
 * = 100 ns). The governor floors timer arming at one tick (tf_budget_arm_share), so such a
 * partition is enforced coarsely, not exactly. Pinned, and documented in LIMITATIONS.md. */
static void characterise_sub_tick_budget_is_accepted(void)
{
    CHECK_ST(tf_acct_init(&A, 1, 1 * MS), TF_OK);
    int id = mk("tiny", 1, 1 * MS);
    CHECK(id >= 0);
    CHECK_EQ_U64(tf_acct_get(&A, id)->budget_ns, 100);
}

int main(void)
{
    puts("test_parser_audit");
    RUN(pct_table);
    RUN(duration_table);
    RUN(pid_table);
    RUN(length_boundaries);
    RUN(token_limits);
    RUN(multi_command_input_rejected);
    RUN(whitespace_variants);
    RUN(f1_embedded_nul_rejected);
    RUN(f1_unterminated_buffer);
    RUN(f2_control_bytes_rejected);
    RUN(f2_error_text_is_printable);
    RUN(f3_failure_clears_output);
    RUN(f4_leading_dash_name);
    RUN(f5_remove_with_members_refused);
    RUN(rejected_operations_change_nothing);
    RUN(two_pending_increases_cannot_overcommit);
    RUN(pending_decrease_frees_capacity_only_after_roll);
    RUN(modify_replaces_pending);
    RUN(zero_ns_budget_rejected);
    RUN(null_arguments_are_rejected);
    RUN(characterise_partition_id_reuse);
    RUN(characterise_sub_tick_budget_is_accepted);
    TF_TEST_DONE("test_parser_audit");
}
