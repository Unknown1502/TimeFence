/* Supplemental spike C4: observe the error of SchedGet()/SchedSet() on another process's thread,
 * WITHOUT opening /proc first.
 *
 * Why: gate row C4 ("run as a non-root uid with no extra abilities, record the error code, expected EPERM")
 * was never observed for SchedSet itself: spike_sched stops at open(/proc/<pid>/ctl) (EPERM) and prints C1 FAIL
 * before it reaches SchedSet. This program isolates the scheduling call. It adds an observation; it does not
 * replace or redefine C4 in docs/GATE.md.
 *
 * Usage: spike_c4 <pid> <tid> [--prio P] [--assume-policy N --assume-orig-prio M]
 *   C4a SchedGet(pid, tid)                          -> rc, errno, policy, priority
 *   C4b SchedSet(pid, tid, same policy, prio P)      -> rc, errno   (default P = 1, a demotion)
 *   C4c if C4b succeeded: SchedSet back to the original policy/priority and verify with SchedGet
 * If C4a fails and --assume-policy/--assume-orig-prio are given, C4b/C4c still run using those values as the
 * "original" (the test hog's known SCHED_RR=2, priority 10), so SchedSet is observed independently of SchedGet.
 * All three lines are INFO: they record behaviour, they are not a pass/fail verdict.
 * The caller must pick targets it is allowed to touch in the experiment (a hog started by the test); the program never
 * enumerates or touches any process other than the pid given. A restore is attempted whenever a change succeeded.
 */
#include <stdlib.h>
#include <sched.h>
#include <sys/neutrino.h>

#include "spike_common.h"

int main(int argc, char **argv)
{
    if (argc < 3) {
        fprintf(stderr, "usage: %s <pid> <tid> [--prio P]\n", argv[0]);
        return 2;
    }
    pid_t pid = (pid_t)atoi(argv[1]);
    int tid = atoi(argv[2]);
    int prio = 1;
    int assume_policy = -1, assume_orig = -1;
    for (int i = 3; i < argc; i++) {
        if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            prio = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--assume-policy") == 0 && i + 1 < argc) {
            assume_policy = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--assume-orig-prio") == 0 && i + 1 < argc) {
            assume_orig = atoi(argv[++i]);
        } else {
            fprintf(stderr, "unknown argument: %s\n", argv[i]);
            return 2;
        }
    }
    if (pid <= 0 || tid <= 0 || prio < 1 || prio > 255) {
        fprintf(stderr, "invalid arguments\n");
        return 2;
    }
    sp_print_env("spike_c4");

    struct sched_param orig;
    memset(&orig, 0, sizeof orig);
    errno = 0;
    int policy = SchedGet(pid, tid, &orig);
    int e1 = errno;
    SP_INFO("C4a", "SchedGet(pid=%d,tid=%d) rc=%d errno=%d (%s) priority=%d", (int)pid, tid, policy, e1,
            strerror(e1), policy == -1 ? -1 : orig.sched_priority);
    if (policy == -1) {
        if (assume_policy < 0 || assume_orig < 1) {
            return 0;
        }
        policy = assume_policy;
        orig.sched_priority = assume_orig;
        SP_INFO("C4a", "SchedGet failed; continuing with assumed original policy=%d priority=%d", policy, assume_orig);
    }

    struct sched_param want;
    memset(&want, 0, sizeof want);
    want.sched_priority = prio;
    errno = 0;
    int rc = SchedSet(pid, tid, policy, &want);
    int e2 = errno;
    SP_INFO("C4b", "SchedSet(pid=%d,tid=%d,policy=%d,prio=%d) rc=%d errno=%d (%s)", (int)pid, tid, policy, prio, rc,
            e2, strerror(e2));
    if (rc == -1) {
        return 0;
    }

    errno = 0;
    int rc2 = SchedSet(pid, tid, policy, &orig);
    int e3 = errno;
    struct sched_param now;
    memset(&now, 0, sizeof now);
    int pol_now = SchedGet(pid, tid, &now);
    SP_INFO("C4c", "restore SchedSet rc=%d errno=%d (%s); verify SchedGet policy=%d priority=%d (want policy=%d priority=%d)",
            rc2, e3, strerror(e3), pol_now, pol_now == -1 ? -1 : now.sched_priority, policy, orig.sched_priority);
    return (rc2 == 0 && pol_now == policy && now.sched_priority == orig.sched_priority) ? 0 : 1;
}
