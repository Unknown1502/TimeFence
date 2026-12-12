/* Spike C: enumerate another process's threads, demote them with SchedSet, verify
 * independently, restore, verify again.
 *
 * Usage: spike_sched <pid> --threads N [--prio P] [--hold-ms M]
 *   C1 DCMD_PROC_TIDSTATUS enumeration (records which /proc path works); PASS only if it finds exactly
 *      N + 1 tids (main + N workers of `spike_hog --threads N`) and ends with ESRCH (docs/GATE.md;
 *      logic in spike_criteria.h, host-tested). --threads is required so C1 cannot pass on any count.
 *   C2 SchedSet(pid, tid, policy, prio=P) on each thread; verified by SchedGet AND procfs real_priority
 *   C3 restore original policy+priority; verified the same way
 *   C4 run as a non-root uid to record the permission error (expected EPERM)
 * Run C1-C3 as root, then repeat as an unprivileged uid for C4.
 * Target: `spike_hog --threads 2 --seconds 60` (expect 3 tids: main + 2 workers).
 * STATUS: written against QNX 8.0 docs. NOT YET COMPILED OR RUN on QNX.
 */
#include <devctl.h>
#include <fcntl.h>
#include <sched.h>
#include <stdlib.h>
#include <sys/neutrino.h>
#include <sys/procfs.h>

#include "spike_common.h"
#include "spike_criteria.h"

#define MAX_TIDS 256

struct th {
    int tid;
    int policy;
    struct sched_param orig;
};

/* The 8.0 docs say "a file descriptor for the process" without naming the path. Try both. */
static int open_proc(pid_t pid, char *used, size_t used_len)
{
    static const char *const suffix[] = { "ctl", "as" };
    for (size_t i = 0; i < sizeof suffix / sizeof suffix[0]; i++) {
        snprintf(used, used_len, "/proc/%d/%s", (int)pid, suffix[i]);
        int fd = open(used, O_RDONLY);
        if (fd != -1) {
            return fd;
        }
        printf("open(%s) failed errno=%d (%s)\n", used, errno, strerror(errno));
    }
    return -1;
}

/* devctl() returns an error number (EOK on success), it does not set errno. */
static int tid_status(int fd, int tid, procfs_status *st)
{
    memset(st, 0, sizeof *st);
    st->tid = tid;
    return devctl(fd, DCMD_PROC_TIDSTATUS, st, sizeof *st, NULL);
}

/* Verify a thread's priority through two independent paths. */
static int verify(int fd, pid_t pid, int tid, int want_prio, int *got_sched, int *got_procfs)
{
    struct sched_param sp;
    procfs_status st;
    *got_sched = SchedGet(pid, tid, &sp) == -1 ? -1 : sp.sched_priority;
    *got_procfs = (tid_status(fd, tid, &st) == EOK && (int)st.tid == tid) ? st.real_priority : -1;
    return *got_sched == want_prio && *got_procfs == want_prio;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s <pid> --threads N [--prio P] [--hold-ms M]\n", argv[0]);
        return 2;
    }
    pid_t pid = (pid_t)atoi(argv[1]);
    int low = 1, hold_ms = 1000, expect_workers = 0;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--threads") == 0 && i + 1 < argc) {
            expect_workers = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            low = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--hold-ms") == 0 && i + 1 < argc) {
            hold_ms = atoi(argv[++i]);
        } else {
            fprintf(stderr, "unknown argument: %s\n", argv[i]);
            return 2;
        }
    }
    if (pid <= 0 || low < 1 || hold_ms < 0) {
        fprintf(stderr, "invalid arguments (priority 0 is reserved for the idle thread)\n");
        return 2;
    }
    if (expect_workers < 1) {
        fprintf(stderr, "--threads N is required (N = the hog's worker count): C1 needs the expected thread count\n");
        return 2;
    }
    sp_print_env("spike_sched");

    char path[64];
    int fd = open_proc(pid, path, sizeof path);
    if (fd == -1) {
        SP_RESULT("C1", 0, "cannot open /proc/%d/{ctl,as}", (int)pid);
        return 1;
    }

    /* C1 */
    struct th ths[MAX_TIDS];
    int n = 0, rc;
    procfs_status st;
    printf("CSV,spike_sched,tid,policy,priority,real_priority,state\n");
    for (int next = 1; n < MAX_TIDS; next = (int)st.tid + 1) {
        rc = tid_status(fd, next, &st);
        if (rc != EOK) {
            break;
        }
        ths[n].tid = (int)st.tid;
        printf("CSV,spike_sched,%d,%d,%d,%d,%d\n", (int)st.tid, st.policy, st.priority, st.real_priority, st.state);
        n++;
    }
    int c1_ok = sp_c1_count_ok(n, expect_workers, rc == ESRCH);
    SP_RESULT("C1", c1_ok, "path=%s tids_found=%d tids_expected=%lld (main + %d workers) terminating_rc=%d (%s)", path, n,
              (long long)expect_workers + 1, expect_workers, rc, strerror(rc));
    if (n == 0) {
        close(fd);
        return 1;
    }

    /* Capture originals first so a partial failure can still restore everything. */
    for (int i = 0; i < n; i++) {
        ths[i].policy = SchedGet(pid, ths[i].tid, &ths[i].orig);
        if (ths[i].policy == -1) {
            SP_RESULT("C2", 0, "SchedGet(tid %d) failed errno=%d (%s)", ths[i].tid, errno, strerror(errno));
            close(fd);
            return 1;
        }
    }

    /* C2 */
    int c2_ok = 1, demoted = 0;
    for (int i = 0; i < n; i++) {
        struct sched_param sp = ths[i].orig; /* keep sporadic fields intact */
        sp.sched_priority = low;
        if (SchedSet(pid, ths[i].tid, ths[i].policy, &sp) == -1) {
            int e = errno;
            c2_ok = 0;
            printf("SchedSet(tid %d -> %d) failed errno=%d (%s)\n", ths[i].tid, low, e, strerror(e));
            SP_INFO("C4", "SchedSet as uid=%d euid=%d -> errno=%d (%s)", (int)getuid(), (int)geteuid(), e,
                    strerror(e));
            break;
        }
        demoted = i + 1;
        int gs, gp;
        int ok = verify(fd, pid, ths[i].tid, low, &gs, &gp);
        c2_ok &= ok;
        printf("verify demote tid=%d want=%d SchedGet=%d procfs.real_priority=%d %s\n", ths[i].tid, low, gs, gp,
               ok ? "OK" : "MISMATCH");
    }
    SP_RESULT("C2", c2_ok && demoted == n, "demoted %d/%d threads to %d", demoted, n, low);

    sp_sleep_ns((int64_t)hold_ms * 1000000LL);

    /* C3: restore whatever was demoted, even after a partial C2 failure. */
    int c3_ok = 1;
    for (int i = 0; i < demoted; i++) {
        if (SchedSet(pid, ths[i].tid, ths[i].policy, &ths[i].orig) == -1) {
            c3_ok = 0;
            printf("restore tid=%d failed errno=%d (%s)\n", ths[i].tid, errno, strerror(errno));
            continue;
        }
        int gs, gp;
        int ok = verify(fd, pid, ths[i].tid, ths[i].orig.sched_priority, &gs, &gp);
        c3_ok &= ok;
        printf("verify restore tid=%d want=%d SchedGet=%d procfs.real_priority=%d %s\n", ths[i].tid,
               ths[i].orig.sched_priority, gs, gp, ok ? "OK" : "MISMATCH");
    }
    if (demoted > 0) {
        SP_RESULT("C3", c3_ok, "restored %d threads", demoted);
    }
    close(fd);
    return (c1_ok && c2_ok && c3_ok) ? 0 : 1;
}
