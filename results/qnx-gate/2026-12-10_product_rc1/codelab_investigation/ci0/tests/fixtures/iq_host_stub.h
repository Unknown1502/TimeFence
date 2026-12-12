/* iq_host_stub.h - HOST TEST ONLY.  A fake of the three QNX symbols instr_query.c uses, so that its real main() can be run on
 * the development host.  The constant values are copied from the installed SDK header (target/qnx/usr/include/sys/trace.h,
 * QNX 8.0.0): _NTO_TRACE_QUERYSUPPORT = (1<<28)|41, _NTO_TRACE_NOINSTRSUPP = 0, _NTO_TRACE_SUPPINSTR = 1.
 * The fake TraceEvent() returns the value of the environment variable IQ_STUB_RC and sets errno from IQ_STUB_ERRNO;
 * it records every call in the file named by IQ_STUB_CALLLOG (if set), so a test can prove the call was or was NOT made. */
#ifndef IQ_HOST_STUB_H
#define IQ_HOST_STUB_H
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

#define _NTO_TRACE_QUERYSUPPORT (((unsigned)0x00000001u << 28) | 41u)
#define _NTO_TRACE_NOINSTRSUPP (0x00000000u)
#define _NTO_TRACE_SUPPINSTR (0x00000001u << 0)

static inline int TraceEvent(int code, ...)
{
    const char *log = getenv("IQ_STUB_CALLLOG");
    if (log != NULL) {
        FILE *f = fopen(log, "a");
        if (f != NULL) {
            fprintf(f, "TraceEvent(0x%08x)\n", (unsigned)code);
            fclose(f);
        }
    }
    if ((unsigned)code != (unsigned)_NTO_TRACE_QUERYSUPPORT) {
        errno = EINVAL; /* any other command is a test failure */
        return -1;
    }
    const char *e = getenv("IQ_STUB_ERRNO");
    if (e != NULL) {
        errno = atoi(e);
    }
    const char *r = getenv("IQ_STUB_RC");
    return r != NULL ? atoi(r) : -1;
}
#endif
