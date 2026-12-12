/* Host unit tests of iq_core.h.  Uses sentinel constants (not the real SDK values) to prove the logic is parameterised,
 * and the real SDK values (SUPP=1, NOINSTR=0) to prove the documented contract.  Host only. */
#include <stdio.h>
#include <string.h>

#include "iq_core.h"

static int g_checks, g_failed;
#define CHECK(c) do { g_checks++; if (!(c)) { g_failed++; printf("FAIL line %d: %s\n", __LINE__, #c); } } while (0)

static void t_real_constants(void)
{
    iq_result_t r;
    r = iq_classify(1, 1u, 0u);   CHECK(r.verdict == IQ_INSTRUMENTED);     CHECK(r.extra_bits == 0u);
    r = iq_classify(0, 1u, 0u);   CHECK(r.verdict == IQ_NOT_INSTRUMENTED); CHECK(r.extra_bits == 0u);
    r = iq_classify(-1, 1u, 0u);  CHECK(r.verdict == IQ_QUERY_FAILED);
    r = iq_classify(2, 1u, 0u);   CHECK(r.verdict == IQ_UNEXPECTED);       /* nonzero, no support bit */
    r = iq_classify(3, 1u, 0u);   CHECK(r.verdict == IQ_INSTRUMENTED);     CHECK(r.extra_bits == 2u); /* extra bit reported */
    r = iq_classify(0x101, 1u, 0u); CHECK(r.verdict == IQ_INSTRUMENTED);   CHECK(r.extra_bits == 0x100u);
    r = iq_classify(-2, 1u, 0u);  CHECK(r.verdict == IQ_UNEXPECTED);       /* negative but not -1 */
    r = iq_classify(-1000, 1u, 0u); CHECK(r.verdict == IQ_UNEXPECTED);
    r = iq_classify((int)0x80000000u, 1u, 0u); CHECK(r.verdict == IQ_UNEXPECTED); /* INT_MIN */
    r = iq_classify(0x7fffffff, 1u, 0u); CHECK(r.verdict == IQ_INSTRUMENTED); CHECK(r.extra_bits == 0x7ffffffeu);
}

static void t_sentinel_constants(void)
{
    iq_result_t r;
    /* flag 0x40, "no instrumentation" value 0x20: the logic must follow the arguments, not the numbers 0 and 1 */
    r = iq_classify(0x40, 0x40u, 0x20u); CHECK(r.verdict == IQ_INSTRUMENTED);
    r = iq_classify(0x20, 0x40u, 0x20u); CHECK(r.verdict == IQ_NOT_INSTRUMENTED);
    r = iq_classify(0, 0x40u, 0x20u);    CHECK(r.verdict == IQ_UNEXPECTED);
    r = iq_classify(1, 0x40u, 0x20u);    CHECK(r.verdict == IQ_UNEXPECTED);
    r = iq_classify(0x41, 0x40u, 0x20u); CHECK(r.verdict == IQ_INSTRUMENTED); CHECK(r.extra_bits == 1u);
    r = iq_classify(-1, 0x40u, 0x20u);   CHECK(r.verdict == IQ_QUERY_FAILED);
    /* the failure verdict must win even if -1 (all bits set) would contain the support bit */
    r = iq_classify(-1, 0x40u, 0xffffffffu); CHECK(r.verdict == IQ_QUERY_FAILED);
}

static void t_verdict_distinct(void)
{
    /* "unavailable instrumentation" (NOT_INSTRUMENTED) must be distinguishable from "query failure" everywhere */
    CHECK(strcmp(iq_verdict_name(IQ_INSTRUMENTED), "INSTRUMENTED") == 0);
    CHECK(strcmp(iq_verdict_name(IQ_NOT_INSTRUMENTED), "NOT_INSTRUMENTED") == 0);
    CHECK(strcmp(iq_verdict_name(IQ_QUERY_FAILED), "QUERY_FAILED") == 0);
    CHECK(strcmp(iq_verdict_name(IQ_UNEXPECTED), "UNEXPECTED_RETURN") == 0);
    CHECK(iq_exit_code(IQ_INSTRUMENTED) == 0);
    CHECK(iq_exit_code(IQ_NOT_INSTRUMENTED) == 10);
    CHECK(iq_exit_code(IQ_QUERY_FAILED) == 11);
    CHECK(iq_exit_code(IQ_UNEXPECTED) == 12);
    int codes[4] = {iq_exit_code(IQ_INSTRUMENTED), iq_exit_code(IQ_NOT_INSTRUMENTED), iq_exit_code(IQ_QUERY_FAILED),
                    iq_exit_code(IQ_UNEXPECTED)};
    for (int i = 0; i < 4; i++) {
        for (int j = i + 1; j < 4; j++) {
            CHECK(codes[i] != codes[j]);
        }
        CHECK(codes[i] != IQ_EXIT_USAGE);
    }
    CHECK(IQ_EXIT_USAGE == 2);
}

static void t_errno_names(void)
{
    CHECK(strcmp(iq_errno_name(0), "0") == 0);
    CHECK(strcmp(iq_errno_name(EPERM), "EPERM") == 0);
    CHECK(strcmp(iq_errno_name(EINVAL), "EINVAL") == 0);
    CHECK(strcmp(iq_errno_name(EFAULT), "EFAULT") == 0);
    CHECK(strcmp(iq_errno_name(ENOMEM), "ENOMEM") == 0);
    CHECK(strcmp(iq_errno_name(EBUSY), "EBUSY") == 0);
    CHECK(strcmp(iq_errno_name(ENOSYS), "ENOSYS") == 0);
    CHECK(strcmp(iq_errno_name(EINTR), "EINTR") == 0);
    CHECK(strcmp(iq_errno_name(ENOTSUP), "ENOTSUP") == 0);
    CHECK(strcmp(iq_errno_name(ECANCELED), "ECANCELED") == 0);
    CHECK(strcmp(iq_errno_name(9999), "E?") == 0);
    CHECK(strcmp(iq_errno_name(-5), "E?") == 0);
}

static void t_parse(void)
{
    char err[96];
    int dry = 7;
    char *a0[] = {"p"};
    CHECK(iq_parse(1, a0, &dry, err, sizeof err) == 0 && dry == 0);
    char *a1[] = {"p", "--dry-run"};
    CHECK(iq_parse(2, a1, &dry, err, sizeof err) == 0 && dry == 1);
    char *a2[] = {"p", "--dry-run", "--dry-run"};
    CHECK(iq_parse(3, a2, &dry, err, sizeof err) == 1);
    CHECK(strstr(err, "twice") != NULL);
    char *a3[] = {"p", "--execute"};
    CHECK(iq_parse(2, a3, &dry, err, sizeof err) == 1);
    CHECK(strstr(err, "--execute") != NULL);
    char *a4[] = {"p", ""};
    CHECK(iq_parse(2, a4, &dry, err, sizeof err) == 1);
    char *a5[] = {"p", "--dry-run", "extra"};
    CHECK(iq_parse(3, a5, &dry, err, sizeof err) == 1);
    char *a6[] = {"p", "--dry-run "};
    CHECK(iq_parse(2, a6, &dry, err, sizeof err) == 1); /* trailing space is not the option */
    char *a7[] = {"p", "-dry-run"};
    CHECK(iq_parse(2, a7, &dry, err, sizeof err) == 1);
    /* a very long argument is truncated in the message, never overflows the buffer */
    char longarg[400];
    memset(longarg, 'x', sizeof longarg - 1);
    longarg[sizeof longarg - 1] = 0;
    char *a8[] = {"p", longarg};
    char small[16];
    CHECK(iq_parse(2, a8, &dry, small, sizeof small) == 1);
    CHECK(strlen(small) < sizeof small);
}

int main(void)
{
    t_real_constants();
    t_sentinel_constants();
    t_verdict_distinct();
    t_errno_names();
    t_parse();
    printf("test_iq_core: %d checks, %d failed\n", g_checks, g_failed);
    return g_failed != 0;
}
