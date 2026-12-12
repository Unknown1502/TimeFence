/* iq_core.h - pure decision logic of the CI-0 instrumentation query probe.  PREPARED, NOT EXECUTED ON ANY TARGET.
 *
 * The probe asks the RUNNING kernel one question: TraceEvent(_NTO_TRACE_QUERYSUPPORT).  Documented result
 * (QNX 8.0 TraceEvent() page): _NTO_TRACE_SUPPINSTR if instrumentation is enabled, _NTO_TRACE_NOINSTRSUPP if it is not,
 * -1 with errno set on error.  SDK header sys/trace.h (installed 8.0.0): NOINSTRSUPP = 0x0, SUPPINSTR = 0x1 (bit 0).
 *
 * This header contains no QNX include: the constants arrive as arguments, so the host tests can use sentinel values and
 * prove the logic does not depend on the particular numbers.
 *
 * Verdicts are kept apart on purpose:
 *   IQ_INSTRUMENTED      rc has the SUPPINSTR bit (extra bits are reported, never hidden)
 *   IQ_NOT_INSTRUMENTED  rc is exactly NOINSTRSUPP: the kernel answered "no instrumentation"
 *   IQ_QUERY_FAILED      rc == -1: the call itself failed (errno is the evidence); says NOTHING about instrumentation
 *   IQ_UNEXPECTED        any other value (a documented-contract violation); says NOTHING about instrumentation
 */
#ifndef IQ_CORE_H
#define IQ_CORE_H

#include <errno.h>
#include <stdio.h>
#include <string.h>

typedef enum { IQ_INSTRUMENTED = 0, IQ_NOT_INSTRUMENTED = 1, IQ_QUERY_FAILED = 2, IQ_UNEXPECTED = 3 } iq_verdict_t;

typedef struct {
    iq_verdict_t verdict;
    unsigned extra_bits; /* bits of rc other than the SUPPINSTR flag, when INSTRUMENTED */
} iq_result_t;

#define IQ_EXIT_INSTRUMENTED 0
#define IQ_EXIT_USAGE 2
#define IQ_EXIT_NOT_INSTRUMENTED 10
#define IQ_EXIT_QUERY_FAILED 11
#define IQ_EXIT_UNEXPECTED 12

static inline iq_result_t iq_classify(int rc, unsigned supp_flag, unsigned noinstr_value)
{
    iq_result_t r = {IQ_UNEXPECTED, 0u};
    if (rc == -1) {
        r.verdict = IQ_QUERY_FAILED;
        return r;
    }
    if (rc < 0) {
        return r; /* negative but not -1: outside the documented contract */
    }
    unsigned u = (unsigned)rc;
    if (u == noinstr_value) {
        r.verdict = IQ_NOT_INSTRUMENTED;
        return r;
    }
    if ((u & supp_flag) != 0u) {
        r.verdict = IQ_INSTRUMENTED;
        r.extra_bits = u & ~supp_flag;
        return r;
    }
    return r; /* nonzero without the support flag */
}

static inline const char *iq_verdict_name(iq_verdict_t v)
{
    switch (v) {
    case IQ_INSTRUMENTED: return "INSTRUMENTED";
    case IQ_NOT_INSTRUMENTED: return "NOT_INSTRUMENTED";
    case IQ_QUERY_FAILED: return "QUERY_FAILED";
    default: return "UNEXPECTED_RETURN";
    }
}

static inline int iq_exit_code(iq_verdict_t v)
{
    switch (v) {
    case IQ_INSTRUMENTED: return IQ_EXIT_INSTRUMENTED;
    case IQ_NOT_INSTRUMENTED: return IQ_EXIT_NOT_INSTRUMENTED;
    case IQ_QUERY_FAILED: return IQ_EXIT_QUERY_FAILED;
    default: return IQ_EXIT_UNEXPECTED;
    }
}

/* errno names for the errors TraceEvent() documents (EPERM, ENOTSUP, EINVAL, EFAULT, ENOMEM, EBUSY, ECANCELED) plus ENOSYS/EINTR
 * (a kernel without the call).  Anything else prints as "E?": the numeric value is always printed beside it. */
static inline const char *iq_errno_name(int e)
{
    switch (e) {
    case 0: return "0";
    case EPERM: return "EPERM";
    case EINVAL: return "EINVAL";
    case EFAULT: return "EFAULT";
    case ENOMEM: return "ENOMEM";
    case EBUSY: return "EBUSY";
    case ENOSYS: return "ENOSYS";
    case EINTR: return "EINTR";
#ifdef ENOTSUP
    case ENOTSUP: return "ENOTSUP";
#endif
#ifdef ECANCELED
    case ECANCELED: return "ECANCELED";
#endif
    default: return "E?";
    }
}

/* Strict command line: no argument, or exactly --dry-run.  Returns 0 and sets *dry, or 1 with a message in err. */
static inline int iq_parse(int argc, char **argv, int *dry, char *err, size_t errn)
{
    *dry = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--dry-run") == 0) {
            if (*dry) {
                snprintf(err, errn, "--dry-run given twice");
                return 1;
            }
            *dry = 1;
        } else {
            snprintf(err, errn, "unknown argument: %.40s", argv[i]);
            return 1;
        }
    }
    return 0;
}

#endif /* IQ_CORE_H */
