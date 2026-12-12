/* Governor core tests against a FAKE platform (scripted processes, threads and clock).
 * Proves the decision/enforcement/restore logic only. It says nothing about QNX behaviour:
 * that is covered by the target integration tests (tests/target/). */
#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include "timefence/governor.h"
#include "tf_test.h"

#define MS TF_NS_PER_MS
#define MAXTH 80

typedef struct {
    int32_t tid;
    int policy, prio;
    bool alive;
} fthread_t;

typedef struct {
    int32_t pid;
    bool alive;
    tf_ns_t cpu;
    int nth;
    fthread_t th[MAXTH];
    bool stopped;
    tf_ns_t armed; /* last relative arm value; 0 = disarmed */
    tf_ns_t cpu_deadline;
    bool timer_expired;
    bool has_timer;
} fproc_t;

typedef struct {
    tf_ns_t now;
    fproc_t procs[6];
    int set_errno;     /* when nonzero, set_sched fails with this errno */
    int list_errno;
    int set_calls, arm_calls, arm_abs_calls, stop_calls, cont_calls, release_calls;
    int stop_errno;    /* when nonzero, stop_proc fails with this errno */
} fake_t;

static fproc_t *fp(fake_t *f, int32_t pid)
{
    for (int i = 0; i < 6; i++) {
        if (f->procs[i].alive && f->procs[i].pid == pid) {
            return &f->procs[i];
        }
    }
    return NULL;
}

static fproc_t *spawn(fake_t *f, int32_t pid, int nth, int prio)
{
    for (int i = 0; i < 6; i++) {
        if (!f->procs[i].alive) {
            fproc_t *p = &f->procs[i];
            memset(p, 0, sizeof *p);
            p->pid = pid;
            p->alive = true;
            p->nth = nth;
            for (int k = 0; k < nth; k++) {
                p->th[k] = (fthread_t){ k + 1, 2 /* SCHED_RR */, prio, true };
            }
            return p;
        }
    }
    return NULL;
}

static int f_now(void *c, tf_ns_t *o)
{
    *o = ((fake_t *)c)->now;
    return 0;
}
static int f_read(void *c, int32_t pid, tf_ns_t *o)
{
    fproc_t *p = fp(c, pid);
    if (p == NULL) {
        return ESRCH;
    }
    *o = p->cpu;
    return 0;
}
static int f_list(void *c, int32_t pid, int32_t *t, int max, int *n)
{
    fake_t *f = c;
    fproc_t *p = fp(f, pid);
    if (f->list_errno != 0) {
        return f->list_errno;
    }
    if (p == NULL) {
        return ESRCH;
    }
    *n = 0;
    for (int k = 0; k < p->nth && *n < max; k++) {
        if (p->th[k].alive) {
            t[(*n)++] = p->th[k].tid;
        }
    }
    return 0;
}
static fthread_t *fth(fake_t *f, int32_t pid, int32_t tid)
{
    fproc_t *p = fp(f, pid);
    for (int k = 0; p != NULL && k < p->nth; k++) {
        if (p->th[k].alive && p->th[k].tid == tid) {
            return &p->th[k];
        }
    }
    return NULL;
}
static int f_get(void *c, int32_t pid, int32_t tid, int *pol, int *prio)
{
    fthread_t *t = fth(c, pid, tid);
    if (t == NULL) {
        return ESRCH;
    }
    *pol = t->policy;
    *prio = t->prio;
    return 0;
}
static int f_set(void *c, int32_t pid, int32_t tid, int pol, int prio)
{
    fake_t *f = c;
    f->set_calls++;
    if (f->set_errno != 0) {
        return f->set_errno;
    }
    fthread_t *t = fth(f, pid, tid);
    if (t == NULL) {
        return ESRCH;
    }
    t->policy = pol;
    t->prio = prio;
    return 0;
}
static int f_arm(void *c, int32_t pid, tf_ns_t rel)
{
    fake_t *f = c;
    fproc_t *p = fp(f, pid);
    f->arm_calls++;
    if (p == NULL) {
        return ESRCH;
    }
    p->armed = rel;
    p->cpu_deadline = rel == 0 ? 0 : p->cpu + rel;
    p->has_timer = p->has_timer || rel != 0;
    if (rel == 0) {
        p->timer_expired = false;
    }
    return 0;
}
static int f_arm_abs(void *c, int32_t pid, tf_ns_t deadline)
{
    fake_t *f = c;
    fproc_t *p = fp(f, pid);
    f->arm_abs_calls++;
    if (p == NULL) {
        return ESRCH;
    }
    p->cpu_deadline = deadline;
    p->armed = deadline > p->cpu ? deadline - p->cpu : 0;
    p->has_timer = true;
    p->timer_expired = false;
    return 0;
}
static int f_timer_expired(void *c, int32_t pid, bool *expired)
{
    fproc_t *p = fp(c, pid);
    if (p == NULL || expired == NULL) {
        return ESRCH;
    }
    *expired = p->timer_expired;
    return 0;
}
static int f_rel(void *c, int32_t pid)
{
    ((fake_t *)c)->release_calls++;
    fproc_t *p = fp(c, pid);
    if (p != NULL) {
        p->has_timer = false;
        p->armed = 0;
        p->cpu_deadline = 0;
        p->timer_expired = false;
    }
    return 0;
}
static int f_stop(void *c, int32_t pid)
{
    fake_t *f = c;
    fproc_t *p = fp(f, pid);
    f->stop_calls++;
    if (f->stop_errno != 0) {
        return f->stop_errno;
    }
    if (p == NULL) {
        return ESRCH;
    }
    p->stopped = true;
    return 0;
}
static int f_cont(void *c, int32_t pid)
{
    fake_t *f = c;
    fproc_t *p = fp(f, pid);
    f->cont_calls++;
    if (p == NULL) {
        return ESRCH;
    }
    p->stopped = false;
    return 0;
}

static tf_platform_t plat_for(fake_t *f)
{
    tf_platform_t p = {
        .ctx = f,
        .now_ns = f_now,
        .read_cpu = f_read,
        .list_tids = f_list,
        .get_sched = f_get,
        .set_sched = f_set,
        .arm_cpu = f_arm,
        .release = f_rel,
        .stop_proc = f_stop,
        .cont_proc = f_cont,
        .arm_cpu_abs = f_arm_abs,
        .cpu_timer_expired = f_timer_expired
    };
    return p;
}

static tf_gov_t *new_gov(fake_t *f, uint32_t ncpu)
{
    static tf_gov_t g; /* big: keep off the stack */
    tf_platform_t p = plat_for(f);
    memset(f, 0, sizeof *f);
    f->now = 1000 * MS;
    CHECK_ST(tf_gov_init(&g, &p, ncpu, MS, 99), TF_OK);
    return &g;
}

static tf_status_t cmd(tf_gov_t *g, const char *line, char *reply, size_t rl)
{
    return tf_gov_command(g, line, strlen(line), reply, rl);
}

static int count_events(const tf_gov_t *g, tf_ev_kind_t k)
{
    int n = 0;
    uint64_t newest = g->next_seq, oldest = newest > TF_EV_RING ? newest - TF_EV_RING + 1 : 1;
    for (uint64_t s = oldest; s <= newest; s++) {
        n += g->ring[(s - 1) % TF_EV_RING].kind == k ? 1 : 0;
    }
    return n;
}

static void init_validation(void)
{
    fake_t f;
    tf_gov_t g;
    tf_platform_t p = plat_for(&f);
    CHECK_ST(tf_gov_init(&g, &p, 1, 0, 1), TF_EINVAL);
    CHECK_ST(tf_gov_init(&g, &p, 0, MS, 1), TF_EINVAL);
    CHECK_ST(tf_gov_init(NULL, &p, 1, MS, 1), TF_EINVAL);
    CHECK_ST(tf_gov_init(&g, NULL, 1, MS, 1), TF_EINVAL);
    p.cont_proc = NULL;
    CHECK_ST(tf_gov_init(&g, &p, 1, MS, 1), TF_EINVAL);
    p = plat_for(&f);
    CHECK_ST(tf_gov_init(&g, &p, 1, MS, 1), TF_OK);
}

static void create_join_arms_share(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 10), *b = spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create web budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK(strncmp(r, "OK", 2) == 0);
    a->cpu = 5 * MS; /* CPU used before the join must not count */
    CHECK_ST(cmd(g, "join web pid=100", r, sizeof r), TF_OK);
    CHECK_EQ_U64(a->armed, 20 * MS); /* 20% of 100 ms on 1 cpu, one member */
    CHECK_ST(cmd(g, "join web pid=101", r, sizeof r), TF_OK);
    CHECK_EQ_U64(a->armed, 10 * MS); /* shared between two members */
    CHECK_EQ_U64(b->armed, 10 * MS);
    CHECK(g->parts[0].enforced == false);
    CHECK_EQ_U64(f.set_calls, 0); /* joining alone must never touch priorities */
}

static void budget_exhaustion_enforces_and_window_restores(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 3, 10);
    CHECK_ST(cmd(g, "create web budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join web pid=100", r, sizeof r), TF_OK);
    f.now += 30 * MS;
    a->cpu += 19 * MS; /* just under: remaining 1 ms == epsilon -> enforce at <= epsilon */
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(g->parts[0].enforced);
    for (int k = 0; k < 3; k++) {
        CHECK_EQ_U64(a->th[k].prio, TF_LOW_PRIO);
        CHECK_EQ_U64(a->th[k].policy, 2);
    }
    CHECK_EQ_U64(a->armed, 0); /* timer disarmed while enforced */
    CHECK_EQ_U64(count_events(g, TF_EV_ENFORCE), 1);
    /* a second pulse while enforced must not re-demote or emit again */
    int sets = f.set_calls;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_EQ_U64(f.set_calls, sets);
    CHECK_EQ_U64(count_events(g, TF_EV_ENFORCE), 1);
    /* next window: priorities restored exactly, timer re-armed with a fresh share */
    tf_ns_t dl = 0;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_OK);
    CHECK_EQ_U64(dl, 1030 * MS + 25 * MS); /* leak check (window/4 after enforcement) comes before the window end */
    f.now = 1000 * MS + 100 * MS;
    a->cpu += 2 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK(!g->parts[0].enforced);
    for (int k = 0; k < 3; k++) {
        CHECK_EQ_U64(a->th[k].prio, 10);
    }
    CHECK_EQ_U64(a->armed, 19 * MS); /* the 1 ms prior-window overrun reduces the next share */
    CHECK_EQ_U64(count_events(g, TF_EV_RESTORE), 1);
    CHECK_EQ_U64(count_events(g, TF_EV_WINDOW), 1);
    const tf_partition_t *p = tf_acct_get(&g->acct, 0);
    CHECK_EQ_U64(p->windows, 1);
    CHECK_EQ_U64(p->overruns, 1); /* 21 ms consumed > 20 ms budget: counted, not hidden */
    CHECK_EQ_U64(p->max_overshoot_ns, 1 * MS);
}

static void hard_mode_stops_and_continues(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 10);
    CHECK_ST(cmd(g, "create hogs budget=10 window=50ms mode=hard", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join hogs pid=100", r, sizeof r), TF_OK);
    a->cpu += 6 * MS;
    f.now += 10 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(a->stopped);
    CHECK_EQ_U64(f.stop_calls, 1);
    CHECK_EQ_U64(f.set_calls, 0); /* hard mode does not touch priorities */
    f.now += 40 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK(!a->stopped);
    CHECK_EQ_U64(f.cont_calls, 1);
}

static void mode_change_applies_to_next_enforcement(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=50ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 6 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_EQ_U64(a->th[0].prio, TF_LOW_PRIO); /* adaptive enforcement active */
    CHECK_ST(cmd(g, "modify p mode=hard", r, sizeof r), TF_OK);
    f.now += 50 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK); /* restore must use the mode the enforcement used (adaptive) */
    CHECK_EQ_U64(a->th[0].prio, 10);
    CHECK(!a->stopped);
    CHECK_EQ_U64(f.cont_calls, 0);
    a->cpu += 6 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(a->stopped); /* next enforcement is hard */
}

static void join_refusals(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    spawn(&f, 100, 1, 10);
    spawn(&f, 99, 1, 10); /* the governor itself (self_pid = 99) */
    CHECK_ST(cmd(g, "create a budget=10 window=50ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "create b budget=10 window=50ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join a pid=1", r, sizeof r), TF_EINVAL);
    CHECK(strncmp(r, "ERR", 3) == 0);
    CHECK_ST(cmd(g, "join a pid=99", r, sizeof r), TF_EINVAL); /* never enrol the governor */
    CHECK_ST(cmd(g, "join a pid=555", r, sizeof r), TF_ENOENT);
    CHECK_ST(cmd(g, "join nosuch pid=100", r, sizeof r), TF_ENOENT);
    CHECK_ST(cmd(g, "join a pid=100", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join b pid=100", r, sizeof r), TF_EEXIST); /* one partition per pid */
    CHECK_ST(cmd(g, "join a pid=100", r, sizeof r), TF_EEXIST);
    CHECK_EQ_U64(f.set_calls, 0);
}

static void bad_commands_never_change_state(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    CHECK_ST(cmd(g, "", r, sizeof r), TF_EINVAL);
    CHECK_ST(cmd(g, "frobnicate", r, sizeof r), TF_EINVAL);
    CHECK_ST(cmd(g, "create x budget=20", r, sizeof r), TF_EINVAL);
    CHECK_ST(cmd(g, "create x budget=20 window=1ms", r, sizeof r), TF_ERANGE); /* below 5 ticks */
    CHECK_ST(cmd(g, "create x budget=0 window=10ms", r, sizeof r), TF_ERANGE);
    CHECK_ST(cmd(g, "create x budget=60 window=10ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "create y budget=50 window=10ms", r, sizeof r), TF_ENOSPC); /* > 100% total */
    CHECK_ST(cmd(g, "create x budget=1 window=10ms", r, sizeof r), TF_EEXIST);
    CHECK_ST(cmd(g, "modify x budget=101", r, sizeof r), TF_ERANGE);
    CHECK_ST(cmd(g, "remove nosuch", r, sizeof r), TF_ENOENT);
    CHECK(strncmp(r, "ERR", 3) == 0);
    for (const char *p = r; *p != '\0'; p++) {
        CHECK(*p >= 32 && *p < 127); /* single printable line */
    }
    CHECK_EQ_U64(g->next_seq, 1); /* only the one successful create produced an event */
    CHECK_ST(tf_gov_command(g, "create x\0budget=1", 17, r, sizeof r), TF_EINVAL); /* embedded NUL */
    tf_gov_command(g, "x", 1, r, 0); /* zero-length reply buffer must be safe */
}

static void exit_while_enforced(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create p budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK);
    a->cpu += 25 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(g->parts[0].enforced);
    a->alive = false;
    CHECK_ST(tf_gov_on_exit(g, 100), TF_OK);
    CHECK_ST(tf_gov_on_exit(g, 100), TF_ENOENT); /* duplicate notification is harmless */
    CHECK_EQ_U64(count_events(g, TF_EV_EXIT), 1);
    const tf_partition_t *p = tf_acct_get(&g->acct, 0);
    CHECK_EQ_U64(p->nmembers, 1);
    CHECK(p->incomplete);
    CHECK_ST(tf_gov_on_budget(g, 100), TF_ENOENT); /* stale pulse for a gone pid */
    /* pid reuse: a new process with the same pid can be enrolled afresh */
    spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
}

static void exit_detected_by_failed_read(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create p budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK);
    a->alive = false; /* died without a notification reaching us */
    f.now += 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->nmembers, 1);
    CHECK_EQ_U64(count_events(g, TF_EV_EXIT), 1);
}

static void remove_restores_first(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 15);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_EQ_U64(a->th[0].prio, TF_LOW_PRIO);
    CHECK_ST(cmd(g, "remove p", r, sizeof r), TF_OK);
    CHECK_EQ_U64(a->th[0].prio, 15); /* nobody left demoted with nobody tracking it */
    CHECK_EQ_U64(a->th[1].prio, 15);
    CHECK(!a->has_timer);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK); /* name is reusable */
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    CHECK(!g->parts[0].enforced);
}

static void new_thread_and_priority_escape_are_caught(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    /* S7: a thread created after the demotion; S5: an existing thread raises its own priority */
    a->th[2] = (fthread_t){ 3, 2, 20, true };
    a->nth = 3;
    a->th[0].prio = 25;
    tf_ns_t dl = 0;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_OK);
    CHECK(dl < 1000 * MS + 100 * MS); /* leak check is due before the window ends */
    f.now = dl;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(a->th[0].prio, TF_LOW_PRIO);
    CHECK_EQ_U64(a->th[2].prio, TF_LOW_PRIO);
    CHECK_EQ_U64(count_events(g, TF_EV_LEAK), 2);
    CHECK_EQ_U64(g->leaks, 2); /* one re-raised priority + one new thread, both counted */
    /* window end restores the ORIGINAL priorities, including the late thread's own */
    f.now = 1000 * MS + 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(a->th[0].prio, 10); /* original, not the escaped 25 */
    CHECK_EQ_U64(a->th[1].prio, 10);
    CHECK_EQ_U64(a->th[2].prio, 20);
}

static void shutdown_restores_and_reports_failures(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 12);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_EQ_U64(tf_gov_shutdown(g), 0);
    CHECK_EQ_U64(a->th[0].prio, 12);
    CHECK_EQ_U64(a->th[1].prio, 12);
    CHECK_EQ_U64(a->armed, 0);
    tf_ns_t dl;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_OK); /* members stay enrolled; window deadline remains */
    /* failure path: restore cannot set priorities (e.g. lost privilege): counted, not hidden */
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK); /* re-enforce (budget still exhausted) */
    f.set_errno = EPERM;
    CHECK(tf_gov_shutdown(g) >= 1);
    CHECK(count_events(g, TF_EV_ERROR) >= 1);
}

static void platform_errors_do_not_crash(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    f.list_errno = EACCES;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(g->parts[0].enforced); /* decision stands even though demotion failed */
    CHECK(g->platform_errors >= 1);
    CHECK(count_events(g, TF_EV_ERROR) >= 1);
    f.list_errno = 0;
    f.set_errno = EPERM;
    f.now += 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
}

static void many_threads_are_bounded(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, MAXTH, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    int demoted = 0;
    for (int k = 0; k < MAXTH; k++) {
        demoted += a->th[k].prio == TF_LOW_PRIO ? 1 : 0;
    }
    CHECK_EQ_U64(demoted, TF_MAX_SAVED_TIDS); /* bounded: the rest is reported, not silently ignored */
    CHECK(g->parts[0].members[0].truncated > 0);
    f.now += 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    for (int k = 0; k < MAXTH; k++) {
        CHECK_EQ_U64(a->th[k].prio, 10);
    }
}

static void join_into_exhausted_partition_is_enforced(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    fproc_t *b = spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK);
    CHECK_EQ_U64(b->th[0].prio, TF_LOW_PRIO); /* no free CPU window by joining late */
}

static void multicore_budget_scaling(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 4);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=25 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    CHECK_EQ_U64(a->armed, 100 * MS); /* 25% of 4 cpus x 100 ms */
}

static void events_since_and_ring_wrap(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128], buf[8192];
    spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=10ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    uint64_t next = 0, lost = 99;
    size_t n = tf_gov_events_since(g, 0, buf, sizeof buf, &next, &lost);
    CHECK(n > 0);
    CHECK(buf[n] == '\0');
    CHECK_EQ_U64(lost, 0);
    CHECK_EQ_U64(next, g->next_seq);
    CHECK(strstr(buf, "ev=CREATE") != NULL && strstr(buf, "ev=JOIN") != NULL);
    CHECK(strstr(buf, "part=p") != NULL);
    CHECK_EQ_U64(tf_gov_events_since(g, next, buf, sizeof buf, &next, &lost), 0); /* nothing new */
    for (int i = 0; i < TF_EV_RING + 50; i++) { /* wrap the ring with window events */
        f.now += 10 * MS;
        CHECK_ST(tf_gov_on_timer(g), TF_OK);
    }
    uint64_t cursor = next;
    n = tf_gov_events_since(g, cursor, buf, sizeof buf, &next, &lost);
    CHECK(lost > 0); /* the reader fell behind: told how many were dropped */
    CHECK(n > 0);
    char tiny[64];
    n = tf_gov_events_since(g, 0, tiny, sizeof tiny, &next, &lost);
    CHECK(n < sizeof tiny && tiny[n] == '\0'); /* never overruns, whole lines only */
    CHECK_EQ_U64(tf_gov_events_since(g, 0, tiny, 0, &next, &lost), 0);
}

static void partitions_text(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128], buf[2048];
    spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create web budget=12.5 window=20ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join web pid=100", r, sizeof r), TF_OK);
    size_t n = tf_gov_format_partitions(g, buf, sizeof buf);
    CHECK(n > 0 && buf[n] == '\0');
    CHECK(strstr(buf, "web budget=12.50% window_ns=20000000 mode=adaptive members=1") != NULL);
    CHECK(strstr(buf, "enforced=0") != NULL);
    char tiny[16];
    CHECK_EQ_U64(tf_gov_format_partitions(g, tiny, sizeof tiny), 0); /* whole lines only */
    CHECK_EQ_U64(tf_gov_format_partitions(g, tiny, 0), 0);
}

static void next_deadline_none_when_empty(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    tf_ns_t dl = 7;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_ENOENT);
    CHECK_EQ_U64(dl, 7);
}

static void late_timer_rolls_once(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=50 window=10ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    f.now += 1000 * MS; /* the governor was starved for 1 s */
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->windows, 1); /* one roll, not 100 catch-up rolls */
    tf_ns_t dl = 0;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_OK);
    CHECK_EQ_U64(dl, f.now + 10 * MS);
}

static void rollover_does_not_postpone_late_unexpired_cpu_deadline(void)
{
    const char *modes[] = { "adaptive", "hard" };
    for (size_t mode = 0; mode < sizeof modes / sizeof modes[0]; mode++) {
        for (int trial = 0; trial < 107; trial++) {
            fake_t f;
            tf_gov_t *g = new_gov(&f, 1);
            char command[96], r[128];
            fproc_t *a = spawn(&f, 100, 1, 10);
            (void)snprintf(command, sizeof command,
                           "create p budget=20 window=100ms mode=%s", modes[mode]);
            CHECK_ST(cmd(g, command, r, sizeof r), TF_OK);
            CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
            tf_ns_t original_deadline = a->cpu_deadline;
            CHECK_EQ_U64(original_deadline, 20 * MS);

            /* Replays the 107/240 probe cases: CPU passed the prior deadline but
             * timer_getexpstatus still reports not-expired at the window roll. */
            a->cpu = original_deadline + 8538 * 1000ull;
            f.now += 100 * MS;
            CHECK_ST(tf_gov_on_timer(g), TF_OK);

            CHECK_EQ_U64(a->cpu_deadline, original_deadline);
            CHECK_EQ_U64(f.arm_abs_calls, 1);
            CHECK(!g->parts[0].enforced); /* do not enforce early in the new window */
            CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->overruns, 1);
        }
    }
}

static void rollover_preserves_expired_unhandled_cpu_timer(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=20 window=100ms mode=hard", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    tf_ns_t original_deadline = a->cpu_deadline;
    a->cpu = original_deadline + 2 * MS;
    a->timer_expired = true;
    f.now += 100 * MS;

    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(a->cpu_deadline, original_deadline);
    CHECK_EQ_U64(f.arm_abs_calls, 1);
    CHECK(a->timer_expired); /* leave the expired arm intact until its pulse is handled */
    CHECK(!g->parts[0].enforced);
}

static void overrun_debt_is_repaid_by_unused_budget(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);

    a->cpu = 22 * MS;
    f.now += 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->debt_ns, 2 * MS);
    CHECK_EQ_U64(tf_acct_remaining(tf_acct_get(&g->acct, 0)), 18 * MS);

    a->cpu += 17 * MS;
    f.now += 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->debt_ns, 0);
    CHECK_EQ_U64(tf_acct_remaining(tf_acct_get(&g->acct, 0)), 20 * MS);
}

static void delayed_pulse_preserves_overrun_debt_across_rollover(void)
{
    const char *modes[] = { "adaptive", "hard" };
    for (size_t mode = 0; mode < sizeof modes / sizeof modes[0]; mode++) {
        fake_t f;
        tf_gov_t *g = new_gov(&f, 1);
        char command[96], r[128];
        fproc_t *a = spawn(&f, 100, 1, 10);
        (void)snprintf(command, sizeof command, "create p budget=20 window=10ms mode=%s", modes[mode]);
        CHECK_ST(cmd(g, command, r, sizeof r), TF_OK);
        CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);

        a->cpu = 8 * MS; /* prior window consumed 8 ms against a 2 ms budget */
        f.now += 10 * MS;
        CHECK_ST(tf_gov_on_timer(g), TF_OK);
        CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->debt_ns, 6 * MS);
        CHECK_EQ_U64(tf_acct_remaining(tf_acct_get(&g->acct, 0)), 0);
        CHECK(g->parts[0].enforced);
        if (mode == 0) {
            CHECK_EQ_U64(a->th[0].prio, TF_LOW_PRIO);
        } else {
            CHECK(a->stopped);
        }

        a->cpu += 1 * MS; /* delayed prior-window pulse arrives with low current-window CPU */
        CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
        CHECK_EQ_U64(tf_acct_consumed(tf_acct_get(&g->acct, 0)), 1 * MS);
        CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->debt_ns, 6 * MS);
        CHECK_EQ_U64(tf_acct_remaining(tf_acct_get(&g->acct, 0)), 0);
        CHECK(g->parts[0].enforced);
        CHECK_EQ_U64(g->enforcements, 1);
        CHECK_EQ_U64(count_events(g, TF_EV_PULSE), 1);
        CHECK_EQ_U64(count_events(g, TF_EV_ENFORCE), 1);
    }
}

static void idle_activation_discards_prior_debt(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu = 22 * MS;
    f.now += 100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->debt_ns, 2 * MS);

    a->alive = false;
    CHECK_ST(tf_gov_on_exit(g, 100), TF_OK);
    fproc_t *b = spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->debt_ns, 0);
    CHECK_EQ_U64(tf_acct_remaining(tf_acct_get(&g->acct, 0)), 20 * MS);
    CHECK(!g->parts[0].enforced);
    CHECK_EQ_U64(b->th[0].prio, 10);
}

static void idle_partition_has_no_deadline_and_first_window_is_full(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=50 window=10ms", r, sizeof r), TF_OK);
    tf_ns_t dl = 7;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_ENOENT); /* no members: nothing to wake up for */
    f.now += 12345 * MS;                               /* a long idle time ... */
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->windows, 0);
    CHECK_EQ_U64(count_events(g, TF_EV_WINDOW), 0);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_OK);
    CHECK_EQ_U64(dl, f.now + 10 * MS); /* the first window after activation is a full window, not a stale remainder */
    CHECK_EQ_U64(tf_acct_get(&g->acct, 0)->windows, 0);
    a->alive = false;
    CHECK_ST(tf_gov_on_exit(g, 100), TF_OK);
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_ENOENT); /* idle again */
}

static void last_member_death_clears_enforcement(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 20 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(g->parts[0].enforced);
    a->alive = false; /* death detected by a failed read inside observe, not by a notification */
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(!g->parts[0].enforced);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK); /* fresh activation must not start demoted */
    CHECK(!g->parts[0].enforced);
    CHECK_EQ_U64(f.procs[1].th[0].prio, 10);
}

static const tf_event_t *last_event(const tf_gov_t *g, tf_ev_kind_t k)
{
    const tf_event_t *r = NULL;
    uint64_t newest = g->next_seq, oldest = newest > TF_EV_RING ? newest - TF_EV_RING + 1 : 1;
    for (uint64_t s = oldest; s <= newest; s++) {
        const tf_event_t *e = &g->ring[(s - 1) % TF_EV_RING];
        r = e->kind == k ? e : r;
    }
    return r;
}

static void window_event_reports_debt_adjusted_overshoot(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128], line[256];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=20 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu = 21 * MS;
    f.now += 100 * MS;

    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    const tf_event_t *window = last_event(g, TF_EV_WINDOW);
    CHECK(window != NULL);
    CHECK_EQ_U64(window->a, 21 * MS);
    CHECK_EQ_U64(window->b, 20 * MS);
    CHECK_EQ_U64(window->d, 1 * MS);
    CHECK(tf_event_format(window, line, sizeof line) > 0);
    CHECK(strstr(line, "d=1000000") != NULL);
}

/* Mutation-driven additions pin behavior that candidate source mutations had left unobserved. */

static void restore_is_exact_and_leaves_no_stale_state(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 2, 10);
    a->th[0].policy = 1; /* SCHED_FIFO */
    a->th[1].policy = 2; /* SCHED_RR */
    a->th[1].prio = 17;
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_EQ_U64(a->th[0].policy, 1); /* demotion keeps each thread's own policy */
    CHECK_EQ_U64(a->th[0].prio, TF_LOW_PRIO);
    CHECK_EQ_U64(a->th[1].prio, TF_LOW_PRIO);
    CHECK_EQ_U64(g->pulses, 1);
    CHECK_EQ_U64(g->enforcements, 1);
    CHECK_EQ_U64(g->restores, 0);
    f.now = 1100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(a->th[0].policy, 1); /* restored with the ORIGINAL policy and priority of each thread */
    CHECK_EQ_U64(a->th[0].prio, 10);
    CHECK_EQ_U64(a->th[1].policy, 2);
    CHECK_EQ_U64(a->th[1].prio, 17);
    CHECK_EQ_U64(g->restores, 1);
    CHECK_EQ_U64(g->parts[0].members[0].nsaved, 0);
    /* the application changes a priority between windows; the next enforcement must save and restore the NEW value */
    a->th[1].prio = 20;
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(g->parts[0].enforced);
    f.now = 1200 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(a->th[1].prio, 20);
    CHECK_EQ_U64(g->enforcements, 2);
    CHECK_EQ_U64(g->restores, 2);
}

static void hard_stop_failure_is_counted_and_retried(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create hogs budget=10 window=50ms mode=hard", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join hogs pid=100", r, sizeof r), TF_OK);
    f.stop_errno = EPERM;
    a->cpu += 6 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    const tf_event_t *e = last_event(g, TF_EV_ENFORCE);
    CHECK(e != NULL);
    if (e != NULL) {
        CHECK_EQ_U64(e->a, 0); /* nothing stopped */
        CHECK_EQ_U64(e->b, 1); /* one failure, reported */
    }
    CHECK(!a->stopped);
    CHECK(!g->parts[0].members[0].enforced); /* a failed stop must not be recorded as enforced: it is retried */
    f.stop_errno = 0;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK(a->stopped);
    CHECK_EQ_U64(f.stop_calls, 2);
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK); /* already stopped: a further pulse must not stop it again */
    CHECK_EQ_U64(f.stop_calls, 2);
}

static void member_joining_an_enforced_partition_uses_the_enforcement_mode(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    fproc_t *b = spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK); /* adaptive enforcement is active */
    CHECK_ST(cmd(g, "modify p mode=hard", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK);
    CHECK(!b->stopped); /* the active enforcement is adaptive: the newcomer is demoted, not stopped */
    CHECK_EQ_U64(b->th[0].prio, TF_LOW_PRIO);
    CHECK_EQ_U64(f.stop_calls, 0);
    f.now = 1100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK(!b->stopped);
    CHECK_EQ_U64(b->th[0].prio, 10);
}

static void failed_demotion_leaves_nothing_to_restore(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    f.set_errno = EPERM;
    a->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_EQ_U64(a->th[0].prio, 10); /* the demotion failed: the thread is untouched */
    CHECK_EQ_U64(g->parts[0].members[0].nsaved, 0); /* and is NOT remembered as demoted */
    f.set_errno = 0;
    int sets = f.set_calls;
    f.now = 1100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK_EQ_U64(f.set_calls, sets); /* restore had nothing to write */
}

static void exited_member_releases_its_timer(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create p budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=100", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join p pid=101", r, sizeof r), TF_OK);
    a->alive = false; /* found dead by a failed CPU-clock read */
    CHECK_ST(tf_gov_on_budget(g, 101), TF_OK);
    CHECK_EQ_U64(f.release_calls, 1);
    CHECK_EQ_U64(count_events(g, TF_EV_EXIT), 1);
}

static void init_rejects_an_oversized_tick(void)
{
    fake_t f;
    tf_gov_t g;
    tf_platform_t p = plat_for(&f);
    CHECK_ST(tf_gov_init(&g, &p, 1, TF_NS_PER_S, 1), TF_OK); /* exactly one second is the largest accepted tick */
    CHECK_ST(tf_gov_init(&g, &p, 1, TF_NS_PER_S + 1, 1), TF_EINVAL);
    CHECK_ST(tf_gov_init(&g, &p, 1, 2 * TF_NS_PER_S, 1), TF_EINVAL);
}

static void leak_scan_never_touches_hard_mode_members(void)
{
    fake_t f;
    tf_gov_t *g = new_gov(&f, 1);
    char r[128];
    fproc_t *a = spawn(&f, 100, 1, 10);
    fproc_t *h = spawn(&f, 101, 1, 10);
    CHECK_ST(cmd(g, "create ad budget=10 window=100ms", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "create hd budget=10 window=100ms mode=hard", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join ad pid=100", r, sizeof r), TF_OK);
    CHECK_ST(cmd(g, "join hd pid=101", r, sizeof r), TF_OK);
    a->cpu += 11 * MS;
    h->cpu += 11 * MS;
    CHECK_ST(tf_gov_on_budget(g, 100), TF_OK);
    CHECK_ST(tf_gov_on_budget(g, 101), TF_OK);
    CHECK(h->stopped); /* hard member stopped, priority untouched */
    CHECK_EQ_U64(h->th[0].prio, 10);
    tf_ns_t dl = 0;
    CHECK_ST(tf_gov_next_deadline(g, &dl), TF_OK);
    CHECK(dl < 1100 * MS); /* the adaptive partition scheduled a leak scan before the window end */
    f.now = dl;
    CHECK_ST(tf_gov_on_timer(g), TF_OK); /* leak scan runs */
    CHECK_EQ_U64(h->th[0].prio, 10); /* a stopped hard-mode member is never demoted: its restore is SIGCONT only */
    CHECK(h->stopped);
    f.now = 1100 * MS;
    CHECK_ST(tf_gov_on_timer(g), TF_OK);
    CHECK(!h->stopped);
    CHECK_EQ_U64(h->th[0].prio, 10);
    CHECK_EQ_U64(a->th[0].prio, 10);
}

int main(void)
{
    RUN(init_validation);
    RUN(create_join_arms_share);
    RUN(budget_exhaustion_enforces_and_window_restores);
    RUN(hard_mode_stops_and_continues);
    RUN(mode_change_applies_to_next_enforcement);
    RUN(join_refusals);
    RUN(bad_commands_never_change_state);
    RUN(exit_while_enforced);
    RUN(exit_detected_by_failed_read);
    RUN(remove_restores_first);
    RUN(new_thread_and_priority_escape_are_caught);
    RUN(shutdown_restores_and_reports_failures);
    RUN(platform_errors_do_not_crash);
    RUN(many_threads_are_bounded);
    RUN(join_into_exhausted_partition_is_enforced);
    RUN(multicore_budget_scaling);
    RUN(events_since_and_ring_wrap);
    RUN(window_event_reports_debt_adjusted_overshoot);
    RUN(partitions_text);
    RUN(next_deadline_none_when_empty);
    RUN(late_timer_rolls_once);
    RUN(rollover_does_not_postpone_late_unexpired_cpu_deadline);
    RUN(rollover_preserves_expired_unhandled_cpu_timer);
    RUN(overrun_debt_is_repaid_by_unused_budget);
    RUN(delayed_pulse_preserves_overrun_debt_across_rollover);
    RUN(idle_activation_discards_prior_debt);
    RUN(idle_partition_has_no_deadline_and_first_window_is_full);
    RUN(last_member_death_clears_enforcement);
    RUN(restore_is_exact_and_leaves_no_stale_state);
    RUN(hard_stop_failure_is_counted_and_retried);
    RUN(member_joining_an_enforced_partition_uses_the_enforcement_mode);
    RUN(failed_demotion_leaves_nothing_to_restore);
    RUN(exited_member_releases_its_timer);
    RUN(init_rejects_an_oversized_tick);
    RUN(leak_scan_never_touches_hard_mode_members);
    TF_TEST_DONE("test_governor");
}
