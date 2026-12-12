/* covers: R7 (see .aqg ledger Behavior Contract / docs/TEST_PLAN.md) */
#include <string.h>

#include "timefence/config.h"
#include "tf_test.h"

#define MS TF_NS_PER_MS

static void pct_valid(void)
{
    uint32_t bp = 0;
    CHECK_ST(tf_parse_pct_bp("20", &bp), TF_OK);
    CHECK_EQ_U64(bp, 2000);
    CHECK_ST(tf_parse_pct_bp("12.5", &bp), TF_OK);
    CHECK_EQ_U64(bp, 1250);
    CHECK_ST(tf_parse_pct_bp("7.25%", &bp), TF_OK);
    CHECK_EQ_U64(bp, 725);
    CHECK_ST(tf_parse_pct_bp("0.01", &bp), TF_OK);
    CHECK_EQ_U64(bp, 1);
    CHECK_ST(tf_parse_pct_bp("100", &bp), TF_OK);
    CHECK_EQ_U64(bp, 10000);
    CHECK_ST(tf_parse_pct_bp("100.00", &bp), TF_OK);
    CHECK_EQ_U64(bp, 10000);
}

static void pct_invalid(void)
{
    uint32_t bp = 99;
    CHECK_ST(tf_parse_pct_bp("", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp(NULL, &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("abc", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("-5", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("1.234", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("5%%", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("1e2", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp(".5", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("5.", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp(" 5", &bp), TF_EINVAL);
    CHECK_ST(tf_parse_pct_bp("0", &bp), TF_ERANGE);
    CHECK_ST(tf_parse_pct_bp("0.00", &bp), TF_ERANGE);
    CHECK_ST(tf_parse_pct_bp("100.01", &bp), TF_ERANGE);
    CHECK_ST(tf_parse_pct_bp("101", &bp), TF_ERANGE);
    CHECK_ST(tf_parse_pct_bp("99999999999999999999999", &bp), TF_ERANGE);
    CHECK_EQ_U64(bp, 99);
}

static void duration_valid(void)
{
    tf_ns_t ns = 0;
    CHECK_ST(tf_parse_duration_ns("10ms", &ns), TF_OK);
    CHECK_EQ_U64(ns, 10 * MS);
    CHECK_ST(tf_parse_duration_ns("250us", &ns), TF_OK);
    CHECK_EQ_U64(ns, 250000);
    CHECK_ST(tf_parse_duration_ns("1s", &ns), TF_OK);
    CHECK_EQ_U64(ns, TF_NS_PER_S);
    CHECK_ST(tf_parse_duration_ns("500ns", &ns), TF_OK);
    CHECK_EQ_U64(ns, 500);
}

static void duration_invalid(void)
{
    tf_ns_t ns = 99;
    CHECK_ST(tf_parse_duration_ns("10", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("ms", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("10 ms", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("10min", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("10MS", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("-1ms", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("1.5ms", &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns(NULL, &ns), TF_EINVAL);
    CHECK_ST(tf_parse_duration_ns("0ms", &ns), TF_ERANGE);
    CHECK_ST(tf_parse_duration_ns("18446744073709551615s", &ns), TF_ERANGE);
    CHECK_ST(tf_parse_duration_ns("99999999999999999999999ns", &ns), TF_ERANGE);
    CHECK_EQ_U64(ns, 99);
}

static void create_full(void)
{
    tf_cmd_t c;
    char err[96];
    CHECK_ST(tf_cmd_parse("create AI budget=20 window=10ms mode=adaptive", &c, err, sizeof err), TF_OK);
    CHECK(c.kind == TF_CMD_CREATE);
    CHECK(strcmp(c.name, "AI") == 0);
    CHECK(c.has_budget && c.budget_bp == 2000);
    CHECK(c.has_window && c.window_ns == 10 * MS);
    CHECK(c.has_mode && c.mode == TF_MODE_ADAPTIVE);
    CHECK(!c.has_pid);
}

static void create_defaults_to_adaptive(void)
{
    tf_cmd_t c;
    char err[96];
    CHECK_ST(tf_cmd_parse("create  media\tbudget=12.5%  window=5ms\n", &c, err, sizeof err), TF_OK);
    CHECK(!c.has_mode && c.mode == TF_MODE_ADAPTIVE);
    CHECK(c.budget_bp == 1250 && c.window_ns == 5 * MS);
    CHECK_ST(tf_cmd_parse("create iso budget=5 window=10ms mode=hard", &c, err, sizeof err), TF_OK);
    CHECK(c.has_mode && c.mode == TF_MODE_HARD);
}

static void other_commands(void)
{
    tf_cmd_t c;
    char err[96];
    CHECK_ST(tf_cmd_parse("modify AI budget=25", &c, err, sizeof err), TF_OK);
    CHECK(c.kind == TF_CMD_MODIFY && c.has_budget && !c.has_window && c.budget_bp == 2500);
    CHECK_ST(tf_cmd_parse("remove AI", &c, err, sizeof err), TF_OK);
    CHECK(c.kind == TF_CMD_REMOVE && strcmp(c.name, "AI") == 0);
    CHECK_ST(tf_cmd_parse("join AI pid=1234", &c, err, sizeof err), TF_OK);
    CHECK(c.kind == TF_CMD_JOIN && c.has_pid && c.pid == 1234);
}

static void rejects_with_reason(void)
{
    static const char *const bad[] = {
        "",
        "   ",
        "frobnicate AI",
        "create",
        "create AI budget=20",                      /* window missing */
        "create AI window=10ms",                    /* budget missing */
        "create bad/name budget=1 window=1ms",
        "create AI budget=1 budget=2 window=1ms",   /* duplicate key */
        "create AI budget=1 window=1ms color=red",  /* unknown key */
        "create AI budget=1 window=1ms mode=turbo",
        "create AI budget=1 window=1ms pid=5",      /* key not valid for create */
        "create AI budget= window=1ms",
        "create AI budget20 window=1ms",
        "modify AI",                                /* nothing to modify */
        "modify AI pid=3",
        "remove AI budget=3",
        "remove",
        "join AI",
        "join AI pid=abc",
        "join AI pid=-4",
        "join AI pid=1 budget=2",
    };
    for (size_t i = 0; i < sizeof bad / sizeof bad[0]; i++) {
        tf_cmd_t c;
        char err[96] = "";
        tf_status_t s = tf_cmd_parse(bad[i], &c, err, sizeof err);
        CHECK(s == TF_EINVAL || s == TF_ERANGE);
        CHECK(err[0] != '\0');
        if (s == TF_OK) {
            fprintf(stderr, "  accepted bad input: \"%s\"\n", bad[i]);
        }
    }
}

static void range_errors(void)
{
    tf_cmd_t c;
    char err[96];
    CHECK_ST(tf_cmd_parse("join AI pid=0", &c, err, sizeof err), TF_ERANGE);
    CHECK_ST(tf_cmd_parse("join AI pid=2147483648", &c, err, sizeof err), TF_ERANGE);
    CHECK_ST(tf_cmd_parse("create AI budget=101 window=1ms", &c, err, sizeof err), TF_ERANGE);
}

static void long_line_rejected_and_err_bounded(void)
{
    char line[TF_CMD_MAX_LEN + 32];
    memset(line, 'a', sizeof line - 1);
    line[sizeof line - 1] = '\0';
    memcpy(line, "remove ", 7);
    tf_cmd_t c;
    char err[8];
    CHECK_ST(tf_cmd_parse(line, &c, err, sizeof err), TF_EINVAL);
    CHECK(strlen(err) < sizeof err); /* truncated, NUL-terminated */
    CHECK_ST(tf_cmd_parse("remove AI", &c, NULL, 0), TF_OK); /* err buffer optional */
    CHECK_ST(tf_cmd_parse(NULL, &c, NULL, 0), TF_EINVAL);
}

int main(void)
{
    puts("test_config");
    RUN(pct_valid);
    RUN(pct_invalid);
    RUN(duration_valid);
    RUN(duration_invalid);
    RUN(create_full);
    RUN(create_defaults_to_adaptive);
    RUN(other_commands);
    RUN(rejects_with_reason);
    RUN(range_errors);
    RUN(long_line_rejected_and_err_bounded);
    TF_TEST_DONE("test_config");
}
