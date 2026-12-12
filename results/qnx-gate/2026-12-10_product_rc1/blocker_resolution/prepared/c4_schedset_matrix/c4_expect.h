/* c4_expect.h - pure decision logic for the C4 direct SchedSet() permission matrix.
 *
 * No QNX header is included: this file is compiled and tested on the host (test_c4_expect.c) and used unchanged by
 * c4_matrix.c on the target.  It does three things only:
 *   1. normalise what SchedSet() and SchedSet_r() report into one "observed code" (0 = success, else an errno value);
 *   2. compare that code with what the QNX 8.0 documentation says should happen (the "doc expectation");
 *   3. decide whether a successful change must be undone.
 * It never decides pass/fail for the frozen gate row C4 (that row is INFORMATIONAL in docs/TRACEABILITY.md).
 * A result that differs from the documentation is reported as DIFFERS_FROM_DOC, not as a failure of TimeFence.
 *
 * Documentation sources (fetched 2026-12-10, see RESEARCH_SOURCES.md):
 *   SchedSet():  PROCMGR_AID_SCHEDULE needed for a process whose user ID differs from the caller's real or effective uid;
 *                PROCMGR_AID_PRIORITY needed above the maximum priority allowed to unprivileged processes;
 *                errors EINVAL (bad policy), EPERM (missing permission), ESRCH (no such process or thread).
 *                SchedSet() sets errno and returns -1; SchedSet_r() returns the error number and does NOT set errno.
 *                tid == 0 means the calling thread and pid is ignored.
 */
#ifndef C4_EXPECT_H
#define C4_EXPECT_H

#include <errno.h>
#include <stddef.h>

typedef enum {
    C4_EXP_OK = 0,      /* the documentation says the call succeeds */
    C4_EXP_EPERM = 1,   /* the documentation says EPERM */
    C4_EXP_ESRCH = 2,   /* the documentation says ESRCH */
    C4_EXP_EINVAL = 3,  /* the documentation says EINVAL */
    C4_EXP_NONE = 4     /* the documentation gives no expectation: record only */
} c4_exp_t;

typedef enum {
    C4_V_MATCH_DOC = 0,
    C4_V_DIFFERS_FROM_DOC = 1,
    C4_V_NO_DOC_EXPECTATION = 2,
    C4_V_ANOMALY = 3 /* the observation itself is not self-consistent (see c4_agree) */
} c4_verdict_t;

/* Observed code of SchedSet(): rc is the return value, err the errno captured immediately after the call.
 * Success is rc != -1 (the documentation: "Any other value returned indicates success"); errno is meaningless then.
 * A failure with errno == 0 cannot happen by contract; it is mapped to -1 so that it is visible as an anomaly. */
static inline int c4_obs_schedset(int rc, int err)
{
    if (rc != -1) {
        return 0;
    }
    return err > 0 ? err : -1;
}

/* Observed code of SchedSet_r(): it returns EOK (0) on success or an error number; it must never return -1.
 * A negative return is mapped to -1 (anomaly), a positive return is the error number. */
static inline int c4_obs_schedset_r(int ret)
{
    if (ret == 0) {
        return 0;
    }
    return ret > 0 ? ret : -1;
}

/* The two calls were made on the same, unchanged input and must report the same outcome. A difference means the
 * observation is not trustworthy (state changed between the calls, or a call misbehaved): it is reported, not averaged. */
static inline int c4_agree(int obs_schedset, int obs_schedset_r)
{
    return obs_schedset == obs_schedset_r;
}

static inline c4_exp_t c4_exp_from_errno(int e)
{
    switch (e) {
    case 0:
        return C4_EXP_OK;
    case EPERM:
        return C4_EXP_EPERM;
    case ESRCH:
        return C4_EXP_ESRCH;
    case EINVAL:
        return C4_EXP_EINVAL;
    default:
        return C4_EXP_NONE;
    }
}

/* Compare one observation with one documentation expectation. */
static inline c4_verdict_t c4_verdict(c4_exp_t doc, int obs)
{
    if (obs < 0) {
        return C4_V_ANOMALY;
    }
    if (doc == C4_EXP_NONE) {
        return C4_V_NO_DOC_EXPECTATION;
    }
    return c4_exp_from_errno(obs) == doc ? C4_V_MATCH_DOC : C4_V_DIFFERS_FROM_DOC;
}

static inline const char *c4_verdict_name(c4_verdict_t v)
{
    switch (v) {
    case C4_V_MATCH_DOC:
        return "MATCH_DOC";
    case C4_V_DIFFERS_FROM_DOC:
        return "DIFFERS_FROM_DOC";
    case C4_V_NO_DOC_EXPECTATION:
        return "NO_DOC_EXPECTATION";
    case C4_V_ANOMALY:
        return "ANOMALY";
    }
    return "ANOMALY";
}

static inline const char *c4_exp_name(c4_exp_t e)
{
    switch (e) {
    case C4_EXP_OK:
        return "OK";
    case C4_EXP_EPERM:
        return "EPERM";
    case C4_EXP_ESRCH:
        return "ESRCH";
    case C4_EXP_EINVAL:
        return "EINVAL";
    case C4_EXP_NONE:
        return "NONE";
    }
    return "NONE";
}

/* A successful SchedSet changed the target: it must be put back. A failed one changed nothing. */
static inline int c4_needs_restore(int obs)
{
    return obs == 0;
}

/* Priority guard: the matrix only ever asks for the values below. Anything else is refused before any call is made.
 * lo/hi are the bounds the program itself uses (never above 80 even for the "above unprivileged maximum" case). */
static inline int c4_prio_ok(int prio)
{
    return prio >= 1 && prio <= 80;
}

#endif /* C4_EXPECT_H */
