/* c4_matrix.c - direct SchedSet()/SchedSet_r() permission matrix for gate row C4.  PREPARED, NOT EXECUTED.
 *
 * Why: docs/TRACEABILITY.md C4 is INFORMATIONAL because the first attempt stopped at open(/proc/<pid>/ctl) (EPERM) and the
 * isolation run (results/qnx-gate/2026-12-10_c4_isolation) saw ESRCH from SchedGet/SchedSet(pid, tid=1) even for a process
 * of the SAME uid, which contradicts the QNX 8.0 documentation (PROCMGR_AID_SCHEDULE is only needed when the target's uid
 * differs from the caller's real or effective uid).  That run never tried an allowed ability, a denied ability, an invalid
 * pid or tid, or SchedSet_r().  This program does, and records every return value and errno separately.
 *
 * It contains no TimeFence code, never opens /proc/<pid>/ctl, never touches a process it did not create, and never enrols
 * anything.  Every target is a throw-away child that sleeps; every successful change is undone; each case is bounded.
 *
 * usage (root only):  c4_matrix [--limit S] [--uid-a N] [--uid-b M]
 *   --limit  hard stop in seconds, 20..300 (default 90)         --uid-a / --uid-b  two distinct non-root numeric uids
 *   (defaults 1000 and 2000; they need not exist in a password file, setuid() takes numbers)
 *
 * Output (stdout): "# ..." environment lines, one "CASE ..." line per case, then "SUMMARY ..." and "C4_MATRIX_DONE".
 * The verdict is MATCH_DOC / DIFFERS_FROM_DOC / ANOMALY against the documentation; it is not a pass/fail verdict of TimeFence.
 */
#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/neutrino.h>
#include <sys/procmgr.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <unistd.h>

#include "c4_expect.h"

#define TARGET_PRIO 10
#define LOWER_PRIO 9
#define HIGH_PRIO 70 /* above the usual unprivileged maximum of 63 (procnto -P); asserted only as a documented expectation */

typedef enum { CM_ROOT, CM_ROOT_SCHED_DENIED, CM_USER, CM_USER_SCHED_ALLOWED, CM_USER_PRIO_ALLOWED } cmode_t;
typedef enum { TK_PROC, TK_SELF, TK_SELF_BOGUS_PID, TK_BAD_PID, TK_BAD_TID, TK_BAD_POLICY } tkind_t;
typedef enum { TU_NONE, TU_ROOT, TU_A, TU_B } tuid_t;

typedef struct {
    const char *id;
    const char *desc;
    cmode_t cm;
    tkind_t tk;
    tuid_t tu;
    int want_prio;
    c4_exp_t doc;
} cas_t;

static const cas_t CASES[] = {
    { "K01", "root changes its own thread (tid 0)", CM_ROOT, TK_SELF, TU_NONE, LOWER_PRIO, C4_EXP_OK },
    { "K02", "root, tid 0 with a bogus pid: pid must be ignored", CM_ROOT, TK_SELF_BOGUS_PID, TU_NONE, LOWER_PRIO, C4_EXP_OK },
    { "K03", "root, invalid policy 9999", CM_ROOT, TK_BAD_POLICY, TU_NONE, LOWER_PRIO, C4_EXP_EINVAL },
    { "K04", "root, pid that does not exist, tid 1", CM_ROOT, TK_BAD_PID, TU_NONE, LOWER_PRIO, C4_EXP_ESRCH },
    { "K05", "root, valid pid, tid 9999 that does not exist", CM_ROOT, TK_BAD_TID, TU_A, LOWER_PRIO, C4_EXP_ESRCH },
    { "K06", "root -> process of uid A (control)", CM_ROOT, TK_PROC, TU_A, LOWER_PRIO, C4_EXP_OK },
    { "K07", "root with PROCMGR_AID_SCHEDULE denied -> process of uid A", CM_ROOT_SCHED_DENIED, TK_PROC, TU_A, LOWER_PRIO, C4_EXP_EPERM },
    { "K08", "uid A, default abilities -> process of the SAME uid A", CM_USER, TK_PROC, TU_A, LOWER_PRIO, C4_EXP_OK },
    { "K09", "uid A, default abilities -> process of uid B", CM_USER, TK_PROC, TU_B, LOWER_PRIO, C4_EXP_EPERM },
    { "K10", "uid A, default abilities -> root process", CM_USER, TK_PROC, TU_ROOT, LOWER_PRIO, C4_EXP_EPERM },
    { "K11", "uid A with PROCMGR_AID_SCHEDULE allowed -> process of uid B", CM_USER_SCHED_ALLOWED, TK_PROC, TU_B, LOWER_PRIO, C4_EXP_OK },
    { "K12", "uid A with PROCMGR_AID_SCHEDULE allowed -> root process", CM_USER_SCHED_ALLOWED, TK_PROC, TU_ROOT, LOWER_PRIO, C4_EXP_OK },
    { "K13", "uid A changes its own thread to a lower priority", CM_USER, TK_SELF, TU_NONE, LOWER_PRIO, C4_EXP_OK },
    { "K14", "uid A raises its own priority above the unprivileged maximum, no ability", CM_USER, TK_SELF, TU_NONE, HIGH_PRIO, C4_EXP_EPERM },
    { "K15", "uid A with PROCMGR_AID_PRIORITY allowed raises its own priority above the maximum", CM_USER_PRIO_ALLOWED, TK_SELF, TU_NONE, HIGH_PRIO, C4_EXP_OK },
};
#define NCASES ((int)(sizeof CASES / sizeof CASES[0]))

static int g_uid_a = 1000, g_uid_b = 2000;

static int uid_of(tuid_t t)
{
    switch (t) {
    case TU_ROOT:
        return 0;
    case TU_A:
        return g_uid_a;
    case TU_B:
        return g_uid_b;
    case TU_NONE:
        break;
    }
    return -1;
}

static const char *cm_name(cmode_t c)
{
    switch (c) {
    case CM_ROOT:
        return "root_default";
    case CM_ROOT_SCHED_DENIED:
        return "root_SCHEDULE_denied";
    case CM_USER:
        return "user_default";
    case CM_USER_SCHED_ALLOWED:
        return "user_SCHEDULE_allowed";
    case CM_USER_PRIO_ALLOWED:
        return "user_PRIORITY_allowed";
    }
    return "?";
}

static pid_t find_bogus_pid(void)
{
    static const pid_t cand[] = { 0x3FFFF000, 0x2FFFF000, 0x1FFFF000, 3999999, 2999999, 1999999 };
    for (unsigned i = 0; i < sizeof cand / sizeof cand[0]; i++) {
        for (pid_t p = cand[i]; p < cand[i] + 64; p++) {
            if (kill(p, 0) == -1 && errno == ESRCH) {
                return p;
            }
        }
    }
    return -1;
}

static int drop_to(int uid)
{
    if (setgid((gid_t)uid) != 0 || setuid((uid_t)uid) != 0) {
        return -1;
    }
    return (getuid() == (uid_t)uid && geteuid() == (uid_t)uid) ? 0 : -1;
}

/* A throw-away target: SCHED_RR priority 10 (set while still root), then optionally another uid, then sleep. */
static pid_t make_target(int uid)
{
    int p[2];
    if (pipe(p) != 0) {
        return -1;
    }
    fflush(stdout);
    pid_t c = fork();
    if (c < 0) {
        close(p[0]);
        close(p[1]);
        return -1;
    }
    if (c == 0) {
        close(p[0]);
        alarm(40);
        struct sched_param sp;
        memset(&sp, 0, sizeof sp);
        sp.sched_priority = TARGET_PRIO;
        int ok = SchedSet(0, 0, SCHED_RR, &sp) != -1;
        if (ok && uid != 0 && drop_to(uid) != 0) {
            ok = 0;
        }
        char b = ok ? 'R' : 'F';
        (void)write(p[1], &b, 1);
        close(p[1]);
        for (;;) {
            sleep(1);
        }
    }
    close(p[1]);
    char b = 0;
    ssize_t n = read(p[0], &b, 1);
    close(p[0]);
    if (n != 1 || b != 'R') {
        kill(c, SIGKILL);
        waitpid(c, NULL, 0);
        return -1;
    }
    return c;
}

static int setup_abilities(cmode_t cm)
{
    switch (cm) {
    case CM_ROOT:
    case CM_USER:
        return 0;
    case CM_ROOT_SCHED_DENIED:
        return procmgr_ability(0, PROCMGR_ADN_ROOT | PROCMGR_AOP_DENY | PROCMGR_AID_SCHEDULE, PROCMGR_AID_EOL);
    case CM_USER_SCHED_ALLOWED:
        return procmgr_ability(0, PROCMGR_ADN_NONROOT | PROCMGR_AOP_ALLOW | PROCMGR_AID_SCHEDULE, PROCMGR_AID_EOL);
    case CM_USER_PRIO_ALLOWED:
        return procmgr_ability(0, PROCMGR_ADN_NONROOT | PROCMGR_AOP_ALLOW | PROCMGR_AID_PRIORITY, PROCMGR_AID_EOL);
    }
    return -1;
}

/* Runs in the forked caller. Prints exactly one CASE line, then exits. */
static void caller_body(const cas_t *k, pid_t tpid, pid_t bogus)
{
    alarm(15);
    int abil_rc = setup_abilities(k->cm);
    int is_user = (k->cm == CM_USER || k->cm == CM_USER_SCHED_ALLOWED || k->cm == CM_USER_PRIO_ALLOWED);
    int drop_rc = 0;
    if (abil_rc == 0 && is_user) {
        drop_rc = drop_to(g_uid_a);
    }
    if (abil_rc != 0 || drop_rc != 0) {
        printf("CASE id=%s caller=%s doc=%s status=SETUP_FAILED ability_rc=%d drop_rc=%d desc=\"%s\"\n", k->id, cm_name(k->cm),
               c4_exp_name(k->doc), abil_rc, drop_rc, k->desc);
        fflush(stdout);
        _exit(4);
    }

    pid_t pid = 0;
    int tid = 0, policy = SCHED_RR;
    struct sched_param base, want;
    memset(&base, 0, sizeof base);
    memset(&want, 0, sizeof want);
    switch (k->tk) {
    case TK_PROC:
        pid = tpid;
        tid = 1;
        base.sched_priority = TARGET_PRIO;
        break;
    case TK_BAD_TID:
        pid = tpid;
        tid = 9999;
        base.sched_priority = TARGET_PRIO;
        break;
    case TK_BAD_PID:
        pid = bogus;
        tid = 1;
        base.sched_priority = TARGET_PRIO;
        break;
    case TK_SELF_BOGUS_PID:
        pid = bogus;
        tid = 0;
        break;
    case TK_SELF:
    case TK_BAD_POLICY:
        pid = 0;
        tid = 0;
        break;
    }
    if (k->tk == TK_BAD_POLICY) {
        policy = 9999;
    }
    if (k->tk == TK_SELF || k->tk == TK_SELF_BOGUS_PID || k->tk == TK_BAD_POLICY) {
        struct sched_param me;
        memset(&me, 0, sizeof me);
        int pol = SchedGet(0, 0, &me);
        base.sched_priority = pol == -1 ? TARGET_PRIO : me.sched_priority;
        if (k->tk != TK_BAD_POLICY && pol != -1) {
            policy = pol; /* keep the caller's own policy */
        }
    }
    want.sched_priority = k->want_prio;
    if (!c4_prio_ok(want.sched_priority) || !c4_prio_ok(base.sched_priority)) {
        printf("CASE id=%s caller=%s doc=%s status=REFUSED_PRIORITY\n", k->id, cm_name(k->cm), c4_exp_name(k->doc));
        fflush(stdout);
        _exit(4);
    }

    /* SchedGet is recorded for context only (SchedGet needs the same ability as SchedSet per the documentation) */
    struct sched_param got;
    memset(&got, 0, sizeof got);
    errno = 0;
    int get_rc = SchedGet(pid, tid, &got);
    int get_err = errno;

    errno = 0;
    int rc1 = SchedSet(pid, tid, policy, &want);
    int err1 = errno;
    int obs1 = c4_obs_schedset(rc1, err1);
    int restore1 = -2; /* -2 = not needed */
    if (c4_needs_restore(obs1)) {
        restore1 = SchedSet(pid, tid, policy, &base) == -1 ? errno : 0;
    }

    int ret2 = SchedSet_r(pid, tid, policy, &want);
    int obs2 = c4_obs_schedset_r(ret2);
    int restore2 = -2;
    if (c4_needs_restore(obs2)) {
        restore2 = SchedSet(pid, tid, policy, &base) == -1 ? errno : 0;
    }

    int agree = c4_agree(obs1, obs2);
    c4_verdict_t v = agree ? c4_verdict(k->doc, obs1) : C4_V_ANOMALY;
    printf("CASE id=%s caller=%s caller_uid=%d target_uid=%d doc=%s get_rc=%d get_errno=%d get_policy=%d get_prio=%d "
           "set_rc=%d set_errno=%d obs=%d setr_ret=%d obs_r=%d agree=%d restore_set=%d restore_setr=%d verdict=%s desc=\"%s\"\n",
           k->id, cm_name(k->cm), (int)getuid(), uid_of(k->tu), c4_exp_name(k->doc), get_rc, get_err, get_rc == -1 ? -1 : get_rc,
           get_rc == -1 ? -1 : got.sched_priority, rc1, err1, obs1, ret2, obs2, agree, restore1, restore2, c4_verdict_name(v), k->desc);
    fflush(stdout);
    _exit(0);
}

static int run_case(const cas_t *k, pid_t bogus)
{
    pid_t tpid = -1;
    if (k->tk == TK_PROC || k->tk == TK_BAD_TID) {
        tpid = make_target(uid_of(k->tu));
        if (tpid < 0) {
            printf("CASE id=%s caller=%s doc=%s status=TARGET_SETUP_FAILED desc=\"%s\"\n", k->id, cm_name(k->cm), c4_exp_name(k->doc), k->desc);
            return -1;
        }
    }
    fflush(stdout);
    pid_t c = fork();
    if (c < 0) {
        printf("CASE id=%s status=FORK_FAILED errno=%d\n", k->id, errno);
        if (tpid > 0) {
            kill(tpid, SIGKILL);
            waitpid(tpid, NULL, 0);
        }
        return -1;
    }
    if (c == 0) {
        caller_body(k, tpid, bogus);
    }
    int st = 0;
    waitpid(c, &st, 0);
    if (tpid > 0) {
        kill(tpid, SIGKILL);
        waitpid(tpid, NULL, 0);
    }
    if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
        printf("# case %s caller exit status raw=%d\n", k->id, st);
        return -1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    int limit = 90;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--limit") == 0 && i + 1 < argc) {
            limit = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--uid-a") == 0 && i + 1 < argc) {
            g_uid_a = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--uid-b") == 0 && i + 1 < argc) {
            g_uid_b = atoi(argv[++i]);
        } else {
            fprintf(stderr, "usage: c4_matrix [--limit S] [--uid-a N] [--uid-b M]\n");
            return 2;
        }
    }
    if (limit < 20 || limit > 300 || g_uid_a < 1 || g_uid_a > 65000 || g_uid_b < 1 || g_uid_b > 65000 || g_uid_a == g_uid_b) {
        fprintf(stderr, "invalid arguments (limit 20..300, two distinct uids 1..65000)\n");
        return 2;
    }
    if (geteuid() != 0) {
        fprintf(stderr, "c4_matrix must start as root (it creates processes of other uids); refusing\n");
        return 2;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm((unsigned)limit);

    struct utsname u;
    uname(&u);
    printf("# tool=c4_matrix version=1\n# uname=%s %s %s\n# uid=%d euid=%d pid=%d uid_a=%d uid_b=%d limit_s=%d\n", u.sysname, u.release,
           u.version, (int)getuid(), (int)geteuid(), (int)getpid(), g_uid_a, g_uid_b, limit);
    pid_t bogus = find_bogus_pid();
    printf("# bogus_pid=%d\n", (int)bogus);
    if (bogus < 0) {
        printf("# no unused pid found: cases needing one are skipped\n");
    }

    int ran = 0, failed = 0;
    for (int i = 0; i < NCASES; i++) {
        const cas_t *k = &CASES[i];
        if ((k->tk == TK_BAD_PID || k->tk == TK_SELF_BOGUS_PID) && bogus < 0) {
            printf("CASE id=%s status=SKIPPED_NO_BOGUS_PID\n", k->id);
            failed++;
            continue;
        }
        ran++;
        if (run_case(k, bogus) != 0) {
            failed++;
        }
    }
    int left = 0;
    while (waitpid(-1, NULL, WNOHANG) > 0) {
        left++;
    }
    printf("SUMMARY cases=%d ran=%d failed_or_skipped=%d reaped_leftover=%d\n", NCASES, ran, failed, left);
    printf("C4_MATRIX_DONE\n");
    return failed == 0 ? 0 : 3;
}
