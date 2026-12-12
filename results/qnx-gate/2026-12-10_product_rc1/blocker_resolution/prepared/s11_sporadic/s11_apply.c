/* s11_apply.c - PREPARED, NOT EXECUTED.  Applies (or previews, or reverts) a SCHED_SPORADIC configuration to every thread of ONE
 * process: the S11 baseline arm "the S1 workload with the hog's threads set to SCHED_SPORADIC instead of TimeFence" (TEST_PLAN.md).
 *
 * It contains no pass/fail criterion; it reports what it did and what the kernel answered, one line per thread:
 *   TID <tid> policy=<n> prio=<n>                        the thread as found (SchedGet)
 *   WOULD_SET tid=<t> ... (dry run: SchedSet is NOT called)
 *   SET tid=<t> rc=<n> errno=<n>                        SchedSet(pid, tid, SCHED_SPORADIC, ...)   (rc -1 + errno on failure)
 *   READBACK tid=<t> policy=<n> prio=<n> low=<n> max_repl=<n> period_ns=<n> budget_ns=<n>
 *   REVERT tid=<t> rc=<n> errno=<n>                     SchedSet(pid, tid, SCHED_RR, prio)
 * Default mode is a dry run.  --apply is required to change anything.  It refuses pid < 2 (the process manager), its own pid, an
 * unreadable /proc entry, and more than S11_MAX_TIDS threads.  It never calls SchedSet on a thread it could not first read.
 * Needs root or PROCMGR_AID_SCHEDULE for a process of another uid (see the C4 matrix). */
#include <devctl.h>
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/neutrino.h>
#include <sys/procfs.h>
#include <unistd.h>

#include "s11_params.h"

#define S11_MAX_TIDS 64

static int list_tids(int pid, int *tids, int max, int *n_out)
{
    char path[40];
    snprintf(path, sizeof path, "/proc/%d/ctl", pid);
    int fd = open(path, O_RDONLY);
    if (fd == -1) {
        return errno;
    }
    int n = 0, rc = EOK;
    procfs_status st;
    for (int next = 1; n < max; next = (int)st.tid + 1) {
        memset(&st, 0, sizeof st);
        st.tid = (pthread_t)next;
        rc = devctl(fd, DCMD_PROC_TIDSTATUS, &st, sizeof st, NULL); /* returns an error number, does not set errno */
        if (rc != EOK) {
            break;
        }
        tids[n++] = (int)st.tid;
    }
    close(fd);
    *n_out = n;
    return (rc == ESRCH || rc == EOK || n > 0) ? 0 : rc;
}

static void ts_of(int64_t ns, struct timespec *t)
{
    int64_t s;
    long n;
    s11_ns_split(ns, &s, &n);
    t->tv_sec = (time_t)s;
    t->tv_nsec = n;
}

int main(int argc, char **argv)
{
    char err[160];
    s11_cfg_t cfg;
    if (s11_parse(argc, argv, &cfg, err, sizeof err) != 0) {
        fprintf(stderr, "s11_apply: %s\n", err);
        fprintf(stderr, "usage: s11_apply --pid P [--budget-permille 250] [--period-ms 10] [--normal-prio 30] [--low-prio 1] [--max-repl 4] [--apply | --revert-rr PRIO]\n");
        return 2;
    }
    s11_params_t p;
    if (s11_make(cfg.permille, (int64_t)cfg.period_ms * 1000000LL, cfg.normal_prio, cfg.low_prio, cfg.max_repl, &p, err, sizeof err) != 0) {
        fprintf(stderr, "s11_apply: %s\n", err);
        return 2;
    }
    if (cfg.pid == (int)getpid()) {
        fprintf(stderr, "s11_apply: refusing to change its own scheduling\n");
        return 2;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm(30);
    printf("# tool=s11_apply version=1 pid=%d mode=%s permille=%d period_ns=%lld budget_ns=%lld normal=%d low=%d max_repl=%d revert_prio=%d\n", cfg.pid,
           cfg.mode == S11_APPLY ? "apply" : cfg.mode == S11_REVERT ? "revert" : "dry-run", cfg.permille, (long long)p.period_ns, (long long)p.budget_ns,
           p.normal_prio, p.low_prio, p.max_repl, cfg.revert_prio);
    int tids[S11_MAX_TIDS], n = 0;
    int lrc = list_tids(cfg.pid, tids, S11_MAX_TIDS, &n);
    if (lrc != 0 || n == 0) {
        printf("LIST_FAILED rc=%d n=%d\n", lrc, n);
        return 3;
    }
    if (n >= S11_MAX_TIDS) {
        printf("TOO_MANY_THREADS n>=%d: refusing to change a partial set\n", S11_MAX_TIDS);
        return 3;
    }
    int failed = 0;
    for (int i = 0; i < n; i++) {
        struct sched_param sp;
        memset(&sp, 0, sizeof sp);
        errno = 0;
        int pol = SchedGet((pid_t)cfg.pid, tids[i], &sp);
        if (pol == -1) {
            printf("TID %d SCHEDGET_FAILED errno=%d: thread skipped, nothing changed\n", tids[i], errno);
            failed++;
            continue;
        }
        printf("TID %d policy=%d prio=%d\n", tids[i], pol, sp.sched_priority);
        if (cfg.mode == S11_DRY) {
            printf("WOULD_SET tid=%d policy=SCHED_SPORADIC(%d) prio=%d low=%d max_repl=%d period_ns=%lld budget_ns=%lld\n", tids[i], SCHED_SPORADIC,
                   p.normal_prio, p.low_prio, p.max_repl, (long long)p.period_ns, (long long)p.budget_ns);
            continue;
        }
        struct sched_param want;
        memset(&want, 0, sizeof want);
        int policy;
        if (cfg.mode == S11_APPLY) {
            policy = SCHED_SPORADIC;
            want.sched_priority = p.normal_prio;
            want.sched_ss_low_priority = p.low_prio;
            want.sched_ss_max_repl = p.max_repl;
            ts_of(p.period_ns, &want.sched_ss_repl_period);
            ts_of(p.budget_ns, &want.sched_ss_init_budget);
        } else {
            policy = SCHED_RR;
            want.sched_priority = cfg.revert_prio;
        }
        errno = 0;
        int rc = SchedSet((pid_t)cfg.pid, tids[i], policy, &want);
        int e = errno;
        printf("%s tid=%d rc=%d errno=%d\n", cfg.mode == S11_APPLY ? "SET" : "REVERT", tids[i], rc, rc == -1 ? e : 0);
        if (rc == -1) {
            failed++;
        }
        struct sched_param rb;
        memset(&rb, 0, sizeof rb);
        int rpol = SchedGet((pid_t)cfg.pid, tids[i], &rb);
        if (rpol == -1) {
            printf("READBACK tid=%d FAILED errno=%d\n", tids[i], errno);
            failed++;
        } else {
            printf("READBACK tid=%d policy=%d prio=%d low=%d max_repl=%d period_ns=%lld budget_ns=%lld\n", tids[i], rpol, rb.sched_priority,
                   rb.sched_ss_low_priority, rb.sched_ss_max_repl, (long long)rb.sched_ss_repl_period.tv_sec * 1000000000LL + rb.sched_ss_repl_period.tv_nsec,
                   (long long)rb.sched_ss_init_budget.tv_sec * 1000000000LL + rb.sched_ss_init_budget.tv_nsec);
        }
    }
    printf("S11_APPLY_DONE threads=%d failed=%d\n", n, failed);
    return failed == 0 ? 0 : 4;
}
