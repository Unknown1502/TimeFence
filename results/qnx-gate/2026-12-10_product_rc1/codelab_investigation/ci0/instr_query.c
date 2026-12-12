/* instr_query.c - CI-0 one-call instrumentation query probe.  PREPARED, NOT EXECUTED ON ANY TARGET.
 *
 * Asks the RUNNING kernel whether kernel-event instrumentation is enabled:  TraceEvent(_NTO_TRACE_QUERYSUPPORT).
 * Documented (QNX 8.0 TraceEvent() page, "Query" category): needs no PROCMGR_AID_TRACE ability; returns
 * _NTO_TRACE_SUPPINSTR if instrumentation is enabled, _NTO_TRACE_NOINSTRSUPP if it is not, -1 and errno on error.
 *
 * It changes nothing: no tracing is started, no buffer is allocated, no kernel setting is touched, nothing is written
 * to disk, no other process is contacted.  It does not read the guest image's build recipe and infers nothing from file
 * names: the only evidence is the return value of the call.
 *
 * usage:  instr_query [--dry-run]
 *   --dry-run   prints what would be called and exits 0 WITHOUT calling TraceEvent()
 * stdout: "# ..." comment lines, then
 *   IQ_RESULT=INSTRUMENTED|NOT_INSTRUMENTED|QUERY_FAILED|UNEXPECTED_RETURN
 *   IQ_RC=<decimal> IQ_RC_HEX=<hex>  IQ_ERRNO=<n> IQ_ERRNO_NAME=<name>   (errno is meaningful only for QUERY_FAILED)
 *   # EXIT_STATUS=<n>
 * exit status: 0 INSTRUMENTED, 10 NOT_INSTRUMENTED, 11 QUERY_FAILED, 12 UNEXPECTED_RETURN, 2 usage.
 * It is bounded by alarm(10).
 *
 * Host testing: compiled with -DIQ_HOST_STUB it uses tests/fixtures/iq_host_stub.h (a fake TraceEvent whose result comes
 * from the environment), so the real main() can be exercised without a QNX kernel.  That build is never used on a target.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#ifdef IQ_HOST_STUB
#include "iq_host_stub.h"
#else
#include <sys/neutrino.h>
#include <sys/trace.h>
#endif

#include "iq_core.h"

int main(int argc, char **argv)
{
    char err[96];
    int dry = 0;
    if (iq_parse(argc, argv, &dry, err, sizeof err) != 0) {
        fprintf(stderr, "instr_query: %s\nusage: instr_query [--dry-run]\n", err);
        printf("# EXIT_STATUS=%d\n", IQ_EXIT_USAGE);
        return IQ_EXIT_USAGE;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    printf("# instr_query v1\n# api=TraceEvent(_NTO_TRACE_QUERYSUPPORT) command=0x%08x\n", (unsigned)_NTO_TRACE_QUERYSUPPORT);
    printf("# header constants: _NTO_TRACE_SUPPINSTR=0x%x _NTO_TRACE_NOINSTRSUPP=0x%x\n", (unsigned)_NTO_TRACE_SUPPINSTR,
           (unsigned)_NTO_TRACE_NOINSTRSUPP);
    if (dry) {
        printf("DRY_RUN=1 (TraceEvent() NOT called)\n# EXIT_STATUS=0\n");
        return 0;
    }
    alarm(10);
    errno = 0;
    int rc = TraceEvent(_NTO_TRACE_QUERYSUPPORT);
    int e = errno;
    iq_result_t r = iq_classify(rc, (unsigned)_NTO_TRACE_SUPPINSTR, (unsigned)_NTO_TRACE_NOINSTRSUPP);
    int ex = iq_exit_code(r.verdict);
    printf("IQ_RESULT=%s\n", iq_verdict_name(r.verdict));
    printf("IQ_RC=%d IQ_RC_HEX=0x%08x\n", rc, (unsigned)rc);
    if (r.verdict == IQ_QUERY_FAILED) {
        printf("IQ_ERRNO=%d IQ_ERRNO_NAME=%s\n", e, iq_errno_name(e));
    }
    if (r.verdict == IQ_INSTRUMENTED && r.extra_bits != 0u) {
        printf("IQ_EXTRA_BITS=0x%x (not interpreted)\n", r.extra_bits);
    }
    printf("# EXIT_STATUS=%d\n", ex);
    return ex;
}
