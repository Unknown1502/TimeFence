/* Host test for c4_expect.h (pure logic only; says nothing about QNX behaviour). */
#include <stdio.h>
#include <string.h>

#include "c4_expect.h"

static int g_checks, g_fail;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        g_checks++;                                                                                \
        if (!(c)) {                                                                                \
            g_fail++;                                                                              \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
        }                                                                                          \
    } while (0)

int main(void)
{
    /* SchedSet(): success is rc != -1, errno ignored (a stale errno must not turn a success into a failure) */
    CHECK(c4_obs_schedset(0, 0) == 0);
    CHECK(c4_obs_schedset(0, EPERM) == 0);
    CHECK(c4_obs_schedset(2, ESRCH) == 0);          /* QNX may return a non-zero non-error value */
    CHECK(c4_obs_schedset(-1, ESRCH) == ESRCH);
    CHECK(c4_obs_schedset(-1, EPERM) == EPERM);
    CHECK(c4_obs_schedset(-1, EINVAL) == EINVAL);
    CHECK(c4_obs_schedset(-1, 0) == -1);            /* failure with no errno: visible anomaly */
    CHECK(c4_obs_schedset(-1, -5) == -1);

    /* SchedSet_r(): returns the error number itself */
    CHECK(c4_obs_schedset_r(0) == 0);
    CHECK(c4_obs_schedset_r(EPERM) == EPERM);
    CHECK(c4_obs_schedset_r(ESRCH) == ESRCH);
    CHECK(c4_obs_schedset_r(-1) == -1);             /* the _r contract forbids -1 */
    CHECK(c4_obs_schedset_r(-5) == -1);             /* any negative value is normalised to the anomaly code, not passed through */

    /* the two calls must agree */
    CHECK(c4_agree(0, 0));
    CHECK(c4_agree(ESRCH, ESRCH));
    CHECK(!c4_agree(0, ESRCH));
    CHECK(!c4_agree(EPERM, ESRCH));
    CHECK(!c4_agree(-1, 0));

    /* verdicts: every documented expectation against match, mismatch and unknown errno */
    CHECK(c4_verdict(C4_EXP_OK, 0) == C4_V_MATCH_DOC);
    CHECK(c4_verdict(C4_EXP_OK, ESRCH) == C4_V_DIFFERS_FROM_DOC);      /* the recorded same-uid observation */
    CHECK(c4_verdict(C4_EXP_OK, EPERM) == C4_V_DIFFERS_FROM_DOC);
    CHECK(c4_verdict(C4_EXP_EPERM, EPERM) == C4_V_MATCH_DOC);
    CHECK(c4_verdict(C4_EXP_EPERM, ESRCH) == C4_V_DIFFERS_FROM_DOC);   /* ESRCH where the docs say EPERM */
    CHECK(c4_verdict(C4_EXP_EPERM, 0) == C4_V_DIFFERS_FROM_DOC);       /* success where permission is required */
    CHECK(c4_verdict(C4_EXP_ESRCH, ESRCH) == C4_V_MATCH_DOC);
    CHECK(c4_verdict(C4_EXP_ESRCH, EPERM) == C4_V_DIFFERS_FROM_DOC);
    CHECK(c4_verdict(C4_EXP_ESRCH, 0) == C4_V_DIFFERS_FROM_DOC);
    CHECK(c4_verdict(C4_EXP_EINVAL, EINVAL) == C4_V_MATCH_DOC);
    CHECK(c4_verdict(C4_EXP_EINVAL, ESRCH) == C4_V_DIFFERS_FROM_DOC);
    CHECK(c4_verdict(C4_EXP_OK, EBUSY) == C4_V_DIFFERS_FROM_DOC);      /* an errno the table does not know */
    CHECK(c4_verdict(C4_EXP_EPERM, EBUSY) == C4_V_DIFFERS_FROM_DOC);
    CHECK(c4_verdict(C4_EXP_NONE, 0) == C4_V_NO_DOC_EXPECTATION);
    CHECK(c4_verdict(C4_EXP_NONE, EPERM) == C4_V_NO_DOC_EXPECTATION);
    CHECK(c4_verdict(C4_EXP_OK, -1) == C4_V_ANOMALY);                  /* anomaly outranks everything */
    CHECK(c4_verdict(C4_EXP_NONE, -1) == C4_V_ANOMALY);

    /* mapping and names */
    CHECK(c4_exp_from_errno(0) == C4_EXP_OK);
    CHECK(c4_exp_from_errno(EPERM) == C4_EXP_EPERM);
    CHECK(c4_exp_from_errno(ESRCH) == C4_EXP_ESRCH);
    CHECK(c4_exp_from_errno(EINVAL) == C4_EXP_EINVAL);
    CHECK(c4_exp_from_errno(EBUSY) == C4_EXP_NONE);
    CHECK(c4_exp_from_errno(-1) == C4_EXP_NONE);
    /* the names are written into the evidence file and parsed by the analysis: exact text, not a prefix */
    CHECK(strcmp(c4_verdict_name(C4_V_MATCH_DOC), "MATCH_DOC") == 0);
    CHECK(strcmp(c4_verdict_name(C4_V_DIFFERS_FROM_DOC), "DIFFERS_FROM_DOC") == 0);
    CHECK(strcmp(c4_verdict_name(C4_V_NO_DOC_EXPECTATION), "NO_DOC_EXPECTATION") == 0);
    CHECK(strcmp(c4_verdict_name(C4_V_ANOMALY), "ANOMALY") == 0);
    CHECK(strcmp(c4_exp_name(C4_EXP_OK), "OK") == 0);
    CHECK(strcmp(c4_exp_name(C4_EXP_EPERM), "EPERM") == 0);
    CHECK(strcmp(c4_exp_name(C4_EXP_ESRCH), "ESRCH") == 0);
    CHECK(strcmp(c4_exp_name(C4_EXP_EINVAL), "EINVAL") == 0);
    CHECK(strcmp(c4_exp_name(C4_EXP_NONE), "NONE") == 0);

    /* restore decision: only a successful change must be undone */
    CHECK(c4_needs_restore(0));
    CHECK(!c4_needs_restore(ESRCH));
    CHECK(!c4_needs_restore(EPERM));
    CHECK(!c4_needs_restore(-1));

    /* priority guard */
    CHECK(!c4_prio_ok(0));
    CHECK(c4_prio_ok(1));
    CHECK(c4_prio_ok(10));
    CHECK(c4_prio_ok(80));
    CHECK(!c4_prio_ok(81));
    CHECK(!c4_prio_ok(-3));

    printf("test_c4_expect: %d checks, %d failed\n", g_checks, g_fail);
    return g_fail == 0 ? 0 : 1;
}
